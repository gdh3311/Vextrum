"""이번 레귤레이션에서 새로 나온 포켓몬·메가진화·도구와, 각각을 어떻게 쓸지에 대한 예상.

채용 기록(랭킹 원본)이 있으면 실제 채용을 쓰고, 없으면 앱이 능력치·기술표로 만든 예상 세트를 쓴다.
도구는 이미 쓰는 포켓몬(채용률)을 먼저, 없으면 효과에 맞는 상위 포켓몬을 '어울리는 포켓몬'으로 고른다.
"""
from datetime import datetime, timezone

from . import official_news, profile
from .collector import tid
from .engine import RESIST_BERRIES, TYPE_ITEMS
from .explain import TYPE_KO
from .simulation import STATUS_BERRIES, UNIMPLEMENTED_ITEMS
from .typechart import type_multiplier

ITEM_USE = {  # 효과가 아닌 '어떻게 쓰나'를 한 줄로
    "type": "{type} 기술 위력 1.2배 — 구애·생명의구슬 대신 반동 없이 한 가지 타입을 밀 때",
    "resist": "{type} 약점 공격을 한 번 반감 — 그 타입에 약한 에이스가 한 번 더 버티게",
    "Cheri Berry": "마비를 한 번 회복 — 스피드가 중요한 포켓몬이 전기자석파를 견제",
    "Pecha Berry": "독·맹독을 한 번 회복 — 오래 버텨야 하는 내구형",
    "Rawst Berry": "화상을 한 번 회복 — 도깨비불에 약한 물리 어태커",
    "Aspear Berry": "얼음 상태를 한 번 회복",
    "Persim Berry": "혼란을 한 번 회복",
    "Leppa Berry": "PP가 다 떨어진 기술의 PP를 회복",
    "Icy Rock": "설경을 8턴으로 — 눈퍼뜨리기 특성 팀",
    "Misty Seed": "미스트필드에서 특방 +1 — 미스트메이커와 같이",
    "Shell Bell": "준 데미지의 1/8 만큼 회복",
    "Metronome": "같은 기술을 연속으로 쓰면 위력이 오른다",
    "Shed Shell": "가두는 특성·기술에 걸려도 교체할 수 있다",
    "Big Root": "흡수 기술의 회복량 1.3배",
    "stone": "{mega}(으)로 메가진화",
}


def _named(e, kind, name):
    table = e.d["items"] if kind == "item" else e.d["abilities"] if kind == "ability" else e.d["moves"]
    return (table.get(name) or {}).get("ko") or name


def _set_view(e, pid, fmt):
    p = e.P[pid]
    s = e.default_set(pid, fmt)
    used = bool(p["usage"].get(fmt))
    return {
        "basis": "랭킹 초반 채용" if used else "예상 (능력치·기술표 기준)",
        "moves": [{"name": m, "ko": _named(e, "move", m), "type": (e.M.get(m) or {}).get("type")} for m in s["moves"]],
        "item": s["item"] and {"name": s["item"], "ko": _named(e, "item", s["item"])},
        "ability": s["ability"] and {"name": s["ability"], "ko": _named(e, "ability", s["ability"])},
        "nature": s["nature"], "nature_ko": (e.d.get("natures") or {}).get(s["nature"]),
    }


def _mon_view(e, p, fmt):
    pf = profile.playstyle(p, e.d["moves"], p["usage"].get(fmt))
    return {"id": p["id"], "name": p["name"], "ko": p["ko"], "sprite": p["sprite"], "types": p["types"],
            "rank": e.rank(p["id"], fmt), "provisional": bool(p.get("provisional")),
            "style": pf["style"], "tags": pf["tags"], "baseTotal": pf["baseTotal"], "set": _set_view(e, p["id"], fmt)}


def _item_users(e, name, fmt, limit=4):
    rows, seen = [], set()
    for p in e.ranked(fmt):
        if p["ko"] in seen:  # 싸리용처럼 모습만 다른 포켓몬은 한 번만
            continue
        for r in (p["usage"].get(fmt) or {}).get("items", []):
            if r["name"] == name and r.get("pct", 0) >= 3:
                rows.append((p, r["pct"]))
                seen.add(p["ko"])
    rows.sort(key=lambda row: -row[1])
    return [{"id": p["id"], "ko": p["ko"], "name": p["name"], "sprite": p["sprite"], "pct": pct} for p, pct in rows[:limit]]


def _item_fits(e, name, fmt, limit=4):
    """아직 아무도 안 쓰는 도구: 효과에 맞는 상위 포켓몬."""
    top = [p for p in e.ranked(fmt)[:60] if e.eligible(p["id"])]
    styles = {p["id"]: profile.playstyle(p, e.d["moves"], p["usage"].get(fmt)) for p in top}

    def fits(p):
        st = styles[p["id"]]
        if name in TYPE_ITEMS:
            return TYPE_ITEMS[name] in p["types"] and "어태커" in st["style"]
        if name in RESIST_BERRIES:
            return type_multiplier(RESIST_BERRIES[name], p["types"]) >= 2 and "어태커" in st["style"]
        if name == "Cheri Berry":
            return st["base"]["spe"] >= 100 and "어태커" in st["style"]
        if name == "Rawst Berry":
            return st["style"] == "물리 어태커"
        if name == "Pecha Berry":
            return "단단한 편" in st["tags"]
        if name == "Icy Rock":
            return "Snow Warning" in p["abilities"]
        if name == "Misty Seed":
            return "Misty Surge" in p["abilities"]
        return False

    return [{"id": p["id"], "ko": p["ko"], "name": p["name"], "sprite": p["sprite"], "pct": None}
            for p in top if fits(p)][:limit]


def report(e, fmt, now=None):
    now = now or datetime.now(timezone.utc)
    reg = official_news.active_regulation(now)
    if not reg:
        return None
    rules = reg.get("rules", {})
    regs = sorted((r for r in official_news.notices() if r["kind"] == "regulation" and r.get("start")),
                  key=lambda r: r["start"])
    previous = next((r for r in reversed(regs) if r["start"] < reg["start"] and r.get("rules", {}).get("eligible")), None)
    # 새로 참가한 포켓몬 = 이번 참가 목록 - 직전 레귤레이션 참가 목록 (없으면 공지의 새 포켓몬 목록)
    from .live_rules import _ROSTER_ALIASES, _mon_id

    def ids(names):
        return [pid for n in names if not n.startswith("Mega ") for pid in _ROSTER_ALIASES.get(n, (_mon_id(n),))]

    if previous and rules.get("eligible"):
        before = set(ids(previous["rules"]["eligible"]))
        fresh = [pid for pid in ids(rules["eligible"]) if pid not in before]
    else:
        fresh = ids(rules.get("newPokemon", []))
    pokemon = [_mon_view(e, e.P[pid], fmt) for pid in dict.fromkeys(fresh) if pid in e.P]
    pokemon.sort(key=lambda m: (m["rank"] is None, m["rank"] or 0, -m["baseTotal"]))

    megas = []
    additions = e.rules.get("newPokemon") if e.rules.get("regulation") == reg["regulation"] else None
    for name in additions or rules.get("newPokemon", []):
        if not name.startswith("Mega "):
            continue
        base = name.removeprefix("Mega ").rsplit(" ", 1)
        pid = tid(base[0] if len(base) == 2 and base[1] in "XYZ" else name.removeprefix("Mega "))
        p = e.P.get(pid)
        form = p and e.find_mega(p, name=name)
        if not form:
            continue
        pf = profile.playstyle({"stats": form["stats"]}, e.d["moves"], None)
        stone_pct = next((r["pct"] for r in (p["usage"].get(fmt) or {}).get("items", []) if r["name"] == form["stone"]), None)
        megas.append({"id": pid, "name": form["name"], "ko": form.get("ko"), "sprite": form["sprite"], "types": form["types"],
                      "base": {"name": p["name"], "ko": p["ko"], "types": p["types"]},
                      "ability": {"name": form["abilities"][0], "ko": _named(e, "ability", form["abilities"][0])},
                      "style": pf["style"], "tags": pf["tags"], "baseTotal": pf["baseTotal"],
                      "stone": {"name": form["stone"], "ko": _named(e, "item", form["stone"]), "pct": stone_pct},
                      "rank": e.rank(pid, fmt)})

    items = []
    stones = {m["stone"]["name"]: m for m in megas}
    for name in e.rules.get("newItems", []):
        if name in stones:
            use = ITEM_USE["stone"].format(mega=stones[name]["ko"] or stones[name]["name"])
        elif name in TYPE_ITEMS:
            use = ITEM_USE["type"].format(type=TYPE_KO[TYPE_ITEMS[name]])
        elif name in RESIST_BERRIES:
            use = ITEM_USE["resist"].format(type=TYPE_KO[RESIST_BERRIES[name]])
        else:
            use = ITEM_USE.get(name, "")
        users = _item_users(e, name, fmt)
        items.append({"name": name, "ko": _named(e, "item", name), "use": use,
                      "type": TYPE_ITEMS.get(name) or RESIST_BERRIES.get(name),
                      "simulated": name not in UNIMPLEMENTED_ITEMS,
                      "users": users, "fits": [] if users else _item_fits(e, name, fmt),
                      "kind": "stone" if name in stones else "berry" if name.endswith("Berry") else "item"})
    items.sort(key=lambda i: (i["kind"] != "stone", not i["users"], not i["fits"]))
    return {"regulation": reg.get("regulation"), "url": reg["url"], "format": fmt,
            "pokemon": pokemon, "megas": megas, "items": items}
