"""대응 수단 점검: 메타에서 자주 나오는 전략(트릭룸·순풍·랭크업·유도·속이다·날씨·위협)마다
내 팀에 맞설 수단이 있는지, 누가 어떤 방법으로 맞서는지 보여 준다.

수단이 2마리 이상이면 covered, 1마리면 thin, 없으면 none. 메타 상위 30마리 중 그 전략을 쓰는 포켓몬 수를 함께 보여
어느 빈칸이 실제로 위험한지 판단하게 한다.
"""
from .engine import NO_INTIMIDATE, SPREAD_TARGETS

SETUP_MOVES = {"Swords Dance", "Dragon Dance", "Nasty Plot", "Calm Mind", "Quiver Dance", "Belly Drum", "Shell Smash",
               "Bulk Up", "Coil", "Iron Defense", "Shift Gear", "Victory Dance", "Tidy Up", "Agility", "Growth",
               "Cosmic Power", "Work Up", "Howl", "Geomancy", "Tail Glow", "Clangorous Soul", "No Retreat"}
WEATHER_ABILITIES = {"Drought", "Drizzle", "Sand Stream", "Snow Warning", "Orichalcum Pulse", "Desolate Land",
                     "Primordial Sea"}
WEATHER_MOVES = {"Sunny Day", "Rain Dance", "Sandstorm", "Snowscape", "Hail"}
WEAK = {"속이다로 시전 방해"}

# (key, 이름, 형식, 메타에서 찾을 기술·특성, 설명)
THREATS = [
    ("trickroom", "트릭룸", "Doubles", {"moves": {"Trick Room"}}, "느린 포켓몬이 먼저 움직이는 5턴"),
    ("tailwind", "순풍·스피드 우위", "Doubles", {"moves": {"Tailwind"}}, "상대가 4턴 동안 두 배로 빨라짐"),
    ("setup", "랭크업", None, {"moves": SETUP_MOVES}, "용의춤·칼춤·나쁜음모 등으로 한 마리가 쓸어 감"),
    ("redirect", "유도", "Doubles", {"moves": {"Follow Me", "Rage Powder", "Spotlight"}}, "주목·분노가루로 공격을 끌어감"),
    ("fakeout", "속이다", "Doubles", {"moves": {"Fake Out"}}, "첫 턴 풀죽음으로 행동을 막음"),
    ("weather", "날씨", None, {"abilities": WEATHER_ABILITIES}, "쾌청·비·모래·눈 팀"),
    ("intimidate", "위협", "Doubles", {"abilities": {"Intimidate"}}, "나오자마자 공격 -1"),
]


def _answers(e, key, r, fmt):
    """포켓몬 한 마리가 그 전략에 맞서는 방법들 (한국어 짧은 설명)."""
    moves, ability, item = set(r["moves"]), r["ability"], r.get("item")
    ko = lambda m: e.M.get(m, {}).get("ko") or m  # noqa: E731
    how = []

    def has(*names, label=None):
        for n in names:
            if n in moves:
                how.append(label or ko(n))

    if key == "trickroom":
        has("Taunt", "Imprison")
        has("Trick Room", label="역트릭룸")
        has("Fake Out", label="속이다로 시전 방해")
        if r["speed"] <= 70 and any(e.M[m]["power"] for m in moves if m in e.M):
            how.append("느린 어태커")
    elif key == "tailwind":
        has("Tailwind", "Trick Room", "Icy Wind", "Electroweb", "Thunder Wave", "Scary Face")
        if any(e.M.get(m, {}).get("priority", 0) > 0 and e.M[m]["power"] and m != "Fake Out" for m in moves):
            how.append("선공기")
        if item == "Choice Scarf":
            how.append("구애스카프")
    elif key == "setup":
        has("Haze", "Clear Smog", "Roar", "Whirlwind", "Dragon Tail", "Circle Throw", "Encore", "Taunt",
            "Perish Song", "Spectral Thief", "Yawn")
        if ability == "Unaware":
            how.append("천진")
    elif key == "redirect":
        if ability in {"Stalwart", "Propeller Tail"}:
            how.append(e.d["abilities"].get(ability, {}).get("ko") or ability)
        has("Snipe Shot")
        spread = [m for m in moves if e.M.get(m, {}).get("target") in SPREAD_TARGETS and e.M[m]["power"]]
        if spread:
            how.append(f"광역기({ko(spread[0])})")
    elif key == "fakeout":
        if ability in {"Inner Focus", "Psychic Surge", "Armor Tail", "Queenly Majesty", "Dazzling"}:
            how.append(e.d["abilities"].get(ability, {}).get("ko") or ability)
        if item == "Covert Cloak":
            how.append("비밀망토")
        if "Ghost" in r["types"]:
            how.append("고스트 타입")
    elif key == "weather":
        if ability in WEATHER_ABILITIES | {"Cloud Nine", "Air Lock"}:
            how.append(e.d["abilities"].get(ability, {}).get("ko") or ability)
        has(*sorted(WEATHER_MOVES))
    elif key == "intimidate":
        if ability in NO_INTIMIDATE:
            how.append(e.d["abilities"].get(ability, {}).get("ko") or ability)
        if item in {"Clear Amulet", "White Herb"}:
            how.append(e.d["items"].get(item, {}).get("ko") or item)
        if sum(1 for m in moves if e.M.get(m, {}).get("category") == "Special" and e.M[m]["power"]) >= 2:
            how.append("특수 공격")
    return how


def _meta_users(e, fmt, need, top=30):
    out = []
    for p in e.ranked(fmt)[:top]:
        u = p["usage"].get(fmt) or {}
        if "moves" in need and any(r["name"] in need["moves"] and r["pct"] >= 20 for r in u.get("moves", [])):
            out.append(p)
        elif "abilities" in need and any(r["name"] in need["abilities"] and r["pct"] >= 20 for r in u.get("abilities", [])):
            out.append(p)
    return out


def check(e, team, members, fmt):
    if len(team) < 2:
        return []
    rows = []
    for key, label, only, need, about in THREATS:
        if only and only != fmt:
            continue
        users = _meta_users(e, fmt, need)
        answers = [{"who": members[i]["ko"] or members[i]["name"], "how": how}
                   for i, r in enumerate(team) if (how := _answers(e, key, r, fmt))]
        # 한 턴 늦출 뿐인 수단(속이다로 트릭룸 방해)은 반 마리로 센다
        n = sum(.5 if set(a["how"]) <= WEAK else 1 for a in answers)
        status = "covered" if n >= 2 else "thin" if n > 0 else "none"
        if status == "none" and not users:
            status = "quiet"  # 수단은 없지만 지금 메타에 거의 없다
        rows.append({"key": key, "label": label, "about": about, "status": status, "answers": answers,
                     "meta": len(users), "metaWho": [p["ko"] or p["name"] for p in users[:4]]})
    order = {"none": 0, "thin": 1, "quiet": 2, "covered": 3}
    rows.sort(key=lambda row: (order[row["status"]], -row["meta"]))
    return rows
