"""대회 팀 아카이브: 온라인 대회(Limitless)의 상위 입상 팀.

출처: play.limitlesstcg.com 공개 API (/api/tournaments, /api/tournaments/{id}/standings).
최근 KEEP_DAYS 일 동안 열린 Pokémon Champions 더블 대회 중 MIN_PLAYERS 명 이상인 대회의 상위 TOP 팀을 받아
data/cache/tournaments/<id>.json 에 둔다. 끝난 대회 결과는 바뀌지 않으므로 한 번만 받는다.
"""
from __future__ import annotations

import json
from collections import Counter
import re
import threading
import time
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path

from . import collector

API = "https://play.limitlesstcg.com/api"
SITE = "https://play.limitlesstcg.com/tournament"
CACHE_DIR = collector.CACHE / "tournaments"
INDEX = CACHE_DIR / "index.json"
KEEP_DAYS = 45
MIN_PLAYERS = 48
TOP = 8
MAX_NEW = 25          # 한 번 갱신할 때 새로 받을 대회 수 (서버 부담을 줄인다)
RECHECK_HOURS = 3
_REG = re.compile(r"\bM-?([A-Z])\b", re.I)
_lock = threading.Lock()


def _get(url: str):
    req = urllib.request.Request(url, headers=collector.UA)
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read().decode("utf-8", "replace"))


def regulation(t: dict) -> str | None:
    """대회 이름의 'Reg M-D' 표기가 우선, 없으면 대회 형식(M-C 등)."""
    m = _REG.search(t.get("name") or "")
    if m:
        return f"M-{m.group(1).upper()}"
    fmt = t.get("format") or ""
    return fmt.upper() if re.fullmatch(r"M-[A-Z]", fmt, re.I) else None


def _utc_date(value: object) -> datetime | None:
    """시간대가 생략된 ISO 날짜는 UTC로, 날짜만 있으면 UTC 자정으로 해석한다."""
    if not isinstance(value, str):
        return None
    try:
        dt = datetime.fromisoformat(value.strip().removesuffix("Z"))
        return dt.replace(tzinfo=timezone.utc) if dt.tzinfo is None else dt.astimezone(timezone.utc)
    except (ValueError, OverflowError):
        return None


def _event_date_key(t: dict) -> datetime:
    return _utc_date(t.get("date")) or datetime.min.replace(tzinfo=timezone.utc)


def _periods() -> list[tuple[datetime, str]]:
    """공식 공지의 레귤레이션 시작 시각 (오래된 순)."""
    from . import official_news

    try:
        rows = official_news.notices()
    except Exception:  # noqa: BLE001 - 공지를 못 읽으면 저장된 값을 그대로 쓴다
        return []
    out = {}
    for row in rows:
        if row.get("kind") == "regulation" and row.get("regulation") and row.get("start"):
            reg = row["regulation"].upper()
            if start := _utc_date(row["start"]):
                out[reg] = min(out.get(reg, start), start)
    return sorted((start, reg) for reg, start in out.items())


def effective_regulation(t: dict, periods: list[tuple[datetime, str]] | None = None) -> str | None:
    """대회가 실제로 쓴 레귤레이션.

    Limitless 의 대회 형식은 새 레귤레이션이 시작된 뒤에도 한동안 이전 값(M-C)으로 남아 있는 일이 많다
    (12월 M-D 대회 여럿이 M-C 로 올라와 새 메가스톤을 쓴 팀이 M-C 로 분류됐다). 그래서 이름에 'Reg M-D' 처럼
    적혀 있으면 그것을 믿고, 아니면 대회 날짜가 속한 공식 레귤레이션 기간을 쓴다. 공지가 없으면 저장된 값."""
    if m := _REG.search(t.get("name") or ""):
        return f"M-{m.group(1).upper()}"
    stored = t.get("regulation") or regulation(t)
    periods = _periods() if periods is None else periods
    when = _utc_date(t.get("date"))
    if when is None:
        return stored
    current = next((reg for start, reg in reversed(periods) if start <= when), None)
    return current or stored


def eligible(t: dict, now: datetime) -> bool:
    if t.get("game") != "VGC" or (t.get("players") or 0) < MIN_PLAYERS:
        return False
    when = _utc_date(t.get("date"))
    if when is None:
        return False
    # 끝난 대회만 (시작 후 하루 지난 것)
    return now - timedelta(days=KEEP_DAYS) <= when <= now - timedelta(days=1) and regulation(t) is not None


def _team(row: dict) -> list[dict]:
    return [{"id": m.get("id"), "name": m.get("name"), "item": m.get("item"), "ability": m.get("ability"),
             "nature": m.get("nature"), "moves": [a for a in (m.get("attacks") or []) if a]}
            for m in (row.get("decklist") or []) if isinstance(m, dict)]


def _event(t: dict, standings: list[dict]) -> dict:
    rows = sorted((r for r in standings if r.get("placing") and r.get("decklist")), key=lambda r: r["placing"])
    teams = [{"placing": r["placing"], "player": r.get("name") or r.get("player") or "", "country": r.get("country"),
              "record": r.get("record") or {}, "team": _team(r)} for r in rows[:TOP]]
    return {"id": t["id"], "name": t["name"], "date": t["date"], "players": t.get("players"),
            "regulation": regulation(t), "organizerId": t.get("organizerId"), "url": f"{SITE}/{t['id']}/standings",
            "teams": [x for x in teams if len(x["team"]) >= 4]}


def _read(path: Path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def cached() -> list[dict]:
    """받아 둔 대회 (최신순)."""
    out = []
    periods = _periods()
    for path in CACHE_DIR.glob("*.json"):
        if path.name == INDEX.name:
            continue
        if (body := _read(path)) and body.get("teams"):
            if not body.get("date"):
                body["date"] = ""
            reg = effective_regulation(body, periods)
            if reg != body.get("regulation"):
                body = {**body, "regulation": reg, "listedRegulation": body.get("regulation")}
            out.append(body)
    out.sort(key=_event_date_key, reverse=True)
    return out


def last_checked() -> str | None:
    return (_read(INDEX) or {}).get("checkedAt")


def refresh(now: datetime | None = None, fetch=_get, pause: float = .4) -> int:
    """새로 끝난 대회를 받아 둔다. 새로 받은 대회 수를 돌려준다."""
    if not _lock.acquire(blocking=False):
        return 0
    try:
        now = now or datetime.now(timezone.utc)
        CACHE_DIR.mkdir(parents=True, exist_ok=True)
        listing = fetch(f"{API}/tournaments?game=VGC&limit=500")
        wanted = [t for t in listing if eligible(t, now)]
        listed_dates = {t["id"]: t["date"] for t in wanted}
        have = {p.stem for p in CACHE_DIR.glob("*.json")}
        added = 0
        for t in wanted:
            if t["id"] in have or added >= MAX_NEW:
                continue
            try:
                standings = fetch(f"{API}/tournaments/{t['id']}/standings")
            except (OSError, ValueError) as error:
                print(f"tournament {t['id']} fetch failed: {error}", flush=True)
                continue
            body = _event(t, standings if isinstance(standings, list) else [])
            # 팀 공개가 없는 대회도 다시 받지 않게 빈 기록을 남긴다
            (CACHE_DIR / f"{t['id']}.json").write_text(json.dumps(body, ensure_ascii=False), encoding="utf-8")
            added += 1
            if pause:
                time.sleep(pause)
        # 보관 기간이 지난 대회는 지운다
        cutoff = now - timedelta(days=KEEP_DAYS + 15)
        for path in CACHE_DIR.glob("*.json"):
            if path.name == INDEX.name:
                continue
            body = _read(path)
            if not body:
                continue
            when = _utc_date(body.get("date"))
            # 순위표는 다시 받지 않고, 목록에서 확인한 같은 대회의 날짜만 복구한다.
            if when is None and body.get("id") == path.stem and path.stem in listed_dates:
                body["date"] = listed_dates[path.stem]
                tmp = path.with_suffix(".tmp")
                tmp.write_text(json.dumps(body, ensure_ascii=False), encoding="utf-8")
                tmp.replace(path)
                continue
            if when is not None and when < cutoff:
                path.unlink(missing_ok=True)
        INDEX.write_text(json.dumps({"checkedAt": now.isoformat(), "listed": len(wanted)}), encoding="utf-8")
        return added
    finally:
        _lock.release()


def stale(now: datetime | None = None) -> bool:
    now = now or datetime.now(timezone.utc)
    last = _utc_date(last_checked())
    return last is None or now - last > timedelta(hours=RECHECK_HOURS)


def refresh_in_background():
    if stale():
        threading.Thread(target=lambda: _safe_refresh(), daemon=True).start()


def _safe_refresh():
    try:
        if n := refresh():
            print(f"tournament archive: {n} new events", flush=True)
    except Exception as error:  # 부가 정보라 실패해도 앱은 계속 쓴다
        print(f"tournament archive refresh failed: {error}", flush=True)


# ---------- 화면용 ----------

def _member(e, m: dict, known: set[str]) -> dict:
    from .ranker_feed import species_id

    pid = species_id(m.get("id") or m.get("name") or "", known)
    p = e.P.get(pid)
    mega = e.find_mega(p, stone=m.get("item")) if p and m.get("item") else None
    form = mega or p
    named = lambda table, key: (e.d[table].get(key) or {}).get("ko") if key else None  # noqa: E731
    return {"id": pid if p else None, "name": (form or {}).get("name") or m.get("name"),
            "ko": (form or {}).get("ko"), "sprite": (form or {}).get("sprite"), "types": (form or {}).get("types", []),
            "item": m.get("item"), "itemKo": named("items", m.get("item")),
            "ability": m.get("ability"), "abilityKo": named("abilities", m.get("ability")),
            "nature": m.get("nature"), "natureKo": (e.d.get("natures") or {}).get(m.get("nature")),
            "moves": [{"name": mv, "ko": (e.M.get(mv) or {}).get("ko"), "type": (e.M.get(mv) or {}).get("type")}
                      for mv in (_move(e, raw) or raw.strip() for raw in m.get("moves", []))],
            "mega": mega["name"] if mega else None, "megaAbility": (mega.get("abilities") or [None])[0] if mega else None}


WEATHER_TAGS = {"Drizzle": "비", "Drought": "쾌청", "Sand Stream": "모래바람", "Snow Warning": "설경"}
MOVE_TAGS = {"Trick Room": "트릭룸", "Tailwind": "순풍"}
ARCHETYPE_OVERLAP = 4  # 핵심 포켓몬이 이만큼 겹치면 같은 유형
ARCHETYPE_LIMIT, ARCHETYPE_TEAMS = 40, 30  # 화면에 보낼 유형 수, 유형마다 보낼 팀 수 (높은 순위부터)


def _tags(members: list[dict]) -> set[str]:
    out = set()
    for m in members:
        for ability in (m.get("ability"), m.get("megaAbility")):
            if ability in WEATHER_TAGS:
                out.add(WEATHER_TAGS[ability])
        out |= {MOVE_TAGS[mv["name"]] for mv in m.get("moves", []) if mv["name"] in MOVE_TAGS}
    return out


def _archetype_view(view: list[dict]) -> dict:
    groups = archetypes(view, limit=None)
    return {"archetypes": groups[:ARCHETYPE_LIMIT], "archetypeCount": len(groups)}


def archetypes(view: list[dict], limit: int | None = ARCHETYPE_LIMIT) -> list[dict]:
    """대회 팀을 핵심 포켓몬이 4마리 이상 겹치는 것끼리 묶은 팀 유형.

    높은 순위 팀부터 차례로 보고, 기존 유형의 핵심(그 유형 팀의 절반 이상이 쓴 포켓몬)과 4마리 이상 겹치면
    그 유형에 넣고 아니면 새 유형을 만든다."""
    teams = sorted(((t, x) for t in view for x in t["teams"]),
                   key=lambda r: (r[1]["placing"], -(r[0].get("players") or 0)))
    groups: list[dict] = []
    for ev, x in teams:
        species = {m["id"] for m in x["members"] if m["id"]}
        if len(species) < 4:
            continue
        best, overlap = None, 0
        for g in groups:
            core = {pid for pid, n in g["count"].items() if n * 2 >= len(g["teams"])}
            hit = len(species & core)
            if hit > overlap:
                best, overlap = g, hit
        if best is None or overlap < ARCHETYPE_OVERLAP:
            best = {"count": Counter(), "teams": [], "brief": {}}
            groups.append(best)
        best["count"].update(species)
        best["teams"].append((ev, x))
        for m in x["members"]:
            if m["id"]:
                best["brief"].setdefault(m["id"], {k: m[k] for k in ("id", "name", "ko", "sprite", "types")})
    out = []
    for g in groups:
        n = len(g["teams"])
        ranked_ids = sorted(g["count"], key=lambda pid: (-g["count"][pid], pid))
        core = [pid for pid in ranked_ids if g["count"][pid] * 2 > n or n == 1][:6]
        flex = [pid for pid in ranked_ids if pid not in core][:8]
        tag_count = Counter(tag for _, x in g["teams"] for tag in _tags(x["members"]))
        placings = [x["placing"] for _, x in g["teams"]]
        out.append({
            "core": [{**g["brief"][pid], "pct": round(100 * g["count"][pid] / n)} for pid in core],
            "flex": [{**g["brief"][pid], "pct": round(100 * g["count"][pid] / n)} for pid in flex],
            "tags": sorted((tag for tag, k in tag_count.items() if k * 2 >= n), key=lambda tag: -tag_count[tag]),
            "count": n, "wins": placings.count(1), "top4": sum(p <= 4 for p in placings), "best": min(placings),
            "events": len({ev["id"] for ev, _ in g["teams"]}),
            "teams": [{**x, "event": ev["name"], "eventId": ev["id"], "date": ev["date"], "players": ev.get("players")}
                      for ev, x in g["teams"][:ARCHETYPE_TEAMS]],
        })
    return sorted(out, key=lambda a: (-a["count"], -a["wins"], -a["top4"], a["best"]))[:limit]


def report(e, fmt: str, reg: str | None = None, pokemon: str | None = None, limit: int = 30) -> dict:
    if fmt != "Doubles":
        return {"format": fmt, "regulations": [], "regulation": None, "events": [], "usage": [],
                "checkedAt": last_checked(), "note": "doubles-only"}
    events = cached()
    regs = sorted({t["regulation"] for t in events if t.get("regulation")}, reverse=True)
    reg = reg if reg in regs else (regs[0] if regs else None)
    events = [t for t in events if t.get("regulation") == reg]
    known = set(e.P)
    view = []
    for t in events:
        teams = [{**{k: v for k, v in x.items() if k != "team"}, "members": [_member(e, m, known) for m in x["team"]]}
                 for x in t["teams"]]
        view.append({**{k: v for k, v in t.items() if k != "teams"}, "teams": teams})
    # 상위 8팀 채용 순위 (같은 대회 같은 팀 안에서는 한 번만)
    count: dict[str, list] = {}
    total = 0
    for t in view:
        for x in t["teams"]:
            total += 1
            for m in {m["id"]: m for m in x["members"] if m["id"]}.values():
                row = count.setdefault(m["id"], [m, 0, 0])
                row[1] += 1
                row[2] += x["placing"] == 1
    usage = sorted(({"id": pid, "ko": e.P[pid]["ko"], "name": e.P[pid]["name"], "sprite": e.P[pid]["sprite"], "count": n,
                     "pct": round(100 * n / total, 1) if total else 0, "wins": w}
                    for pid, (m, n, w) in count.items()), key=lambda r: (-r["count"], -r["wins"]))
    sleepers = _ladder_gap(e, usage, fmt) if reg == current_regulation() else []
    if pokemon:
        view = [{**t, "teams": [x for x in t["teams"] if any(m["id"] == pokemon for m in x["members"])]} for t in view]
        view = [t for t in view if t["teams"]]
    return {"format": fmt, "regulations": regs, "regulation": reg, "events": view[:limit], "eventCount": len(view),
            "teamCount": total, "usage": usage[:30], "sleepers": sleepers, **_archetype_view(view), "checkedAt": last_checked(),
            "source": "play.limitlesstcg.com"}


LADDER_GAP = 10  # 랭크 순위가 대회 채용 순위보다 이만큼 이상 낮으면 '대회 강세'
SLEEPER_MIN_TEAMS = 4  # 이보다 적은 팀이 쓴 포켓몬은 우연일 수 있어 뺀다
SLEEPER_LIMIT = 10


def _ladder_rank(p: dict, fmt: str) -> int | None:
    """진행 중인 시즌의 랭크배틀 사용 순위."""
    ranks = p.get("ranks") or {}
    row = ranks.get("Current") or (ranks[max(ranks, key=lambda s: int(s[1:]) if s[1:].isdigit() else -1)] if ranks else {})
    return (row or {}).get(fmt)


def _ladder_gap(e, usage: list[dict], fmt: str) -> list[dict]:
    """대회 채용 순위 옆에 랭크배틀 순위를 붙이고, 랭크보다 대회에서 훨씬 많이 쓰이는 포켓몬을 고른다.
    (랭크 상대가 덜 대비하는 픽 후보). usage 의 행에 ladder · tourRank · sleeper 를 채운다."""
    sleepers = []
    for i, row in enumerate(usage, 1):
        ladder = _ladder_rank(e.P[row["id"]], fmt)
        row.update(tourRank=i, ladder=ladder)
        row["sleeper"] = bool(ladder and ladder - i >= LADDER_GAP and row["count"] >= SLEEPER_MIN_TEAMS)
        if row["sleeper"]:
            sleepers.append(row)
    return sorted(sleepers, key=lambda r: (-r["count"], r["tourRank"]))[:SLEEPER_LIMIT]


# ---------- 시뮬레이션 · 팀 자동 구성용 ----------
# 대회 결과의 세트를 시뮬레이터가 쓰는 완전한 세트로 바꾼다. 능력 포인트는 공개되지 않아 대표 세트 값을 쓰고,
# 시뮬레이터가 구현하지 않은 기술·특성·도구는 대표 세트의 것으로 바꾼다 (바꾼 수는 adjusted 로 남긴다).
SIM_FILE = collector.CACHE / "tournament_sim.json"  # 대회 폴더 정리(오래된 대회 삭제)에 휩쓸리지 않게 밖에 둔다
POOL_MIN = 16  # 현재 레귤레이션 팀이 이만큼 모이기 전에는 바로 전 레귤레이션 팀을 함께 쓴다
PREVIOUS_WEIGHT = .6  # 전 레귤레이션 팀의 가중치
PLACING_WEIGHT = {1: 1., 2: .85, 3: .7, 4: .7}  # 5~8위는 .55
SIM_SEED = 20_261_203
SIM_META_RUNS = 24  # 메타 상대(전략별 생성 파티)와의 판 수 — 모든 팀이 같은 상대·같은 난수
SIM_FIELD = 12  # 대회 강호(우승·준우승 위주) 몇 팀과 맞붙는지
SIM_FIELD_GAMES = 2  # 강호 한 팀당 판 수
SIM_BATCH = 8
PAIR_SCALE = .8  # 랭커 파티 쌍 보너스 대비 대회 쌍 보너스 배율
PAIR_TOP = 60  # 랭커 파티 쌍(최대 80쌍 중 약 70쌍)보다 많아지지 않게

# 결승 리그: 1차 순위 상위 팀끼리 많이 붙여 1위를 가린다.
FINALS_FILE = collector.CACHE / "tournament_finals.json"
FINAL_TOP = 8
FINAL_GAMES = 20  # 결승 진출 팀 두 팀 사이의 판 수 (한 팀당 7상대 × 20 = 140판)
FINAL_META_RUNS = 96  # 결승 진출 팀마다 메타 상대 추가 판 수 (1차와 다른 난수)
FINAL_SEED = 20_261_204
# 연장전: 1위가 오차 범위 안에서 갈리지 않으면 선두권끼리 더 붙인다 (라운드마다 새 난수).
PLAYOFF_ROUNDS = 6
PLAYOFF_GAMES = 20
PLAYOFF_META = 48

_sim_lock = threading.Lock()
_sim_state = {"running": False, "done": 0, "total": 0, "error": None, "stage": "teams",
              "finalsDone": 0, "finalsTotal": 0}


def current_regulation(now: datetime | None = None) -> str | None:
    from . import official_news

    try:
        row = official_news.active_regulation(now or datetime.now(timezone.utc))
    except Exception:  # noqa: BLE001 - 공지를 못 읽으면 받아 둔 대회 중 가장 새 레귤레이션을 쓴다
        row = None
    reg = (row or {}).get("regulation")
    return reg.upper() if reg else None


def _move_names(e) -> dict:
    from .collector import tid

    names = getattr(e, "_tournament_moves", None)
    if names is None:
        names = {tid(m): m for m in e.M}
        e._tournament_moves = names
    return names


def _move(e, name: str) -> str | None:
    from .collector import tid

    name = (name or "").strip()
    return name if name in e.M else _move_names(e).get(tid(name))


def full_set(e, fmt: str, raw: dict, pid: str) -> tuple[dict, int]:
    """대회 세트(raw) → 시뮬레이터용 세트, 바꾼 요소 수."""
    from . import simulation
    from .engine import NATURES

    p = e.P[pid]
    base = e.default_set(pid, fmt)
    changed = 0
    item = raw.get("item") or None
    if item and (item in simulation.UNIMPLEMENTED_ITEMS or not e.mega_item_allowed(p, item)):
        item, changed = base["item"], changed + 1
    mega = e.find_mega(p, stone=item) if item else None
    ability = raw.get("ability")
    if ability not in p["abilities"] or ability in simulation.UNIMPLEMENTED_ABILITIES:
        ability = next((a for a in [base["ability"], *p["abilities"]] if a and a not in simulation.UNIMPLEMENTED_ABILITIES),
                       base["ability"])
        changed += bool(raw.get("ability"))
    moves = []
    for name in raw.get("attacks") or raw.get("moves") or []:
        move = _move(e, name)
        if move and simulation.move_supported(e, move) and move not in moves:
            moves.append(move)
        else:
            changed += 1
    for move in base["moves"]:
        if len(moves) >= 4:
            break
        if move not in moves and simulation.move_supported(e, move):
            moves.append(move)
    nature = raw.get("nature") if raw.get("nature") in NATURES else base["nature"]
    return {"id": pid, "moves": moves[:4], "item": item, "ability": ability, "nature": nature,
            "points": dict(base["points"]), "mega": mega["name"] if mega else None}, changed


def _team_key(sets) -> str:
    import hashlib

    sig = sorted((s["id"], s["item"] or "", s["ability"] or "", tuple(sorted(s["moves"]))) for s in sets)
    return hashlib.sha1(json.dumps(sig).encode()).hexdigest()[:12]


def pool(e, fmt: str, now: datetime | None = None, events: list[dict] | None = None) -> dict:
    """시뮬레이션과 팀 구성에 쓸 대회 팀. 현재 레귤레이션 팀이 모자라면 바로 전 레귤레이션 팀을 낮은 가중치로 더한다.
    지금 참가할 수 없는 포켓몬이 있거나 도구가 겹치는 팀은 뺀다. 같은 세트의 팀은 한 번만 (가장 높은 순위로)."""
    current = e.rules.get("regulation") if now is None else None
    current = current or current_regulation(now)
    if fmt != "Doubles":
        return {"format": fmt, "current": current, "regulations": [], "teams": []}
    if events is not None:
        return _pool(e, fmt, current, events)
    events = cached()
    key = (id(e), e.d.get("dataVersion"), e.d.get("rulesVersion"), current,
           tuple((t["id"], t.get("regulation"), t.get("date"), len(t["teams"])) for t in events))
    hit = _pool_cache.get(fmt)
    if hit and hit[0] == key:
        return hit[1]
    out = _pool(e, fmt, current, events)
    _pool_cache[fmt] = (key, out)
    return out


_pool_cache: dict[str, tuple] = {}


def _pool(e, fmt, current, events):
    from .ranker_feed import species_id

    out = {"format": fmt, "current": current, "regulations": [], "teams": []}
    regs = sorted({t["regulation"] for t in events if t.get("regulation")}, reverse=True)
    use = [current] if current in regs else []
    known = set(e.P)
    teams: dict[str, dict] = {}

    def add(reg, weight):
        for t in events:
            if t.get("regulation") != reg:
                continue
            for x in t["teams"]:
                if len(x["team"]) != 6:
                    continue
                sets, changed = [], 0
                for m in x["team"]:
                    pid = species_id(m.get("id") or m.get("name") or "", known)
                    if pid not in e.P or not e.eligible(pid):
                        break
                    s, n = full_set(e, fmt, m, pid)
                    sets.append(s)
                    changed += n
                items = [s["item"] for s in sets if s["item"]]
                if len(sets) != 6 or (e.item_clause and len(items) != len(set(items))):
                    continue
                key = _team_key(sets)
                w = weight * PLACING_WEIGHT.get(x["placing"], .55)
                row = teams.get(key)
                if row:
                    row["appearances"] += 1
                    if w <= row["weight"]:
                        continue
                teams[key] = {"key": key, "sets": sets, "adjusted": changed, "weight": round(w, 3),
                              "placing": x["placing"], "player": x["player"], "event": t["name"], "eventId": t["id"],
                              "date": t["date"], "players": t.get("players"), "regulation": reg,
                              "appearances": (row or {}).get("appearances", 1)}

    if use:
        add(current, 1.)
    if len(teams) < POOL_MIN:
        previous = next((r for r in regs if not current or r < current), None)
        if previous:
            add(previous, PREVIOUS_WEIGHT)
            use.append(previous)
    out["regulations"] = use
    newest = sorted(teams.values(), key=_event_date_key, reverse=True)
    out["teams"] = sorted(newest, key=lambda t: -t["weight"])
    return out


def pairs(e, tour: dict) -> tuple:
    """대회 팀에서 기대보다 자주 함께 쓰인 쌍 → 팀 자동 구성의 쌍 보너스 (랭커 파티 쌍과 같은 꼴)."""
    from collections import Counter
    from itertools import combinations

    singles, groups, count, total = Counter(), Counter(), Counter(), 0.
    for t in tour["teams"]:
        ids = sorted({s["id"] for s in t["sets"]})
        w = t["weight"]
        total += w
        for pid in ids:
            singles[pid] += w
        for combo in combinations(ids, 2):
            groups[combo] += w
            count[combo] += 1
    # 전 레귤레이션 팀만 있으면 그만큼 약하게 (가중치는 lift 계산에서 상쇄되므로 따로 곱한다)
    current = sum(1 for t in tour["teams"] if t["regulation"] == tour["current"])
    trust = (current + PREVIOUS_WEIGHT * (len(tour["teams"]) - current)) / max(1, len(tour["teams"]))
    out = []
    for (a, b), w in groups.items():
        if count[(a, b)] < 3:
            continue
        lift = w * total / (singles[a] * singles[b])
        if lift >= .9:
            out.append((a, b, round(trust * PAIR_SCALE * .9 * min(count[(a, b)], 9) ** .5 * min(lift, 2.5), 2)))
    return tuple(sorted(out, key=lambda row: -row[2])[:PAIR_TOP])


def _field(tour: dict) -> list[dict]:
    """맞붙을 강호: 순위 가중치가 높은 팀부터, 같은 6마리 조합은 하나만."""
    out, seen = [], set()
    for t in sorted(tour["teams"], key=lambda t: (-t["weight"], -(t["players"] or 0))):
        species = frozenset(s["id"] for s in t["sets"])
        if species in seen:
            continue
        seen.add(species)
        out.append(t)
        if len(out) == SIM_FIELD:
            break
    return out


def _sim_version(e, tour) -> str:
    from . import regulation as reg

    return f"{reg.version_key(e.d)}|{SIM_META_RUNS}|{SIM_FIELD}x{SIM_FIELD_GAMES}|{','.join(tour['regulations'])}"


def sim_results() -> dict:
    return _read(SIM_FILE) or {}


def _versus_field(e, fmt, team, field, seed):
    from . import recommend, simulation

    rosters = [(None, tuple(t["sets"])) for t in field]
    row = {"win": 0, "loss": 0, "draw": 0}
    skip = {i for i, t in enumerate(field) if t["key"] == team["key"]}
    only = set(range(len(field))) - skip
    for index, ours, theirs, battle_seed in recommend._matches(e, fmt, team["sets"], rosters, SIM_FIELD_GAMES, seed, only):
        battle = simulation.Battle(e, fmt, [team["sets"][i] for i in ours], [rosters[index][1][i] for i in theirs],
                                   battle_seed, log=False, difficulty="master")
        while not battle.winner:
            battle.advance()
        row[battle.winner] += 1
    return row


def _score(meta: dict, field: dict) -> dict:
    from .battle_lab import wilson

    def rate(r):
        n = r["win"] + r["loss"] + r["draw"]
        return round((r["win"] + .5 * r["draw"]) / n, 3) if n else None

    total = {k: meta[k] + field[k] for k in ("win", "loss", "draw")}
    runs = sum(total.values())
    return {"meta": rate(meta), "field": rate(field), "rate": rate(total), "runs": runs,
            "metaRuns": sum(meta[k] for k in ("win", "loss", "draw")),
            "fieldRuns": sum(field[k] for k in ("win", "loss", "draw")),
            "ci": wilson(total["win"] + .5 * total["draw"], runs)}


def simulate(e, fmt: str = "Doubles", tour: dict | None = None, *, compare=None, versus=None, save=True) -> dict:
    """대회 팀마다 메타 상대 SIM_META_RUNS 판 + 강호 SIM_FIELD 팀과 SIM_FIELD_GAMES 판씩.
    이미 같은 조건(데이터·시뮬레이터·강호 목록)으로 돌린 팀은 다시 돌리지 않는다."""
    from . import auto_team, parallel

    tour = tour or pool(e, fmt)
    field = _field(tour)
    version = _sim_version(e, tour)
    stored = sim_results()
    field_keys = [t["key"] for t in field]
    if stored.get("version") != version or stored.get("field") != field_keys:
        stored = {"version": version, "field": field_keys, "results": {}}
    todo = [t for t in tour["teams"] if t["key"] not in stored["results"]]
    compare = compare or (lambda teams: parallel.compare_teams(
        e, fmt, teams, SIM_META_RUNS, SIM_SEED, "master", cpu_styles=auto_team.SELECT_STYLES))
    versus = versus or (lambda teams: parallel.versus_tournament_field(e, fmt, teams, field, SIM_SEED))
    _sim_state.update(done=len(tour["teams"]) - len(todo), total=len(tour["teams"]))
    for start in range(0, len(todo), SIM_BATCH):
        batch = todo[start:start + SIM_BATCH]
        metas = compare([t["sets"] for t in batch])
        fields = versus([{"key": t["key"], "sets": t["sets"]} for t in batch])
        for t, meta, row in zip(batch, metas, fields):
            stored["results"][t["key"]] = _score({k: meta[k] for k in ("win", "loss", "draw")}, row)
        stored["checkedAt"] = datetime.now(timezone.utc).isoformat()
        if save:
            SIM_FILE.parent.mkdir(parents=True, exist_ok=True)
            SIM_FILE.write_text(json.dumps(stored), encoding="utf-8")
        _sim_state["done"] += len(batch)
    return stored


def simulate_in_background(e, fmt: str = "Doubles") -> bool:
    """돌릴 팀이 있으면 뒤에서 시작한다. 이미 돌고 있으면 아무것도 하지 않는다."""
    if fmt != "Doubles" or not _sim_lock.acquire(blocking=False):
        return False

    def run():
        try:
            _sim_state.update(running=True, error=None, stage="teams")
            simulate(e, fmt)
            _sim_state["stage"] = "finals"
            finals(e, fmt)
        except Exception as error:  # noqa: BLE001 - 부가 기능이라 실패해도 앱은 계속 쓴다
            _sim_state["error"] = str(error)
            print(f"tournament simulation failed: {error}", flush=True)
        finally:
            _sim_state["running"] = False
            _sim_lock.release()

    threading.Thread(target=run, daemon=True).start()
    return True


def _head_to_head(e, fmt, a, b, games, seed):
    """a 팀이 b 팀과 games 판 (양쪽 모두 상대 6마리를 보고 4마리를 고른다)."""
    from . import recommend, simulation

    row = {"win": 0, "loss": 0, "draw": 0}
    for _, ours, theirs, battle_seed in recommend._matches(e, fmt, a, [(None, tuple(b))], games, seed):
        battle = simulation.Battle(e, fmt, [a[i] for i in ours], [b[i] for i in theirs], battle_seed, log=False,
                                   difficulty="master")
        while not battle.winner:
            battle.advance()
        row[battle.winner] += 1
    return row


def finalists(e, fmt, tour=None) -> list[dict]:
    """1차 시뮬레이션이 모두 끝났을 때의 상위 FINAL_TOP 팀 (아직이면 빈 목록)."""
    rows = ranked(e, fmt, tour)
    if not rows or any(t["sim"] is None for t in rows):
        return []
    return rows[:FINAL_TOP]


def finals_results() -> dict:
    return _read(FINALS_FILE) or {}


def finals_pending(e, fmt, tour=None) -> bool:
    top = finalists(e, fmt, tour)
    if len(top) < 2:
        return False
    stored = finals_results()
    if (stored.get("version") != _sim_version(e, tour or pool(e, fmt))
            or stored.get("teams") != [t["key"] for t in top] or not stored.get("complete")):
        return True
    # 접전이면 연장전 라운드가 남아 있는 동안 계속
    return (finals_table(stored)["verdict"] == "close"
            and (stored.get("playoff") or {}).get("rounds", 0) < PLAYOFF_ROUNDS)


def finals(e, fmt: str = "Doubles", tour: dict | None = None, *, h2h=None, compare=None, save=True) -> dict:
    """결승 리그: 상위 팀끼리 모두 FINAL_GAMES 판씩 + 메타 상대 FINAL_META_RUNS 판. 끝난 대전은 다시 돌리지 않는다."""
    from . import auto_team, parallel

    tour = tour or pool(e, fmt)
    top = finalists(e, fmt, tour)
    keys = [t["key"] for t in top]
    version = _sim_version(e, tour)
    stored = finals_results()
    if stored.get("version") != version or stored.get("teams") != keys:
        stored = {"version": version, "teams": keys, "pairs": {}, "meta": {}, "complete": False,
                  "playoff": {"rounds": 0, "contenders": []}}
    stored.setdefault("playoff", {"rounds": 0, "contenders": []})
    if len(top) < 2:
        return stored
    sets = {t["key"]: t["sets"] for t in top}
    pairs = [(a, b) for i, a in enumerate(keys) for b in keys[i + 1:] if f"{a}|{b}" not in stored["pairs"]]
    h2h = h2h or (lambda todo, games, seed: parallel.head_to_head_many(
        e, fmt, [(sets[a], sets[b]) for a, b in todo], games, seed))
    compare = compare or (lambda teams, runs, seed: parallel.compare_teams(
        e, fmt, teams, runs, seed, "master", cpu_styles=auto_team.SELECT_STYLES))
    missing_meta = [k for k in keys if k not in stored["meta"]]
    _sim_state.update(finalsTotal=len(keys) * (len(keys) - 1) // 2 + 1,
                      finalsDone=len(keys) * (len(keys) - 1) // 2 - len(pairs) + (not missing_meta))

    def write():
        if save:
            FINALS_FILE.parent.mkdir(parents=True, exist_ok=True)
            FINALS_FILE.write_text(json.dumps(stored), encoding="utf-8")

    if missing_meta:
        for k, row in zip(missing_meta, compare([sets[k] for k in missing_meta], FINAL_META_RUNS, FINAL_SEED)):
            stored["meta"][k] = {x: row[x] for x in ("win", "loss", "draw")}
        _sim_state["finalsDone"] += 1
        write()
    for start in range(0, len(pairs), 8):
        chunk = pairs[start:start + 8]
        for (a, b), row in zip(chunk, h2h(chunk, FINAL_GAMES, FINAL_SEED)):
            stored["pairs"][f"{a}|{b}"] = row
        _sim_state["finalsDone"] += len(chunk)
        write()
    # 연장전: 선두가 오차 범위 안이면 선두권(1위 승률에서 오차 폭 안에 든 팀)끼리 더 붙인다.
    while stored["playoff"]["rounds"] < PLAYOFF_ROUNDS:
        rows = finals_table({**stored, "complete": True})
        if rows["verdict"] != "close":
            break
        lead = rows["standings"][0]
        margin = lead["rate"] - lead["ci"][0] / 100
        contenders = [r["key"] for r in rows["standings"] if r["rate"] >= lead["rate"] - margin]
        rnd = stored["playoff"]["rounds"] + 1
        _sim_state.update(stage="playoff", playoffRound=rnd)
        order = {k: i for i, k in enumerate(keys)}
        todo = sorted(((a, b) for i, a in enumerate(contenders) for b in contenders[i + 1:]),
                      key=lambda ab: order[ab[0]])
        todo = [(a, b) if order[a] < order[b] else (b, a) for a, b in todo]
        for (a, b), row in zip(todo, h2h(todo, PLAYOFF_GAMES, FINAL_SEED + 1000 * rnd)):
            old = stored["pairs"].setdefault(f"{a}|{b}", {"win": 0, "loss": 0, "draw": 0})
            for x in ("win", "loss", "draw"):
                old[x] += row[x]
        for k, row in zip(contenders, compare([sets[k] for k in contenders], PLAYOFF_META, FINAL_SEED + 1000 * rnd)):
            old = stored["meta"].setdefault(k, {"win": 0, "loss": 0, "draw": 0})
            for x in ("win", "loss", "draw"):
                old[x] += row[x]
        stored["playoff"] = {"rounds": rnd, "contenders": contenders}
        write()
    stored["complete"] = True
    stored["checkedAt"] = datetime.now(timezone.utc).isoformat()
    write()
    return stored


def finals_table(stored: dict) -> dict:
    """결승 리그 결과 → 순위표와 상대 전적. 1위가 확실한지(1위의 95% 하한이 2위 승률보다 높은지)도 낸다."""
    from .battle_lab import wilson

    keys = stored.get("teams") or []
    matrix = {k: {} for k in keys}
    for pair, row in (stored.get("pairs") or {}).items():
        a, b = pair.split("|")
        if a in matrix and b in matrix:
            matrix[a][b] = row
            matrix[b][a] = {"win": row["loss"], "loss": row["win"], "draw": row["draw"]}

    def points(r):
        return r["win"] + .5 * r["draw"], r["win"] + r["loss"] + r["draw"]

    rows = []
    for k in keys:
        h_score = h_runs = 0
        series = [0, 0, 0]  # 상대별로 이긴·비긴·진 대전 수
        for other, r in matrix[k].items():
            got, n = points(r)
            h_score, h_runs = h_score + got, h_runs + n
            series[0 if got > n / 2 else 1 if got == n / 2 else 2] += 1
        meta = (stored.get("meta") or {}).get(k)
        m_score, m_runs = points(meta) if meta else (0, 0)
        runs = h_runs + m_runs
        score = h_score + m_score
        rows.append({"key": k, "rate": round(score / runs, 3) if runs else None, "runs": runs,
                     "ci": wilson(score, runs), "h2h": round(h_score / h_runs, 3) if h_runs else None,
                     "h2hRuns": h_runs, "meta": round(m_score / m_runs, 3) if m_runs else None, "metaRuns": m_runs,
                     "series": {"won": series[0], "drawn": series[1], "lost": series[2]},
                     "vs": {o: round(points(r)[0] / points(r)[1], 3) for o, r in matrix[k].items() if points(r)[1]}})
    rows.sort(key=lambda r: -(r["rate"] or 0))
    verdict, tiebreak = None, None
    playoff = stored.get("playoff") or {"rounds": 0, "contenders": []}
    if len(rows) >= 2 and stored.get("complete") and rows[0]["rate"] is not None:
        verdict = "clear" if rows[0]["ci"][0] / 100 > (rows[1]["rate"] or 0) else "close"
        # 연장전을 다 돌려도 접전이면 승자승: 두 팀의 맞대결이 오차 범위 밖으로 한쪽에 기울면 그 팀이 1위
        if verdict == "close" and playoff.get("rounds", 0) >= PLAYOFF_ROUNDS:
            a, b = rows[0]["key"], rows[1]["key"]
            direct = matrix[a].get(b)
            if direct:
                got, n = points(direct)
                if n and wilson(got, n)[0] > 50:
                    winner, loser, record = a, b, direct
                elif n and wilson(n - got, n)[0] > 50:
                    winner, loser = b, a
                    record = {"win": direct["loss"], "loss": direct["win"], "draw": direct["draw"]}
                else:
                    winner = None
                if winner:
                    if winner == b:
                        rows[0], rows[1] = rows[1], rows[0]
                    verdict = "tiebreak"
                    tiebreak = {"winner": winner, "loser": loser, **record}
            if verdict == "close":
                verdict = "tied"
    return {"standings": rows, "verdict": verdict, "tiebreak": tiebreak, "playoff": playoff}


def ranked(e, fmt: str, tour: dict | None = None) -> list[dict]:
    """대회 팀을 시뮬레이션 승률 하한(95% 신뢰 구간)으로 줄 세운다. 아직 안 돌린 팀은 뒤에 순위 가중치 순으로."""
    tour = tour or pool(e, fmt)
    stored = sim_results()
    results = stored.get("results", {}) if stored.get("version") == _sim_version(e, tour) else {}
    rows = [{**t, "sim": results.get(t["key"])} for t in tour["teams"]]
    return sorted(rows, key=lambda t: (t["sim"] is None, -(t["sim"] or {}).get("ci", [0])[0], -t["weight"]))


def _set_view(e, fmt, s: dict) -> dict:
    """대회 팀 목록과 같은 모양의 세트 상세 (시뮬레이터용으로 맞춘 세트 기준)."""
    from . import battle_lab

    named = lambda table, key: (e.d[table].get(key) or {}).get("ko") if key else None  # noqa: E731
    return {**battle_lab._brief(e.resolve(s, fmt)),
            "item": s.get("item"), "itemKo": named("items", s.get("item")),
            "ability": s.get("ability"), "abilityKo": named("abilities", s.get("ability")),
            "nature": s.get("nature"), "natureKo": (e.d.get("natures") or {}).get(s.get("nature")),
            "moves": [{"name": mv, "ko": (e.M.get(mv) or {}).get("ko"), "type": (e.M.get(mv) or {}).get("type")}
                      for mv in s.get("moves", [])],
            "points": s.get("points"), "mega": s.get("mega")}


def sim_report(e, fmt: str, limit: int = 12) -> dict:
    """화면용: 시뮬레이션 진행 상황과 상위 팀."""
    if fmt != "Doubles":
        return {"format": fmt, "status": "unavailable", "teams": []}
    tour = pool(e, fmt)
    rows = ranked(e, fmt, tour)
    done = sum(1 for t in rows if t["sim"])
    status = "running" if _sim_state["running"] else ("done" if rows and done == len(rows) else "idle")
    field = {t["key"] for t in _field(tour)}

    def view(t):
        return {"key": t["key"], "player": t["player"], "event": t["event"], "eventId": t["eventId"],
                "placing": t["placing"], "players": t["players"], "date": t["date"], "regulation": t["regulation"],
                "adjusted": t["adjusted"], "field": t["key"] in field, "sim": t["sim"],
                "members": [_set_view(e, fmt, s) for s in t["sets"]], "sets": t["sets"]}

    by_key = {t["key"]: t for t in rows}
    stored = finals_results()
    final_view = None
    if stored.get("version") == _sim_version(e, tour) and all(k in by_key for k in stored.get("teams") or []):
        table = finals_table(stored)
        final_view = {"complete": bool(stored.get("complete")), "verdict": table["verdict"],
                      "playoff": {**table["playoff"], "max": PLAYOFF_ROUNDS}, "tiebreak": table["tiebreak"],
                      "standings": [{**view(by_key[r["key"]]), "finals": r} for r in table["standings"]],
                      "checkedAt": stored.get("checkedAt")}
    running = _sim_state["running"]
    return {"format": fmt, "status": status, "done": done, "total": len(rows), "error": _sim_state["error"],
            "stage": _sim_state["stage"] if running else None, "playoffRound": _sim_state.get("playoffRound"),
            "finalsProgress": {"done": _sim_state["finalsDone"], "total": _sim_state["finalsTotal"]},
            "current": tour["current"], "regulations": tour["regulations"],
            "runs": {"meta": SIM_META_RUNS, "field": SIM_FIELD, "fieldGames": SIM_FIELD_GAMES,
                     "finalTop": FINAL_TOP, "finalGames": FINAL_GAMES, "finalMeta": FINAL_META_RUNS},
            "teams": [view(t) for t in rows[:limit] if t["sim"]], "finals": final_view,
            "checkedAt": sim_results().get("checkedAt")}
