"""대회 팀 아카이브: 온라인 대회(Limitless)의 상위 입상 팀.

출처: play.limitlesstcg.com 공개 API (/api/tournaments, /api/tournaments/{id}/standings).
최근 KEEP_DAYS 일 동안 열린 Pokémon Champions 더블 대회 중 MIN_PLAYERS 명 이상인 대회의 상위 TOP 팀을 받아
data/cache/tournaments/<id>.json 에 둔다. 끝난 대회 결과는 바뀌지 않으므로 한 번만 받는다.
"""
from __future__ import annotations

import json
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


def eligible(t: dict, now: datetime) -> bool:
    if t.get("game") != "VGC" or (t.get("players") or 0) < MIN_PLAYERS:
        return False
    when = datetime.fromisoformat(t["date"].replace("Z", "+00:00"))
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
    for path in CACHE_DIR.glob("*.json"):
        if path.name == INDEX.name:
            continue
        if (body := _read(path)) and body.get("teams"):
            out.append(body)
    out.sort(key=lambda t: t["date"], reverse=True)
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
        cutoff = (now - timedelta(days=KEEP_DAYS + 15)).isoformat()
        for path in CACHE_DIR.glob("*.json"):
            if path.name != INDEX.name and (body := _read(path)) and body.get("date", "") < cutoff:
                path.unlink(missing_ok=True)
        INDEX.write_text(json.dumps({"checkedAt": now.isoformat(), "listed": len(wanted)}), encoding="utf-8")
        return added
    finally:
        _lock.release()


def stale(now: datetime | None = None) -> bool:
    now = now or datetime.now(timezone.utc)
    last = last_checked()
    return not last or now - datetime.fromisoformat(last) > timedelta(hours=RECHECK_HOURS)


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
                      for mv in m.get("moves", [])],
            "mega": mega["name"] if mega else None}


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
    if pokemon:
        view = [{**t, "teams": [x for x in t["teams"] if any(m["id"] == pokemon for m in x["members"])]} for t in view]
        view = [t for t in view if t["teams"]]
    return {"format": fmt, "regulations": regs, "regulation": reg, "events": view[:limit], "eventCount": len(view),
            "teamCount": total, "usage": usage[:30], "checkedAt": last_checked(),
            "source": "play.limitlesstcg.com"}
