"""여러 팀의 시뮬레이션을 CPU 코어에 나눠 돌린다.

compare_teams 는 팀마다 같은 상대·같은 난수로 싸우므로, 팀 목록을 나눠서 따로 돌려도 결과가 그대로다.
작업 프로세스는 데이터셋 파일에서 엔진을 한 번 읽어 두고 재사용한다 (데이터가 갱신되면 새로 만든다).
"""
import json
import os
from concurrent.futures import ProcessPoolExecutor
from threading import Lock

_pool: ProcessPoolExecutor | None = None
_version = None
_lock = Lock()
_engine = None
WORKERS = max(1, min(8, (os.cpu_count() or 2) - 1))


def _init(rules, expected_version):
    global _engine
    from . import collector
    from .engine import Engine

    dataset = json.loads(collector.DATASET.read_text(encoding="utf-8"))
    if dataset.get("dataVersion") != expected_version:
        raise ValueError("Dataset changed while starting battle workers")
    _engine = Engine(dataset, rules=rules)


def _compare(fmt, teams, runs, seed, difficulty, styles=None, policies=None, cpu_styles=None, split="search"):
    from . import battle_lab

    return battle_lab.compare_teams(_engine, fmt, teams, runs, seed, difficulty, styles, policies, cpu_styles, split)


def _rankers(fmt, team, games, seed, difficulty, only=None):
    from . import recommend

    return recommend.ranker_rows(_engine, fmt, team, games, seed, difficulty, only)


def _tournament_field(fmt, team, field, seed):
    from . import tournaments

    return tournaments._versus_field(_engine, fmt, team, field, seed)


def versus_tournament_field(e, fmt, teams, field, seed):
    """대회 팀마다 대회 강호와 맞붙인 결과. 작업 프로세스에 나눠 돌려 서버가 계속 응답하게 한다."""
    from . import tournaments

    if _serial(e) or not teams:
        return [tournaments._versus_field(e, fmt, team, field, seed) for team in teams]
    try:
        futures = [_executor(e).submit(_tournament_field, fmt, team, field, seed) for team in teams]
        return [future.result() for future in futures]
    except Exception:  # 프로세스를 못 쓰는 환경에서는 그냥 순서대로 돌린다.
        return [tournaments._versus_field(e, fmt, team, field, seed) for team in teams]


def _head_to_head(fmt, a, b, games, seed):
    from . import tournaments

    return tournaments._head_to_head(_engine, fmt, a, b, games, seed)


def head_to_head_many(e, fmt, pairs, games, seed):
    """(a, b) 팀 쌍마다 games 판. 작업 프로세스에 나눠 돌린다."""
    from . import tournaments

    if _serial(e) or not pairs:
        return [tournaments._head_to_head(e, fmt, a, b, games, seed) for a, b in pairs]
    try:
        futures = [_executor(e).submit(_head_to_head, fmt, a, b, games, seed) for a, b in pairs]
        return [future.result() for future in futures]
    except Exception:  # 프로세스를 못 쓰는 환경에서는 그냥 순서대로 돌린다.
        return [tournaments._head_to_head(e, fmt, a, b, games, seed) for a, b in pairs]


def _executor(e):
    global _pool, _version
    version = (e.d.get("dataVersion"), e.d.get("rulesVersion"))
    with _lock:
        if _pool is None or version != _version:
            if _pool is not None:
                _pool.shutdown(wait=False, cancel_futures=True)
            _pool = ProcessPoolExecutor(max_workers=WORKERS, initializer=_init,
                                        initargs=(e.rules if e.rules else None, version[0]))
            _version = version
        return _pool


def _serial(e):
    return WORKERS < 2 or os.environ.get("SIM_PARALLEL") == "0" or _engine is not None


def compare_teams(e, fmt, teams, runs, seed, difficulty="ultra", styles=None, policies=None, cpu_styles=None,
                  split="search", *, check=None):
    from . import battle_lab

    # 한 판의 비용은 CPU 랭크마다 다르다 (챔피언은 탐색형이라 하이퍼볼의 약 30배).
    cost = {"champion": 30, "master": 2}.get(difficulty, 1)
    policies = policies or [None] * len(teams)
    # 취소 가능한 백그라운드 연구는 스레드에서 직접 돌려 중지 요청을 매 턴 확인한다.
    if check is not None or _serial(e) or len(teams) < 2 or len(teams) * runs * cost < 240:
        return battle_lab.compare_teams(e, fmt, teams, runs, seed, difficulty, styles, policies, cpu_styles, split,
                                        check=check)
    chunks = min(WORKERS, len(teams))
    size = -(-len(teams) // chunks)
    parts = [(teams[i:i + size], policies[i:i + size]) for i in range(0, len(teams), size)]
    try:
        futures = [_executor(e).submit(_compare, fmt, part, runs, seed, difficulty, styles, pol, cpu_styles, split)
                   for part, pol in parts]
        return [row for future in futures for row in future.result()]
    except Exception:  # 프로세스를 못 쓰는 환경에서는 그냥 순서대로 돌린다.
        return battle_lab.compare_teams(e, fmt, teams, runs, seed, difficulty, styles, policies, cpu_styles, split)


def versus_rankers_many(e, fmt, teams, games, seed, difficulty="ultra"):
    """팀마다 랭커 파티 전부와 games 판. 팀이 적어도 코어를 다 쓰도록 랭커 파티를 나눠 보낸다."""
    from . import recommend

    if _serial(e) or not teams:
        return [recommend.versus_rankers(e, fmt, team, games, seed, difficulty) for team in teams]
    count = len(recommend.ranker_rosters(e, fmt))
    parts = max(1, min(count, -(-WORKERS * 2 // len(teams))))
    groups = [frozenset(range(i, count, parts)) for i in range(parts)]
    try:
        pool = _executor(e)
        futures = [[pool.submit(_rankers, fmt, team, games, seed, difficulty, only) for only in groups]
                   for team in teams]
        reports = []
        for row in futures:
            merged = {}
            for future in row:
                merged.update(future.result())
            reports.append(recommend.ranker_report(e, fmt, merged))
        return reports
    except Exception:
        return [recommend.versus_rankers(e, fmt, team, games, seed, difficulty) for team in teams]


def compare_each(e, fmt, calls):
    """서로 다른 조건의 compare_teams 여러 번을 한꺼번에 코어에 나눠 돌린다.
    calls: [{"teams", "runs", "seed", "difficulty", "styles", "policies", "cpu_styles"}, ...]"""
    from . import battle_lab

    def local(c):
        return battle_lab.compare_teams(e, fmt, c["teams"], c["runs"], c["seed"], c.get("difficulty", "ultra"),
                                        c.get("styles"), c.get("policies"), c.get("cpu_styles"))

    if _serial(e) or len(calls) < 2:
        return [local(c) for c in calls]
    try:
        pool = _executor(e)
        futures = [pool.submit(_compare, fmt, c["teams"], c["runs"], c["seed"], c.get("difficulty", "ultra"),
                               c.get("styles"), c.get("policies"), c.get("cpu_styles")) for c in calls]
        return [future.result() for future in futures]
    except Exception:
        return [local(c) for c in calls]
