"""S~D 티어표.

점수 = 사용 순위(랭크배틀 채용 순위) 60% + 최근 시즌 상위 100위 랭커 파티 채용 비율 40%.
랭커 파티 자료가 없는 형식(싱글)과 그 시즌에 없던 포켓몬은 사용 순위만 쓴다. 점수순으로 S 6 · A 12 · B 18 · C 24 · D 나머지(80위까지).
"""
from __future__ import annotations

from . import profile, ranker_feed

TIERS = [("S", 6), ("A", 12), ("B", 18), ("C", 24), ("D", 999)]
POOL = 80


def _ranker_share(fmt: str) -> tuple[str | None, int, dict[str, int]]:
    teams = [t for t in ranker_feed.cached() if t.get("format") == fmt]
    if not teams:
        return None, 0, {}
    season = max({t["season"] for t in teams}, key=lambda s: int(s[1:]) if s[1:].isdigit() else -1)
    latest = [t for t in teams if t["season"] == season]
    count: dict[str, int] = {}
    for t in latest:
        for pid in set(t["ids"]):
            count[pid] = count.get(pid, 0) + 1
    return season, len(latest), count


def report(e, fmt: str, prev_season: str | None = None) -> dict:
    season, n_teams, count = _ranker_share(fmt)
    top_share = max(count.values(), default=0) / n_teams if n_teams else 0
    rows = []
    for p in e.ranked(fmt):
        if not e.eligible(p["id"]):
            continue
        rank = e.rank(p["id"], fmt)
        if rank is None:
            continue
        rank_score = max(0., 1 - (rank - 1) / POOL)
        # 랭커 자료 시즌에 없던 포켓몬(이번 시즌 새로 참가)은 사용 순위만으로 본다
        in_season = bool(season and p["ranks"].get(season, {}).get(fmt))
        share = count.get(p["id"], 0) / n_teams if n_teams and in_season else None
        score = rank_score  # 랭커 비율은 아래에서 합친다
        s = e.default_set(p["id"], fmt)
        mega = e.find_mega(p, stone=s["item"]) if s["item"] else None
        prev = p["ranks"].get(prev_season, {}).get(fmt) if prev_season else None
        pf = profile.playstyle(p, e.d["moves"], p["usage"].get(fmt))
        rows.append({"id": p["id"], "name": p["name"], "ko": p["ko"], "types": p["types"],
                     "sprite": mega["sprite"] if mega else p["sprite"], "mega": mega["ko"] if mega else None,
                     "rank": rank, "delta": (prev - rank) if prev else None,
                     "ranker": round(100 * share, 1) if share is not None else None,
                     "rankerTeams": count.get(p["id"], 0), "style": pf["style"], "score": score})
        if len(rows) >= POOL:
            break
    if n_teams and top_share:
        known = [(r["rank"], r["ranker"] / 100 / top_share) for r in rows if r["ranker"] is not None]
        for r in rows:
            if r["ranker"] is not None:
                norm = r["ranker"] / 100 / top_share
            else:
                # 자료가 없으면 순위가 비슷한(±5) 포켓몬의 평균 비율로 어림한다
                near = [v for k, v in known if abs(k - r["rank"]) <= 5] or [v for _, v in known]
                norm = sum(near) / len(near) if near else 0
                r["estimated"] = True
            r["score"] = .6 * r["score"] + .4 * norm
    for r in rows:
        r["score"] = round(r["score"], 3)
    rows.sort(key=lambda r: (-r["score"], r["rank"]))
    tiers, i = [], 0
    for name, size in TIERS:
        chunk = rows[i:i + size]
        i += size
        if chunk:
            tiers.append({"tier": name, "mons": chunk})
    return {"format": fmt, "rankerSeason": season, "rankerTeams": n_teams, "prevSeason": prev_season,
            "basis": "rank+ranker" if n_teams else "rank", "tiers": tiers}
