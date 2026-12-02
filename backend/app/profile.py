"""포켓몬 한 마리의 '형' (물리 어태커·특수 어태커·서포터 등)과 능력치 성향을 짧게 요약한다.

채용 기록이 있으면 실제로 쓰는 기술의 채용률로, 없으면(새로 참가한 포켓몬) 능력치로 판단한다.
능력치는 데이터셋 값(Lv.50, 포인트 0)에서 종족값으로 되돌려 기준을 잡는다 (HP +75, 나머지 +20).
"""

STYLE_NOTES = {
    "물리 어태커": "공격 위주로 물리 기술을 씁니다",
    "특수 어태커": "특공 위주로 특수 기술을 씁니다",
    "양면 어태커": "물리·특수 기술을 섞어 씁니다",
    "서포터": "변화기 비중이 높아 아군을 돕는 역할입니다",
    "탱커": "단단한 내구로 버티며 싸웁니다",
}


# 누구나 넣는 방어기는 '형'을 가리지 않는다. 공격기라도 아군을 돕는 기술은 보조로 센다.
NEUTRAL = {"Protect", "Detect", "Spiky Shield", "King's Shield", "Baneful Bunker", "Silk Trap", "Burning Bulwark"}
SUPPORT_ATTACKS = {"Fake Out", "Icy Wind", "Electroweb", "Snarl", "Struggle Bug", "Mystical Fire", "Breaking Swipe",
                   "Lunge", "Bulldoze", "Rock Tomb", "Nuzzle", "Pounce", "Spirit Break", "Trop Kick"}


def _base(stats: dict) -> dict:
    return {k: v - (75 if k == "hp" else 20) for k, v in stats.items()}


def playstyle(p: dict, moves: dict, usage: dict | None) -> dict:
    base = _base(p["stats"])
    bulk = base["hp"] + base["def"] + base["spd"]
    offense = max(base["atk"], base["spa"])
    share = {"Physical": 0.0, "Special": 0.0, "Status": 0.0}
    for row in (usage or {}).get("moves", []):
        if row["name"] in NEUTRAL:
            continue
        category = "Status" if row["name"] in SUPPORT_ATTACKS else (moves.get(row["name"]) or {}).get("category")
        if category in share:
            share[category] += row.get("pct") or 0
    total = sum(share.values())
    if total:
        basis = "채용 기술 기준"
        phys, spec, status = (share[k] / total for k in ("Physical", "Special", "Status"))
    else:
        basis = "능력치 기준 (채용 기록 없음)"
        hi = max(base["atk"], base["spa"]) or 1
        phys, spec = base["atk"] / hi, base["spa"] / hi
        phys, spec = (1.0, 0.0) if phys >= 1 and spec < .87 else (0.0, 1.0) if spec >= 1 and phys < .87 else (.5, .5)
        status = 0.0
    if status >= .4:
        style = "서포터"
    elif total == 0 and bulk >= 300 and offense <= 90:
        style = "탱커"
    elif phys >= 2 * spec:
        style = "물리 어태커"
    elif spec >= 2 * phys:
        style = "특수 어태커"
    else:
        style = "양면 어태커"
    tags = []
    if base["spe"] >= 100:
        tags.append("빠른 편")
    elif base["spe"] <= 50:
        tags.append("느림 · 트릭룸 후보")
    else:
        tags.append("보통 속도")
    if bulk >= 290:
        tags.append("단단한 편")
    elif bulk <= 210:
        tags.append("내구 얇음")
    if offense >= 120:
        tags.append("화력 높음")
    if style != "서포터" and status >= .25:
        tags.append("보조기도 씀")
    return {"style": style, "note": STYLE_NOTES[style], "tags": tags, "basis": basis,
            "base": base, "baseTotal": sum(base.values()),
            "split": {"physical": round(phys * 100), "special": round(spec * 100), "status": round(status * 100)}}
