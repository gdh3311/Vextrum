"""Champions Meta Lab API.

    uvicorn app.main:app --port 8000
"""
from __future__ import annotations

import threading
import time
import uuid

import json
import re
import secrets
import sqlite3
import urllib.parse
import urllib.request
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Annotated, Literal

from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field

from . import (archive, battle_lab, collector, live_rules, official_news, parties, profile, regulation, season_notice, simulation,
               updater)
from .engine import ROLE_LABELS, Engine, weight

Format = Literal["Doubles", "Singles"]

app = FastAPI(title="Champions Meta Lab")
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

_name_tables: dict | None = None


@app.middleware("http")
async def localize_names(request, call_next):
    """X-Lang: en|ja 요청이면 응답 JSON의 한국어 이름을 그 언어 이름으로 바꾼다 (app/names.py)."""
    global _name_tables
    lang = request.headers.get("x-lang", "ko")
    response = await call_next(request)
    if lang not in ("en", "ja") or not response.headers.get("content-type", "").startswith("application/json"):
        return response
    from fastapi.responses import Response

    from . import names

    body = b"".join([chunk async for chunk in response.body_iterator])
    try:
        if _name_tables is None:
            _name_tables = names.build(engine().d)
        body = names.translate_body(body, _name_tables[lang])
    except Exception:  # 변환에 실패해도 원래 응답은 보낸다
        pass
    headers = {k: v for k, v in response.headers.items() if k.lower() != "content-length"}
    return Response(content=body, status_code=response.status_code, headers=headers, media_type="application/json")

_engine: Engine | None = None
_dataset: dict | None = None
_rule_state = None
_engine_lock = threading.Lock()
_refresh_lock = threading.Lock()
_sync_stop = threading.Event()
_data_recheck = threading.Event()
_official_data_key = None
_sync_state = {"phase": "idle", "checkedAt": None, "error": False}


def engine() -> Engine:
    global _dataset
    with _engine_lock:
        if _dataset is None:
            _dataset = (collector.load_json(collector.DATASET) if collector.DATASET.exists()
                        else collector.collect())
        return _apply_rules(_dataset)


_preview_cache: dict = {}


def preview_at(now=None):
    """다음 공식 변경(레귤레이션·시즌·밸런스)이 모두 적용된 시각 — 발표된 것이 없으면 None."""
    now = now or datetime.now(timezone.utc)
    changes = live_rules.upcoming(official_news.notices(), now)
    return changes[-1][0] + timedelta(minutes=1) if changes else None


def preview_engine() -> Engine | None:
    """'다음 시즌 규칙' 엔진: 발표된 변경이 모두 적용된 시각의 규칙. 지금 규칙과 같으면 None."""
    current = engine()
    at = preview_at()
    if at is None:
        return None
    with _engine_lock:
        rules, _ = live_rules.compile_rules(_dataset, official_news.notices(), at)
        if rules["version"] == current.d.get("rulesVersion"):
            return None
        key = (_dataset.get("dataVersion"), rules["version"], at)
        if key not in _preview_cache:
            _preview_cache.clear()
            e = Engine(_dataset, rules=rules)
            e.d["preview"] = {"at": at.isoformat()}
            _preview_cache[key] = e
        return _preview_cache[key]


def engine_for(preview: bool) -> Engine:
    if not preview:
        return engine()
    e = preview_engine()
    if e is None:
        raise HTTPException(422, "아직 발표된 다음 시즌 변경이 없습니다.")
    return e


def _apply_rules(dataset):
    """Called under the engine lock. Existing battles keep the engine they started with."""
    global _engine, _rule_state, _name_tables
    now = datetime.now(timezone.utc)
    minute = now.replace(second=0, microsecond=0)
    notices = official_news.notices()
    if (_rule_state is None or _rule_state[0] is not dataset or _rule_state[1] is not notices
            or _rule_state[2] != minute):
        rules, alerts = live_rules.compile_rules(dataset, notices, now)
        if (_engine is None or _engine.d.get("dataVersion") != dataset.get("dataVersion")
                or _engine.d.get("rulesVersion") != rules["version"]):
            _engine = Engine(dataset, rules=rules)
            _name_tables = None
        _rule_state = dataset, notices, minute, alerts, rules.get("notes", [])
    return _engine


def brief(e: Engine, p: dict, fmt: str) -> dict:
    u = p["usage"].get(fmt)
    return {"id": p["id"], "name": p["name"], "ko": p["ko"], "sprite": p["sprite"], "types": p["types"],
            "rank": u["rank"] if u else None}


def selected_season(e: Engine, season: str | None) -> tuple[str | None, list[str]]:
    seasons = [s for s in e.d["seasons"] if s != "Current"]
    if season and season not in seasons:
        raise HTTPException(404, "unknown season")
    return season or (seasons[0] if seasons else None), seasons


def past_ranks(fmt: str, days: int) -> dict[str, int]:
    """자체 스냅샷에서 N일 전(또는 그 이전 가장 가까운 날)의 순위."""
    if not collector.HISTORY_DB.exists():
        return {}
    con = sqlite3.connect(collector.HISTORY_DB)
    try:
        cutoff = (date.today() - timedelta(days=days)).isoformat()
        row = con.execute("SELECT MAX(day) FROM rank_snapshots WHERE format=? AND day<=?", (fmt, cutoff)).fetchone()
        if not row or not row[0]:
            return {}
        return dict(con.execute("SELECT pokemon_id, rank FROM rank_snapshots WHERE format=? AND day=?",
                                (fmt, row[0])).fetchall())
    finally:
        con.close()


@app.get("/api/info")
def info():
    e = engine()
    d = e.d
    seasons = [s for s in d["seasons"] if s != "Current"]
    from .regulation import provenance, source_season

    return {"provenance": provenance(d), "generatedAt": d["generatedAt"], "dataVersion": d["dataVersion"], "seasons": seasons,
            "currentSeason": source_season(d), "formats": d["formats"],
            "attribution": d["attribution"], "source": d["source"], "roles": ROLE_LABELS,
            "natures": {n: {"ko": d["natures"].get(n), "up": collector_nature(n)[0], "down": collector_nature(n)[1]}
                        for n in sorted(d["natures"])}}


def collector_nature(n: str):
    from .typechart import NATURES
    return NATURES.get(n, (None, None))


@app.get("/api/meta")
def meta(format: Format = "Doubles", top: int = Query(50, ge=5, le=300), season: str | None = None):
    e = engine()
    d = e.d
    season, seasons = selected_season(e, season)
    historical = bool(seasons and season != seasons[0])
    index = seasons.index(season) if season else -1
    prev_season = seasons[index + 1] if index + 1 < len(seasons) else None
    week = {} if historical else past_ranks(format, 7)
    ranked = (sorted((p for p in e.P.values() if archive.rank(p, season, format)),
                     key=lambda p: archive.rank(p, season, format)) if historical else e.ranked(format))
    rows = []
    for p in ranked:
        prev = p["ranks"].get(prev_season, {}).get(format) if prev_season else None
        if historical:
            rank = archive.rank(p, season, format)
            values = archive.summary(e, season, format, p["id"]).get("values", {})
            item = next(iter(values.get("held_item", [])), None)
            moves = values.get("move", [])[:4]
        else:
            rank = p["usage"][format]["rank"]
            s = e.default_set(p["id"], format)
            item, moves = s["item"], s["moves"]
        mega = e.find_mega(p, stone=item)
        rows.append({**brief(e, p, format), "rank": rank, "prevRank": prev, "delta": (prev - rank) if prev else None,
                     "weekDelta": (week[p["id"]] - rank) if p["id"] in week else None,
                     "isNew": prev is None, "topItem": item,
                     "topItemKo": (d["items"].get(item) or {}).get("ko"),
                     "topMoves": [{"name": m, "ko": d["moves"][m]["ko"], "type": d["moves"][m]["type"]}
                                  for m in moves if m in d["moves"]],
                     "megaSprite": mega["sprite"] if mega else None,
                     "megaName": mega["name"] if mega else None, "megaKo": mega["ko"] if mega else None})
    movers = [r for r in rows if r["delta"] is not None and r["rank"] <= 80]
    rising = sorted([r for r in movers if r["delta"] >= 5], key=lambda r: -r["delta"] / (r["rank"] ** 0.5))[:8]
    falling = sorted([r for r in movers if r["delta"] <= -5], key=lambda r: r["delta"] / (r["rank"] ** 0.5))[:8]
    result = {"format": format, "season": season, "seasons": seasons, "historical": historical,
              "officialSeason": season_notice.active_notice(e),
              "officialNews": official_news.public_notices(),
              "prevSeason": prev_season, "generatedAt": archive.date(e, season) if historical else d["generatedAt"],
              "attribution": d["attribution"], "source": d["source"], "total": len(rows), "hasWeekTrend": bool(week),
              "ranking": rows[:top], "rising": rising, "falling": falling}
    if historical:
        return {**result, "topMegas": [], "topMoves": [], "topItems": [], "topAbilities": []}

    def aggregate(kind: str, n: int = 12, scope: int = 50):
        acc: dict[str, float] = {}
        wsum = 0.0
        for p in ranked[:scope]:
            u = p["usage"][format]
            w = weight(u["rank"])
            wsum += w
            for x in u[kind]:
                acc[x["name"]] = acc.get(x["name"], 0) + w * x["pct"]
        ko = d["moves"] if kind == "moves" else d["items"] if kind == "items" else d["abilities"]
        return [{"name": k, "ko": (ko.get(k) or {}).get("ko"), "share": round(v / wsum, 1),
                 **({"type": d["moves"][k]["type"]} if kind == "moves" and k in d["moves"] else {})}
                for k, v in sorted(acc.items(), key=lambda kv: -kv[1])[:n]]

    megas = []
    for p in ranked[:120]:
        u = p["usage"][format]
        for it in u["items"]:
            m = e.find_mega(p, stone=it["name"])
            if m and it["pct"] >= 10:
                megas.append({"id": p["id"], "name": m["name"], "ko": m["ko"], "sprite": m["sprite"],
                              "types": m["types"], "rank": u["rank"], "pct": it["pct"], "stone": it["name"],
                              "_s": weight(u["rank"]) * it["pct"]})
    megas.sort(key=lambda m: -m.pop("_s"))

    return {**result, "topMegas": megas[:10], "topMoves": aggregate("moves"),
            "topItems": aggregate("items"), "topAbilities": aggregate("abilities", 10)}


@app.get("/api/pokemon")
def pokemon_list(preview: bool = False):
    e = engine_for(preview)
    out = []
    for p in e.P.values():
        out.append({"id": p["id"], "name": p["name"], "ko": p["ko"], "sprite": p["sprite"], "types": p["types"],
                    "eligible": e.eligible(p["id"]), "provisional": bool(p.get("provisional")),
                    "ranks": {f: u["rank"] for f, u in p["usage"].items()},
                    "megas": [{"name": m["name"], "ko": m["ko"], "sprite": m["sprite"], "stone": m["stone"]}
                              for m in e.mega_forms(p)]})
    return out


@app.get("/api/pokemon/{pid}")
def pokemon_detail(pid: str, format: Format = "Doubles", season: str | None = None):
    e = engine()
    p = e.P.get(pid)
    if not p:
        raise HTTPException(404, "unknown pokemon")
    d = e.d
    season, seasons = selected_season(e, season)
    historical = bool(seasons and season != seasons[0])
    snapshot_date = None
    preview_only = False
    rank = archive.rank(p, season, format) if historical else e.rank(pid, format)
    if historical and rank:
        try:
            u, snapshot_date = archive.usage(e, season, format, pid)
        except (OSError, ValueError):
            u = None
        if u is None:
            u = archive.preview(e, season, format, pid)
            preview_only = u is not None
            snapshot_date = archive.date(e, season)
    else:
        u = None if historical else p["usage"].get(format)

    def named(rows, table):
        return [{**r, "ko": (table.get(r["name"]) or {}).get("ko")} for r in rows]

    usage = None
    if u:
        usage = {
            "rank": rank,
            "moves": [{**r, **{key: d["moves"].get(r["name"], {}).get(key) for key in ("ko", "type", "category", "power")}}
                      for r in u["moves"]],
            "items": named(u["items"], d["items"]), "abilities": named(u["abilities"], d["abilities"]),
            "natures": [{**r, "ko": d["natures"].get(r["name"])} for r in u["natures"]],
            "spreads": u["spreads"],
            "teammates": [{**brief(e, e.P[t], format),
                           "rank": archive.rank(e.P[t], season, format) if historical else e.rank(t, format)}
                          for t in u["teammates"] if t in e.P],
        }
    seasons = [s for s in reversed(d["seasons"]) if s != "Current"]
    return {
        **brief(e, p, format), "rank": rank, "season": season, "snapshotDate": snapshot_date, "previewOnly": preview_only,
        "abilities": [{"name": a, "ko": (d["abilities"].get(a) or {}).get("ko")}
                                             for a in p["abilities"]],
        "stats": p["stats"],
        "profile": profile.playstyle(p, d["moves"], u),
        "eligible": None if historical else e.eligible(pid),
        "megas": [{**m, "abilities": [{"name": a, "ko": (d["abilities"].get(a) or {}).get("ko")}
                                      for a in m["abilities"]]} for m in (p["megas"] if historical else e.mega_forms(p))],
        "usage": usage,
        "history": [{"season": s, "rank": p["ranks"].get(s, {}).get(format)} for s in seasons],
        "learnset": [{"name": m, "id": e.move_ids[m], **{k: d["moves"][m][k] for k in ("ko", "type", "category", "power", "accuracy",
                                                                   "priority")}} for m in p["learnset"]],
        "defaultSet": None if historical else e.default_set(pid, format),
        "resolved": None if historical else e.describe(e.default_resolved(pid, format), format),
        **(e.counters_and_targets(pid, format) if u and not historical else {"counters": [], "targets": []}),
    }


@app.get("/api/tournaments")
def tournament_archive(format: Format = "Doubles", regulation: str | None = None, pokemon: str | None = None,
                       limit: int = Query(30, ge=1, le=100)):
    """대회 팀 아카이브: 최근 온라인 대회 상위 8팀과 그 안의 채용 순위. 오래됐으면 뒤에서 새로 받는다."""
    from . import tournaments

    tournaments.refresh_in_background()
    return tournaments.report(engine(), format, regulation, pokemon, limit)


@app.get("/api/tournaments/sim")
def tournament_simulation(format: Format = "Doubles", limit: int = Query(12, ge=1, le=60)):
    """대회 팀 시뮬레이션 순위. 아직 안 돌린 팀이 있으면 뒤에서 돌리기 시작한다 (진행 상황은 다시 부르면 보인다)."""
    from . import tournaments

    e = engine()
    out = tournaments.sim_report(e, format, limit)
    if (out["status"] == "idle" and out["total"]) or (out["status"] == "done" and tournaments.finals_pending(e, format)):
        if tournaments.simulate_in_background(e, format):
            out["status"] = "running"
    return out


@app.get("/api/tiers")
def tier_list(format: Format = "Doubles"):
    """S~D 티어표: 사용 순위와 최근 시즌 상위 랭커 파티 채용 비율로 나눈다."""
    from . import tiers

    e = engine()
    _, seasons = selected_season(e, None)
    return tiers.report(e, format, seasons[1] if len(seasons) > 1 else None)


@app.get("/api/speed-quiz")
def speed_quiz(format: Format = "Doubles", top: int = 60):
    """스피드 퀴즈 문제용: 메타 상위 포켓몬의 흔한 세트 기준 Lv.50 실제 스피드."""
    e = engine()
    out = []
    for p in e.ranked(format):
        if len(out) >= max(10, min(top, 150)):
            break
        if not e.eligible(p["id"]):
            continue
        r = e.default_resolved(p["id"], format)
        out.append({"id": p["id"], "name": r["name"], "ko": r["ko"] or p["ko"], "sprite": r["sprite"], "types": r["types"],
                    "rank": e.rank(p["id"], format), "base": (e.find_mega(p, name=r["mega"]) or p)["stats"]["spe"] - 20,
                    "stat": r["stats"]["spe"], "speed": int(r["speed"]), "points": r["points"]["spe"],
                    "nature": r["nature"], "natureKo": (e.d.get("natures") or {}).get(r["nature"]),
                    "item": r["item"] and {"name": r["item"], "ko": (e.d["items"].get(r["item"]) or {}).get("ko")},
                    "scarf": r["item"] == "Choice Scarf", "mega": bool(r["mega"])})
    return out


@app.get("/api/season-new")
def season_new(format: Format = "Doubles"):
    """이번 레귤레이션에서 새로 나온 포켓몬·메가진화·도구와 예상 쓰임새."""
    from . import season_new as report

    return report.report(engine(), format) or {"regulation": None, "pokemon": [], "megas": [], "items": []}


@app.get("/api/items")
def items():
    e = engine()
    stones = {m["stone"] for p in e.P.values() for m in p["megas"] if m["stone"]}
    text = _item_text()
    return [{"name": n, "ko": v["ko"], "stone": n in stones, "desc": text.get(n)}
            for n, v in e.d["items"].items() if e.item_allowed(n)]


_item_text_cache: dict | None = None


def _item_text() -> dict:
    """도구 설명 (tools/build_item_text.py 가 만든 app/item_text.json, 언어별 ko/en/ja)."""
    global _item_text_cache
    if _item_text_cache is None:
        path = Path(__file__).resolve().parent / "item_text.json"
        _item_text_cache = json.loads(path.read_text(encoding="utf-8")) if path.is_file() else {}
    return _item_text_cache


class TeamSet(BaseModel):
    id: str
    moves: list[str] | None = None
    item: str | None = None
    ability: str | None = None
    nature: str | None = None
    points: dict[str, int] | None = None
    mega: str | None = None


class TeamRequest(BaseModel):
    format: Format = "Doubles"
    team: list[TeamSet]
    topN: int = 20


class AutoTeamRequest(BaseModel):
    format: Format = "Doubles"
    styles: list[str] = Field(default_factory=list, max_length=8)
    avoid: list[str] = Field(default_factory=list, max_length=13)  # 비선호 전략
    include: list[str] = Field(default_factory=list, max_length=5)
    locked: list[TeamSet] = Field(default_factory=list, max_length=5)
    exclude: list[str] = Field(default_factory=list, max_length=12)
    objective: Literal["win", "stability", "ranker"] = "win"
    depth: Literal["quick", "standard", "deep"] = "standard"
    cpu: Literal["ultra", "master", "champion"] = "ultra"
    joker: Literal["off", "allow", "force"] = "allow"
    mega: Literal["auto", "one", "none"] = "auto"
    core: Literal["", "fwg", "dsf", "resist"] = ""
    tune: Literal["off", "quick", "standard", "deep"] = "standard"
    rankers: bool = True
    tournaments: Literal["off", "reference", "base"] = "reference"  # 대회 팀 자료 쓰기
    originality: Literal["meta", "balanced", "unique"] = "balanced"
    engine: Literal["v1", "v2", "v3", "v4", "v5", "v6", "v7"] = "v7"
    preview: bool = False  # True: 발표된 다음 시즌 규칙으로 (season_preview)
    fresh: bool = Field(default=False, exclude=True)  # True: 같은 조건의 저장된 결과가 있어도 새로 만든다


@app.post("/api/team/build")
def auto_team(req: AutoTeamRequest):
    from . import auto_team as builder

    locked = [s.model_dump(exclude_unset=True) for s in req.locked]
    try:
        return builder.build(engine_for(req.preview), req.format, req.styles, req.include, locked,
                             exclude=req.exclude, objective=req.objective, depth=req.depth, cpu=req.cpu,
                             joker=req.joker, mega=req.mega, core=req.core, tune=req.tune, rankers=req.rankers,
                             originality=req.originality, engine=req.engine, avoid=req.avoid,
                             tournaments=req.tournaments)
    except ValueError as error:
        raise HTTPException(422, str(error)) from error


class _BuildCancelled(Exception):
    pass


_build_jobs: dict[str, dict] = {}
_build_lock = threading.Lock()
# 같은 조건·같은 데이터로 다시 만들면 결과가 같으므로 최근 결과를 다시 쓴다 (화면을 오가도 바로 보이게).
_build_cache: dict[tuple, dict] = {}
BUILD_CACHE_SIZE = 6


def _build_key(e, req):
    from .regulation import SIMULATOR_VERSION

    from . import tournaments

    # 대회 자료를 쓰면 새 대회·새 시뮬레이션 결과가 들어올 때 다시 만든다
    tour = ((tournaments.last_checked(), tournaments.sim_results().get("checkedAt"))
            if req.tournaments != "off" else None)
    return (req.model_dump_json(), e.d.get("dataVersion"), e.d.get("rulesVersion"), SIMULATOR_VERSION, tour)


def _remember_build(key, result):
    with _build_lock:
        _build_cache.pop(key, None)
        _build_cache[key] = result
        while len(_build_cache) > BUILD_CACHE_SIZE:
            _build_cache.pop(next(iter(_build_cache)))


@app.post("/api/team/build/start")
def start_team_build(req: AutoTeamRequest):
    """팀 자동 구성을 뒤에서 돌리고 작업 번호를 돌려준다. 진행 상황은 GET /api/team/build/{job} 으로 받는다."""
    from . import auto_team as builder

    e = engine_for(req.preview)
    locked = [s.model_dump(exclude_unset=True) for s in req.locked]
    job = uuid.uuid4().hex[:12]
    cache_key = _build_key(e, req)
    entry = {"state": "running", "progress": None, "result": None, "error": None, "created": time.time()}
    with _build_lock:
        for key in [k for k, v in _build_jobs.items() if time.time() - v["created"] > 1800]:
            _build_jobs.pop(key, None)
        _build_jobs[job] = entry
        cached = _build_cache.get(cache_key)
    if cached is not None and not req.fresh:
        entry.update(state="done", result={**cached, "cached": True})
        return {"id": job, "cached": True}

    def report(snapshot):
        if entry.get("cancel"):
            raise _BuildCancelled()
        entry["progress"] = snapshot

    def run():
        from .research import LAB

        LAB.busy += 1  # 자동 연구는 팀 구성이 끝날 때까지 쉰다
        try:
            entry["result"] = builder.build(
                e, req.format, req.styles, req.include, locked, exclude=req.exclude, objective=req.objective,
                depth=req.depth, cpu=req.cpu, joker=req.joker, mega=req.mega, core=req.core, tune=req.tune,
                rankers=req.rankers, originality=req.originality, engine=req.engine, progress=report,
                avoid=req.avoid, tournaments=req.tournaments)
            _remember_build(cache_key, entry["result"])
            entry["state"] = "done"
        except _BuildCancelled:
            entry["state"] = "cancelled"
        except ValueError as error:
            entry.update(state="error", error=str(error))
        except Exception:  # noqa: BLE001 - 앱에 실패를 알리고 서버 로그에 남긴다
            import traceback

            traceback.print_exc()
            entry.update(state="error", error="팀을 만드는 중 오류가 났습니다. 다시 시도해 주세요.")
        finally:
            LAB.busy -= 1

    threading.Thread(target=run, daemon=True, name=f"team-build-{job}").start()
    return {"id": job}


@app.post("/api/team/build/{job}/cancel")
def cancel_team_build(job: str):
    """그만 보기: 서버 계산도 멈춰 다음 팀 구성이 느려지지 않게 한다."""
    entry = _build_jobs.get(job)
    if entry is None:
        raise HTTPException(404, "작업을 찾을 수 없습니다")
    if entry["state"] == "running":
        entry["cancel"] = True
    return {"state": entry["state"]}


@app.get("/api/team/build/{job}")
def team_build_status(job: str):
    entry = _build_jobs.get(job)
    if entry is None:
        raise HTTPException(404, "작업을 찾을 수 없습니다")
    body = {"state": entry["state"], "progress": entry["progress"], "error": entry["error"]}
    if entry["state"] == "done":
        body["result"] = entry["result"]
    return body


class ResearchControl(BaseModel):
    running: bool | None = None
    intensity: Literal["low", "normal", "max"] | None = None


@app.on_event("startup")
def start_research():
    """사용자가 직접 켜 둔 경우에만 다시 시작한다."""
    from .research import LAB

    if LAB.setting("opted_in", False):
        LAB.start(engine)


@app.get("/api/research/status")
def research_status(format: Format = "Doubles"):
    from .research import LAB

    return LAB.status(engine(), format)


@app.get("/api/research/control")
def research_control_state():
    from .research import LAB

    return LAB.control_state()


@app.post("/api/research/control")
def research_control(req: ResearchControl):
    from .research import LAB

    if req.intensity:
        LAB.set_setting("intensity", req.intensity)
    if req.running is True:
        if not LAB.start(engine):
            raise HTTPException(409, "연구를 멈추는 중입니다. 중지가 끝나면 다시 켤 수 있습니다.")
    elif req.running is False:
        LAB.stop()
    return LAB.control_state()


@app.get("/api/research/teams")
def research_teams(format: Format = "Doubles", bucket: str | None = None, archetype: str | None = None,
                   limit: int = Query(24, ge=1, le=60)):
    from .research import LAB

    return {"teams": LAB.leaderboard(engine(), format, bucket or None, archetype or None, limit)}


@app.get("/api/research/insights")
def research_insights(format: Format = "Doubles"):
    from .research import LAB

    return LAB.insights(engine(), format)


@app.get("/api/parties")
def party_list(format: Format = "Doubles"):
    e = engine()
    season, seasons = selected_season(e, None)
    return {"season": season, "seasons": seasons, "published": parties.published(e, format),
            "recommended": parties.recommended(e, format)}


@app.get("/api/parties/simulated")
def simulated_parties(format: Format = "Doubles", joker: Literal["off", "allow", "force"] = "allow",
                      depth: Literal["quick", "standard", "deep"] = "standard",
                      cpu: Literal["ultra", "master", "champion"] = "ultra",
                      styles: str = "", rankerWeight: float = Query(.5, ge=0, le=1)):
    """랭커 코어·전략·조커를 시작점으로 만든 후보를 메타 상대군과 랭커 파티 상대로 검증한 추천."""
    from . import recommend

    keys = tuple(k for k in styles.split(",") if k)
    try:
        return recommend.cached(engine(), format, joker, depth, cpu, keys, round(rankerWeight, 2))
    except ValueError as error:
        raise HTTPException(422, str(error)) from error


@app.get("/api/parties/research")
def party_research(format: Format = "Doubles"):
    from . import recommend

    e = engine()
    return {"rankers": len(recommend.ranker_rosters(e, format)),
            "cores": [{"ids": list(r["ids"]), "names": [e.P[p]["ko"] or e.P[p]["name"] for p in r["ids"]],
                       "sprites": [e.P[p]["sprite"] for p in r["ids"]], "teams": r["teams"],
                       "share": r["share"], "lift": r["lift"]}
                      for r in [*recommend.ranker_cores(e, format, 3, 6)[:3], *recommend.ranker_cores(e, format, 2, 10)[:6]]],
            "jokerRank": recommend.JOKER_RANK}


class BattleRequest(BaseModel):
    format: Format = "Doubles"
    team: list[TeamSet] = Field(min_length=1, max_length=6)
    seed: int | None = Field(default=None, ge=0, lt=2 ** 31)
    opponentPool: Literal["search", "holdout"] = "search"


class BattleStart(BattleRequest):
    selection: list[str] | None = Field(default=None, min_length=1, max_length=4)
    difficulty: simulation.Difficulty = "master"
    manual: bool = False
    cpuStyle: Literal["balanced", "aggressive", "defensive", "setup", "pivot", "counter"] | None = None


class BatchRequest(BattleRequest):
    runs: int = Field(default=50, ge=1, le=200)
    difficulty: simulation.Difficulty = "master"


class PickVerification(BattleRequest):
    selection: list[str] = Field(min_length=1, max_length=4)
    style: str | None = None


class MoveAction(BaseModel):
    slot: int
    kind: Literal["move"]
    move: str
    target: int | None = None


class SwitchAction(BaseModel):
    slot: int
    kind: Literal["switch"]
    target: int


class WaitAction(BaseModel):
    slot: int
    kind: Literal["wait"]


class BattleTurn(BaseModel):
    turn: int = Field(ge=1, le=simulation.MAX_TURNS)
    megaSlot: int | None = Field(default=None, ge=0, le=1)
    actions: list[Annotated[MoveAction | SwitchAction | WaitAction, Field(discriminator="kind")]] | None = Field(
        default=None, max_length=2)


class BattleReplacement(BaseModel):
    turn: int = Field(ge=1, le=simulation.MAX_TURNS)
    choices: dict[int, int] = Field(min_length=1, max_length=2)
    phase: int | None = Field(default=None, ge=1)


_battles = simulation.Sessions()


def battle_team(e: Engine, req: BattleRequest) -> list[dict]:
    ids = {s.id for s in req.team}
    if not ids <= e.P.keys() or len(ids) != len(req.team):
        raise HTTPException(422, "팀에 서로 다른 포켓몬을 넣어 주세요.")
    if any(not e.eligible(pid) for pid in ids):
        raise HTTPException(422, "현재 규정의 참가 가능 목록에 없는 포켓몬이 팀에 있습니다.")
    if any(not e.mega_item_allowed(e.P[s.id], s.item) or
           (s.mega and not e.find_mega(e.P[s.id], name=s.mega)) for s in req.team):
        raise HTTPException(422, "현재 규정에서 사용할 수 없는 메가 폼이나 도구가 팀에 있습니다.")
    return [s.model_dump(exclude_unset=True) for s in req.team]


def battle_seed(req: BattleRequest) -> int:
    return req.seed if req.seed is not None else secrets.randbelow(2 ** 31)


@app.post("/api/battle/scout")
def scout_battle(req: BattleRequest):
    e = engine()
    try:
        return battle_lab.scout(e, req.format, battle_team(e, req), battle_seed(req), req.opponentPool)
    except ValueError as error:
        raise HTTPException(422, str(error)) from error


@app.post("/api/battle/start")
def start_battle(req: BattleStart):
    e = engine()
    try:
        seed = battle_seed(req)
        styles = battle_lab.PRACTICE_STYLES
        style = req.cpuStyle or (styles[(seed // 17) % len(styles)] if req.manual else "balanced")
        return _battles.start(battle_lab.start(e, req.format, battle_team(e, req), seed, req.selection,
                                              req.difficulty, manual=req.manual, cpu_style=style,
                                              split=req.opponentPool))
    except ValueError as error:
        raise HTTPException(422, str(error)) from error


@app.post("/api/battle/{battle_id}/turn")
def battle_turn(battle_id: str, req: BattleTurn):
    actions = [a.model_dump() for a in req.actions] if req.actions is not None else None
    try:
        return _battles.advance(battle_id, req.turn, actions, req.megaSlot)
    except KeyError as error:
        raise HTTPException(404, "battle expired") from error
    except ValueError as error:
        raise HTTPException(422, str(error)) from error


@app.post("/api/battle/batch")
def simulate_battles(req: BatchRequest):
    e = engine()
    try:
        return battle_lab.batch(e, req.format, battle_team(e, req), req.runs, battle_seed(req), req.difficulty)
    except ValueError as error:
        raise HTTPException(422, str(error)) from error


@app.post("/api/team/guide/verify")
def verify_team_guide(req: PickVerification):
    from . import guide

    e = engine()
    team = battle_team(e, req)
    try:
        result = battle_lab.verify_pick(e, req.format, team, req.selection, req.style,
                                        seed=battle_seed(req))
        result["plans"] = guide.selection_evidence(e, req.format, battle_lab._resolve(e, req.format, team), result)
        return result
    except ValueError as error:
        raise HTTPException(422, str(error)) from error


@app.post("/api/battle/{battle_id}/replace")
def replace_battle_member(battle_id: str, req: BattleReplacement):
    try:
        return _battles.replace(battle_id, req.turn, req.choices, req.phase)
    except KeyError as error:
        raise HTTPException(404, "battle expired") from error
    except ValueError as error:
        raise HTTPException(422, str(error)) from error


@app.post("/api/team/analyze")
def analyze(req: TeamRequest):
    e = engine()
    from . import guide

    sets = [s.model_dump(exclude_unset=True) for s in req.team[:6]]
    top_n = max(5, min(50, req.topN))
    res = e.analyze_team(sets, req.format, top_n)
    res["guide"] = guide.team_guide(e, sets, req.format, top_n)
    ineligible = [e.P[s["id"]]["ko"] or e.P[s["id"]]["name"] for s in sets
                  if s["id"] in e.P and not e.eligible(s["id"])]
    warnings = rule_warnings(res.get("members", []), e.item_clause)
    banned = [s["item"] for s in sets if s["id"] in e.P and not e.mega_item_allowed(e.P[s["id"]], s.get("item"))]
    if banned:
        warnings.append({"kind": "rule", "severity": "high", "text": "현재 규정에서 사용할 수 없는 도구",
                         "detail": ", ".join(banned)})
    if ineligible:
        warnings.append({"kind": "rule", "severity": "high", "text": "현재 규정으로 참가할 수 없는 포켓몬",
                         "detail": ", ".join(ineligible)})
    res["warnings"] = warnings + res.get("warnings", [])
    return res


def rule_warnings(members: list[dict], item_clause=True) -> list[dict]:
    """대전 규칙에 걸리는 구성: 같은 포켓몬·같은 도구 중복, 기술이 4개 미만."""
    out = []

    def dup(values):
        seen, d = set(), []
        for v in values:
            if v and v in seen and v not in d:
                d.append(v)
            seen.add(v)
        return d

    name = {m["baseName"]: m["ko"] or m["name"] for m in members}
    species = dup([m["baseName"].split("-")[0] for m in members])
    if species:
        out.append({"kind": "rule", "severity": "high", "text": "같은 포켓몬이 두 번 들어 있습니다",
                    "detail": "한 팀에 같은 종류는 한 마리만 넣을 수 있습니다: " + ", ".join(name.get(s, s) for s in species)})
    items = dup([m["item"] for m in members])
    if item_clause and items:
        ko = {m["item"]: m.get("itemKo") or m["item"] for m in members}
        out.append({"kind": "rule", "severity": "high", "text": "같은 도구를 두 마리가 지니고 있습니다",
                    "detail": "도구는 팀 안에서 겹칠 수 없습니다: " + ", ".join(ko[i] for i in items)})
    short = [m["ko"] or m["name"] for m in members if len(m["moves"]) < 4]
    if short:
        out.append({"kind": "rule", "severity": "mid", "text": "기술이 4개 미만인 포켓몬이 있습니다",
                    "detail": ", ".join(short)})
    return out


class EnemyRequest(BaseModel):
    format: Format = "Doubles"
    enemy: list[str]
    team: list[TeamSet] = []
    enemyLead: list[str] = Field(default_factory=list, max_length=2)
    lockedBring: list[str] = Field(default_factory=list, max_length=4)


@app.post("/api/enemy/analyze")
def analyze_enemy(req: EnemyRequest):
    from . import enemy as enemy_mod

    sets = [s.model_dump(exclude_unset=True) for s in req.team[:6]]
    return enemy_mod.analyze_enemy(engine(), req.enemy[:6], sets, req.format, req.enemyLead, req.lockedBring)


class LabRequest(BaseModel):
    format: Format = "Doubles"
    id: str
    set: TeamSet | None = None
    topN: int = 20


@app.post("/api/lab")
def lab_view(req: LabRequest):
    """한 포켓몬의 세트 기준 메타 상성표·파트너·운용법."""
    from . import lab

    e = engine()
    if req.id not in e.P:
        raise HTTPException(404, "unknown pokemon")
    s = req.set.model_dump(exclude_unset=True) if req.set else None
    return lab.lab(e, req.id, s, req.format, max(5, min(60, req.topN)))


class DuelRequest(BaseModel):
    format: Format = "Doubles"
    me: TeamSet
    foe: TeamSet


@app.post("/api/duel")
def duel_view(req: DuelRequest):
    """두 세트의 1:1 상세: 기술별 데미지 범위, 확정수, 스피드."""
    from . import lab

    e = engine()
    if req.me.id not in e.P or req.foe.id not in e.P:
        raise HTTPException(404, "unknown pokemon")
    a = e.resolve(req.me.model_dump(exclude_unset=True), req.format)
    foe = req.foe.model_dump(exclude_unset=True)
    base = e.default_set(req.foe.id, req.format)
    if "item" in foe and "mega" not in foe:  # 도구만 바꿔 보면 메가 여부도 따라간다
        m = e.find_mega(e.P[req.foe.id], stone=foe["item"])
        foe["mega"] = m["name"] if m else None
    b = e.resolve({**base, **foe}, req.format)
    return lab.duel(e, a, b, req.format)


class SpeedRequest(BaseModel):
    preview: bool = False
    format: Format = "Doubles"
    topN: int = 60
    team: list[TeamSet] = []


@app.post("/api/speed")
def speed_tiers(req: SpeedRequest):
    """메타 상위권의 실전 스피드 분포와 내 팀 스피드"""
    from . import speed

    e = engine_for(req.preview)
    return {"format": req.format,
            "meta": speed.meta_rows(e, req.format, max(10, min(150, req.topN))),
            "team": speed.team_rows(e, req.format, [s.model_dump(exclude_unset=True) for s in req.team[:6]])}


class DamageRequest(BaseModel):
    format: Format = "Doubles"
    attacker: TeamSet
    defender: TeamSet
    weather: Literal["auto", "none", "sun", "rain", "sand", "snow"] = "auto"
    spread: bool | None = None
    crit: bool = False
    helpingHand: bool = False
    screen: bool = False
    psychicTerrain: bool = False
    atkStage: int = Field(0, ge=-6, le=6)
    defStage: int = Field(0, ge=-6, le=6)
    hpPct: int = Field(100, ge=1, le=100)
    preview: bool = False


@app.post("/api/damage")
def damage_calc(req: DamageRequest):
    """데미지 계산기: 공격 측 기술 4개 각각의 최소~최대 데미지와 몇 번에 쓰러뜨리는지."""
    from . import damage_calc as dc

    e = engine_for(req.preview)
    if req.attacker.id not in e.P or req.defender.id not in e.P:
        raise HTTPException(404, "포켓몬을 찾을 수 없습니다")
    return dc.calc(e, req.format, req.attacker.model_dump(exclude_unset=True), req.defender.model_dump(exclude_unset=True),
                   weather=req.weather, spread=req.spread, crit=req.crit, helping_hand=req.helpingHand,
                   screen=req.screen, atk_stage=req.atkStage, def_stage=req.defStage,
                   psychic_terrain=req.psychicTerrain, hp_pct=req.hpPct)


class SolveRequest(DamageRequest):
    move: str
    hits: int = Field(1, ge=1, le=3)


@app.post("/api/damage/solve")
def damage_solve(req: SolveRequest):
    """능력 포인트 역산: 이 기술을 버티려면 / 확정으로 쓰러뜨리려면 몇 포인트가 필요한가."""
    from . import damage_calc as dc

    e = engine_for(req.preview)
    if req.attacker.id not in e.P or req.defender.id not in e.P:
        raise HTTPException(404, "포켓몬을 찾을 수 없습니다")
    return dc.solve(e, req.format, req.attacker.model_dump(exclude_unset=True), req.defender.model_dump(exclude_unset=True),
                    req.move, req.hits, weather=req.weather, spread=req.spread, crit=req.crit,
                    helping_hand=req.helpingHand, screen=req.screen, atk_stage=req.atkStage, def_stage=req.defStage,
                    psychic_terrain=req.psychicTerrain, hp_pct=req.hpPct)


class PasteRequest(BaseModel):
    url: str


@app.post("/api/pokepaste")
def pokepaste(req: PasteRequest):
    """pokepast.es 링크의 팀 텍스트를 가져온다 (앱의 Showdown 가져오기로 넘긴다)."""
    import urllib.request

    m = re.match(r"^https?://(?:www\.)?pokepast\.es/([0-9a-fA-F]{8,32})(?:/raw)?/?$", req.url.strip())
    if not m:
        raise HTTPException(400, "pokepast.es 링크가 아닙니다")
    try:
        with urllib.request.urlopen(urllib.request.Request(
                f"https://pokepast.es/{m.group(1)}/raw", headers=collector.UA), timeout=15) as r:
            text = r.read(200_000).decode("utf-8", "replace")
    except Exception:
        raise HTTPException(502, "팀을 불러오지 못했습니다")
    return {"text": text}


@app.get("/api/jokers")
def jokers(format: Format = "Doubles", minRank: int = Query(50, ge=10, le=260), topN: int = Query(20, ge=5, le=50),
           role: str | None = None, type: str | None = None):
    e = engine()
    return {"format": format, "minRank": minRank, "topN": topN, "total": len(e.ranked(format)),
            "meta": [brief(e, e.P[b["id"]], format) for b in e.meta(format, topN)],
            "jokers": e.jokers(format, minRank, topN, role or None, type or None)}


@app.post("/api/refresh")
def refresh():
    try:
        return _refresh_data()
    except (OSError, ValueError, KeyError, sqlite3.Error) as error:
        raise HTTPException(502, "원본 배틀 데이터를 갱신하지 못했습니다.") from error


def _refresh_data():
    global _dataset
    with _refresh_lock:
        _sync_state.update(phase="checking", error=False)
        try:
            dataset = collector.collect()
            _refresh_rankers()
            _refresh_tournaments()
            with _engine_lock:
                if _dataset is None or _dataset["dataVersion"] != dataset["dataVersion"]:
                    _apply_rules(dataset)
                    _dataset = dataset
                archive._index.cache_clear()
        except Exception:
            _sync_state.update(phase="idle", error=True)
            raise
        _sync_state.update(phase="idle", checkedAt=datetime.now(timezone.utc).isoformat(), error=False)
        return {"dataVersion": dataset["dataVersion"]}


def _refresh_rankers():
    """시즌 최종 순위 글이 새로 올라왔으면 받아 둔다. 규칙 버전에 랭커 지문이 붙어 있어,
    바뀌면 다음 요청부터 엔진·분석 캐시·앱 화면이 새 랭커 파티로 다시 계산된다."""
    from . import ranker_feed

    try:
        if ranker_feed.refresh():
            print("ranker parties updated", flush=True)
    except Exception as error:  # 랭커 목록은 부가 정보라 실패해도 배틀 데이터 갱신은 계속한다
        print(f"ranker parties refresh failed: {error}", flush=True)


def _refresh_tournaments():
    from . import tournaments

    if tournaments.stale():
        tournaments._safe_refresh()


def _refresh_official_news():
    global _official_data_key
    from . import provisional

    now = datetime.now(timezone.utc)
    official_news.refresh(now)
    # 새로 발표된 포켓몬이 있으면 임시 데이터용 공개 도감을 미리 받아 둔다 (엔진 잠금 밖에서)
    announced = [r["regulation"] for r in official_news.notices()
                 if r["kind"] == "regulation" and r.get("regulation") and r.get("end")
                 and datetime.fromisoformat(r["end"]) > now
                 and (r.get("rules", {}).get("newPokemon") or r.get("rules", {}).get("eligible"))]
    if announced:
        try:
            if provisional.prefetch(announced):
                live_rules._provisional_cache.clear()
        except (OSError, ValueError) as error:
            print(f"pokedex download failed: {error}", flush=True)
    current = official_news.active_regulation(now)
    season = regulation.official_season(now)
    key = (season["id"] if season else None, current["regulation"] if current else None,
           current.get("rules", {}).get("eligible") if current else None)
    if _official_data_key is not None and _official_data_key != key:
        _data_recheck.set()
    _official_data_key = key


def _sync_loop(update, stop, name, interval, wake=None):
    while not stop.is_set():
        try:
            update()
            delay = interval
        except Exception as error:
            print(f"{name} refresh failed: {error}", flush=True)
            delay = min(30 * 60, interval)
        if wake is None:
            stop.wait(delay)
        else:
            wake.wait(delay)
            wake.clear()


@app.on_event("startup")
def start_data_sync():
    global _sync_stop, _data_recheck, _official_data_key
    _sync_stop = threading.Event()
    _data_recheck = threading.Event()
    _official_data_key = None
    for name, update, interval, wake in (("battle data", _refresh_data, 6 * 60 * 60, _data_recheck),
                                         ("official news", _refresh_official_news, 10 * 60, None)):
        threading.Thread(target=_sync_loop, args=(update, _sync_stop, name, interval, wake), daemon=True).start()


@app.on_event("shutdown")
def stop_data_sync():
    _sync_stop.set()
    _data_recheck.set()


@app.get("/api/data/status")
def data_status():
    active = regulation.official_season()
    news_key = hash(json.dumps(official_news.public_notices(), ensure_ascii=False, sort_keys=True))
    upcoming = live_rules.upcoming(official_news.notices(), datetime.now(timezone.utc))
    preview_key = hash(json.dumps([row for _, _, row, _ in upcoming], sort_keys=True)) if upcoming else None
    with _engine_lock:
        e = _apply_rules(_dataset) if _dataset is not None else None
        return {**_sync_state, "dataVersion": e.d["dataVersion"] if e else None,
                "newsVersion": f"{news_key}:{active['id'] if active else ''}",
                "previewVersion": str(preview_key) if upcoming else None,
                "rulesVersion": e.d.get("rulesVersion") if e else None,
                "regulation": e.rules.get("regulation") if e else None,
                # ruleAlerts: 사람이 확인해야 하는 것만 (설정 배지). ruleNotes: 자동으로 반영한 것 (배지 없이 표시)
                "ruleAlerts": _rule_state[3] if e else [],
                "ruleNotes": _rule_state[4] if e else [],
                # 발표된 다음 시즌 변경이 모두 적용되는 시각 (없으면 null) — 앱의 '다음 시즌' 화면·토글
                "nextSeasonAt": next_at.isoformat() if (next_at := preview_at()) else None}


class NextSeasonRequest(BaseModel):
    format: Format = "Doubles"
    team: list[TeamSet] = Field(default_factory=list, max_length=6)


@app.post("/api/next-season")
def next_season(req: NextSeasonRequest):
    """발표된 다음 시즌(레귤레이션·밸런스·새 포켓몬)이 지금 메타와 내 팀에 미칠 영향."""
    from . import season_preview

    now_e = engine()
    nxt = preview_engine()
    now = datetime.now(timezone.utc)
    changes = [{"at": at.isoformat(), "kind": kind, "title": row.get("title"), "url": row["url"],
                "estimated": estimated, "details": row.get("details", []),
                **({"regulation": row["regulation"]} if row.get("regulation") else {}),
                **({"season": row["season"]} if row.get("season") else {})}
               for at, kind, row, estimated in live_rules.upcoming(official_news.notices(), now)]
    if nxt is None:
        return {"available": False, "changes": changes}
    sets = [s.model_dump(exclude_unset=True) for s in req.team]
    return {"available": True, "at": nxt.d["preview"]["at"], "regulation": nxt.rules.get("regulation"),
            **season_preview.report(now_e, nxt, req.format, changes, sets)}


_latest_app: dict = {"checked": 0., "value": None}


@app.get("/api/app/latest")
def app_latest():
    """GitHub 배포 목록의 최신 버전 (6시간 캐시). 앱이 자기 버전과 비교해 새 버전 알림을 띄운다."""
    if time.time() - _latest_app["checked"] > 6 * 3600:
        _latest_app["checked"] = time.time()
        try:
            _latest_app["value"] = updater.latest_release()
        except Exception:  # noqa: BLE001 - 오프라인이면 그냥 알림 없음
            pass
    value = dict(_latest_app["value"] or {})
    if value:
        value["inApp"] = updater.install_root() is not None and "manifest" in value.get("assets", {})
    return value


@app.get("/api/app/update")
def app_update_status():
    """앱 안 업데이트 진행 상황: idle → checking → downloading → verifying → ready (→ applying) / error."""
    return updater.status()


@app.post("/api/app/update/download")
def app_update_download():
    _latest_app["checked"] = 0.
    latest = app_latest()
    if not latest.get("version"):
        raise HTTPException(503, "최신 버전을 확인하지 못했습니다")
    try:
        return updater.start(latest)
    except RuntimeError as e:
        raise HTTPException(409, str(e))


@app.post("/api/app/update/apply")
def app_update_apply(restart: bool = True, launch: bool = False):
    """launch=True: 백엔드가 적용 스크립트를 직접 띄운다 (1.38부터 앱이 이것을 쓴다). False 는 예전 앱용으로 명령만 돌려준다."""
    try:
        if launch:
            return {"command": updater.launch_apply(restart), "launched": True}
        return {"command": updater.apply_command(restart)}
    except RuntimeError as e:
        raise HTTPException(409, str(e))


# ---------- 이미지 프록시 (디스크 캐시) ----------
IMG_DIRS = {"pokemon": "pokemon", "item": "items", "type": "types"}
SAFE_NAME = re.compile(r"^[\w .'’:%\-éÉ]+$")


@app.get("/img/{kind}/{name}")
def image(kind: str, name: str):
    name = name.removesuffix(".png")
    if kind not in IMG_DIRS or not SAFE_NAME.match(name) or ".." in name:
        raise HTTPException(404)
    path = collector.CACHE / "img" / kind / f"{name}.png"
    if not path.exists():
        url = f"{collector.BASE}/pokemon_champions_assets/{IMG_DIRS[kind]}/{urllib.parse.quote(name)}.png"
        if kind == "pokemon" and name.startswith("sd-"):  # 랭킹 원본에 아직 없는 새 포켓몬 (provisional.py)
            url = f"https://play.pokemonshowdown.com/sprites/home-centered/{urllib.parse.quote(name[3:])}.png"
        try:
            collector.fetch(url, path, retries=1)
        except Exception:
            raise HTTPException(404)
    return FileResponse(path, media_type="image/png", headers={"Cache-Control": "public, max-age=604800"})


# ---------- Team Workspace (docs/VEXTRUM_WORKBENCH_ARCHITECTURE.md) ----------
class WorkbenchRequest(BaseModel):
    format: Format = "Doubles"
    team: list[TeamSet] = Field(default_factory=list, max_length=6)
    teamRevision: int = 0


class ReplaceRequest(WorkbenchRequest):
    slot: int
    mode: Literal["best", "weakness", "keep", "pivot", "joker", "owned"] = "best"
    locks: list[dict] = Field(default_factory=list, max_length=6)
    owned: list[str] = Field(default_factory=list, max_length=400)
    targetType: str | None = None
    limit: int = 6


class ValidateRequest(WorkbenchRequest):
    slot: int
    candidates: list[TeamSet] = Field(default_factory=list, max_length=6)
    games: int = 40
    holdout: int = 80
    difficulty: Literal["ultra", "master", "champion"] = "master"


class VsPokemonRequest(WorkbenchRequest):
    foe: str


class VsTeamRequest(WorkbenchRequest):
    enemy: list[str] = Field(default_factory=list, max_length=6)
    picks: list[list[str]] = Field(default_factory=list, max_length=3)
    games: int = 30


class ExperimentRequest(BaseModel):
    format: Format = "Doubles"
    teamRevision: int = 0
    a: list[TeamSet] = Field(max_length=6)
    b: list[TeamSet] = Field(max_length=6)
    leadA: list[str] | None = None
    leadB: list[str] | None = None
    games: int = 60
    difficulty: Literal["poke", "great", "ultra", "master", "champion"] = "master"
    styles: list[str] | None = None
    archetypes: list[str] | None = None


class FeedbackRequest(WorkbenchRequest):
    records: list[dict] = Field(default_factory=list, max_length=500)


def _sets(team):
    return [s.model_dump(exclude_unset=True) for s in team[:6]]


@app.post("/api/workbench/fast")
def workbench_fast(req: WorkbenchRequest):
    """편집 즉시 반영하는 정적 분석 (모의전 없음)."""
    from . import workbench

    return workbench.fast(engine(), req.format, _sets(req.team), req.teamRevision)


@app.post("/api/workbench/replace")
def workbench_replace(req: ReplaceRequest):
    from . import workbench

    try:
        return workbench.replacements(engine(), req.format, _sets(req.team), req.slot, req.mode, req.locks,
                                      req.owned, req.targetType, max(1, min(12, req.limit)), req.teamRevision)
    except ValueError as error:
        raise HTTPException(400, str(error))


def _job(kind, req, scope, fn, *args):
    from . import workbench
    from .research import LAB

    def run(entry, *a):
        LAB.busy += 1  # 실험 중에는 자동 연구가 쉰다
        try:
            return fn(entry, *a)
        finally:
            LAB.busy -= 1

    return {"id": workbench.JOBS.start(kind, req.teamRevision, scope, run, *args), "teamRevision": req.teamRevision}


@app.post("/api/workbench/replace/validate")
def workbench_validate(req: ValidateRequest):
    from . import workbench

    if not req.candidates:
        raise HTTPException(400, "검증할 후보를 골라 주세요")
    return _job("replace", req, f"replace:{req.slot}", workbench.validate_replacements, engine(), req.format,
                _sets(req.team), req.slot, _sets(req.candidates), max(10, min(200, req.games)),
                max(20, min(400, req.holdout)), req.difficulty)


@app.post("/api/workbench/matchup/pokemon")
def workbench_vs_pokemon(req: VsPokemonRequest):
    from . import workbench

    try:
        return workbench.vs_pokemon(engine(), req.format, _sets(req.team), req.foe, req.teamRevision)
    except ValueError as error:
        raise HTTPException(400, str(error))


@app.post("/api/workbench/matchup/team")
def workbench_vs_team(req: VsTeamRequest):
    from . import workbench

    return workbench.vs_team(engine(), req.format, _sets(req.team), req.enemy, req.teamRevision)


@app.post("/api/workbench/matchup/validate")
def workbench_vs_team_validate(req: VsTeamRequest):
    from . import workbench

    if not req.picks:
        raise HTTPException(400, "비교할 선출을 골라 주세요")
    return _job("matchup", req, "matchup", workbench.validate_vs_team, engine(), req.format, _sets(req.team),
                req.enemy, req.picks, max(10, min(120, req.games)))


@app.post("/api/workbench/matchup/prediction")
def workbench_prediction(req: EnemyRequest):
    from . import workbench

    if req.enemyLead:
        raise HTTPException(422, "상대 선봉을 확인하기 전 예측만 저장할 수 있습니다.")
    try:
        return workbench.prediction_snapshot(engine(), req.format, _sets(req.team), req.enemy, include_simulation=True)
    except ValueError as error:
        raise HTTPException(422, str(error)) from error


@app.post("/api/workbench/experiment")
def workbench_experiment(req: ExperimentRequest):
    from . import workbench

    return _job("experiment", req, "experiment", workbench.experiment, engine(), req.format, _sets(req.a),
                _sets(req.b), max(10, min(400, req.games)), req.difficulty, req.styles, req.archetypes,
                req.leadA, req.leadB)


@app.get("/api/workbench/job/{job}")
def workbench_job(job: str):
    from . import workbench

    view = workbench.JOBS.view(job)
    if view is None:
        raise HTTPException(404, "작업을 찾을 수 없습니다")
    return view


@app.post("/api/workbench/job/{job}/cancel")
def workbench_cancel(job: str):
    from . import workbench

    return {"cancelled": workbench.JOBS.cancel(job)}


@app.post("/api/workbench/feedback")
def workbench_feedback(req: FeedbackRequest):
    from . import workbench

    return workbench.feedback(engine(), req.format, req.records, _sets(req.team) or None)


# ---------- Flutter 웹 빌드가 있으면 같은 서버에서 서빙 ----------
WEB_DIR = collector.DATA_DIR.parent.parent / "app" / "build" / "web"
if WEB_DIR.exists():
    from fastapi.staticfiles import StaticFiles

    app.mount("/", StaticFiles(directory=WEB_DIR, html=True), name="web")
