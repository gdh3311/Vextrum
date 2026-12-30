"""Compile supported changes from dated, official Champions notices."""
from datetime import datetime, timedelta, timezone
import hashlib
import json
import re

from functools import lru_cache

from . import collector, official_news, provisional, ranker_feed
from .collector import tid
from .regulation import BALANCE_BASELINE, RULES_VERSION
from .simulation import move_data_supported

_KST = timezone(timedelta(hours=9))
_BASE_TIMERS = {"total": 1200, "player": 420, "turn": 45, "preview": 90}
_provisional_cache: dict = {}
_BASELINE = "item-baseline.json"


@lru_cache(maxsize=1)
def _item_ko() -> dict:
    try:
        return collector.ko_maps()["item_names"]
    except Exception:  # noqa: BLE001 - 이름은 없어도 된다
        return {}


def _item_baseline(regulation: str, dataset: dict) -> set:
    """레귤레이션을 처음 본 때의 랭킹 데이터 도구 목록. 이후 새 도구가 채용돼도 '이번에 새로 나온 도구'가 그대로 남는다."""
    path = collector.CACHE / _BASELINE
    try:
        saved = collector.load_json(path)
    except (OSError, ValueError):
        saved = {}
    if regulation not in saved:
        saved[regulation] = sorted(dataset.get("items", {}))
        try:
            collector.write_json(path, saved)
        except OSError:
            pass
    return set(saved[regulation])


def _provisional(dataset, notices, now):
    """지금 또는 앞으로 적용될 레귤레이션에서 새로 발표된 포켓몬 중 데이터에 없는 것의 임시 항목 (같은 입력이면 캐시)."""
    live = [r.get("rules", {}) for r in notices if r["kind"] == "regulation" and r.get("end")
            and datetime.fromisoformat(r["end"]) > now]
    # 새 메가의 기본 포켓몬이 먼저 만들어지도록, 참가 목록에만 있는 포켓몬(id)을 앞에 둔다.
    listed = [pid for rules in live for n in rules.get("eligible", []) if not n.startswith("Mega ")
              for pid in _ROSTER_ALIASES.get(n, (_mon_id(n),))]
    known_megas = {tid(m["name"]) for p in dataset["pokemon"].values() for m in p.get("megas", [])}
    names = list(dict.fromkeys([*(pid for pid in listed if pid not in dataset["pokemon"]),
                                *(n for rules in live for n in rules.get("eligible", [])
                                  if n.startswith("Mega ") and tid(n) not in known_megas),
                                *(n for rules in live for n in rules.get("newPokemon", []))]))
    missing = [n for n in names if n.startswith("Mega ") or tid(n) not in dataset["pokemon"]]
    if missing and not provisional.ready():
        return {}, {}, None  # 공개 도감을 아직 받는 중 (백그라운드) — 알림 대신 '준비 중'
    key = (dataset.get("dataVersion"), tuple(names))
    if key not in _provisional_cache:
        _provisional_cache.clear()
        _provisional_cache[key] = provisional.build(dataset, names) if names else ({}, {}, [])
    return _provisional_cache[key]


_FORM_SUFFIXES = {
    "alolan form": "alola", "galarian form": "galar", "hisuian form": "hisui",
    "male": "", "female": "f", "rotom": "", "medium variety": "", "small variety": "small",
    "large variety": "large", "jumbo variety": "super", "midday form": "",
    "midnight form": "midnight", "dusk form": "dusk", "amped form": "", "low key form": "lowkey",
    "paldean form (combat breed)": "paldeacombat", "paldean form (blaze breed)": "paldeablaze",
    "paldean form (aqua breed)": "paldeaaqua", "curly form": "", "droopy form": "droopy",
    "stretchy form": "stretchy", "battle bond": "bond",
}
_ROSTER_ALIASES = {"Floette": ("floetteeternal",), "Vivillon": ("vivillonfancy",),
                   "Maushold": ("maushold", "mausholdfour"),
                   "Squawkabilly": ("squawkabilly", "squawkabillyyellow")}


def _mon_id(name):
    parts = re.fullmatch(r"(.+?) \((.+)\)", name)
    if parts:
        suffix = parts[2].lower()
        if suffix.endswith(" rotom"):
            return tid(parts[1]) + tid(suffix.removesuffix(" rotom"))
        if suffix in _FORM_SUFFIXES:
            return tid(parts[1]) + _FORM_SUFFIXES[suffix]
    return tid(name)


def _effective(row, maintenance, starts):
    """(적용 시각, 추정 여부). 공지에 시각이 있으면 그대로, 점검 공지가 있으면 점검 종료(실제 > 예정) 시각.
    점검 공지가 아직 없으면 같은 날(한국 시간) 시작하는 공식 시즌·레귤레이션 시각으로 추정한다
    (지금까지 업데이트 점검은 새 시즌 시작 시각에 열렸다: 11월 4일 02:00~04:00 UTC).
    그것도 없으면 그날이 끝날 때(한국 시간 자정)를 늦은 쪽 기준으로 쓴다."""
    if row.get("start"):
        return datetime.fromisoformat(row["start"]), False
    day = row.get("effectiveDate")
    if end := maintenance.get(day):
        return datetime.fromisoformat(end), False
    if not day and not row.get("requiresMaintenance"):
        return datetime.fromisoformat(row["publishedAt"]), False
    if day:
        if same_day := sorted(at for at in starts if at.astimezone(_KST).date().isoformat() == day):
            return same_day[0], True
        return datetime.fromisoformat(day).replace(tzinfo=_KST) + timedelta(days=1), True
    return None, False


def balance_schedule(notices):
    """[(밸런스 공지, 적용 시각, 추정 여부)] — 시각을 정할 수 없는 공지는 빠진다."""
    maintenance = {}
    for row in notices:
        if row["kind"] == "maintenance" and row.get("scheduledEnd"):
            maintenance.setdefault(row["maintenanceDate"], row["scheduledEnd"])
    for row in reversed(notices):
        if row["kind"] == "maintenance" and row.get("completedAt"):
            maintenance[row["maintenanceDate"]] = row["completedAt"]
    starts = [datetime.fromisoformat(r["start"]) for r in notices
              if r["kind"] in {"season", "regulation"} and r.get("start")]
    out = []
    for row in notices:
        if row["kind"] != "balance" or row["publishedAt"] < BALANCE_BASELINE.isoformat():
            continue
        at, estimated = _effective(row, maintenance, starts)
        if at is not None:
            out.append((row, at, estimated))
    return out


def upcoming(notices, now, horizon_days=45):
    """앞으로 적용될 공식 변경 [(시각, 종류, 공지, 추정 여부)] — 이미 발표됐고 horizon 안에 시작하는 것만."""
    out = []
    for row in notices:
        if row["kind"] in {"season", "regulation"} and row.get("start"):
            at = datetime.fromisoformat(row["start"])
            if now < at <= now + timedelta(days=horizon_days):
                out.append((at, row["kind"], row, False))
    for row, at, estimated in balance_schedule(notices):
        if now < at <= now + timedelta(days=horizon_days):
            out.append((at, "balance", row, estimated))
    return sorted(out, key=lambda item: item[0])


def compile_rules(dataset, notices, now=None):
    now = now or datetime.now(timezone.utc)
    profile = {"megaPerBattle": 1, "moveChanges": {}, "learnChanges": {}, "flags": {},
               "allowed": None, "allowedMegas": None}
    new_mons, new_megas, unknown = _provisional(dataset, notices, now)
    profile["provisional"], profile["provisionalMegas"] = new_mons, new_megas
    alerts, notes = [], []  # alerts: 사람이 확인해야 하는 것 (설정 배지) / notes: 자동으로 처리한 것
    current = official_news.active_regulation(now, notices)
    season = official_news.active_season(now, notices)
    if season:
        profile["season"] = season["id"]
        profile["seasonInferred"] = bool(season.get("inferred"))
    # 앞으로 시작할 레귤레이션에서 처음 발표된 포켓몬·메가는 그 레귤레이션이 시작되기 전까지 쓸 수 없다
    # (지금 규정의 참가 목록을 모를 때도 미리 참가 가능으로 보이지 않게).
    current_new = {n for n in (current or {}).get("rules", {}).get("newPokemon", [])}
    future_new = {n for r in notices if r["kind"] == "regulation" and r.get("start")
                  and datetime.fromisoformat(r["start"]) > now for n in r.get("rules", {}).get("newPokemon", [])}
    current_new.update((current or {}).get("rules", {}).get("eligible", []))
    blocked = future_new - current_new
    profile["blocked"] = sorted({pid for n in blocked if not n.startswith("Mega ")
                                 for pid in _ROSTER_ALIASES.get(n, (_mon_id(n),))})
    profile["blockedMegas"] = sorted({tid(n) for n in blocked if n.startswith("Mega ")})
    roster = {**dataset["pokemon"], **new_mons}
    forms = {tid(m["name"]): m["name"] for p in roster.values() for m in p.get("megas", [])}
    forms |= {tid(m["name"]): m["name"] for ms in new_megas.values() for m in ms}

    def alert(row, title, text):
        alerts.append({"title": title, "text": text, "url": row["url"]})

    def note(row, title, text):
        notes.append({"title": title, "text": text, "url": row["url"]})

    if not current:
        ended = [r for r in notices if r["kind"] == "regulation" and r.get("end") and r.get("url")
                 and datetime.fromisoformat(r["end"]) <= now]
        if ended:
            alert(max(ended, key=lambda row: row["end"]), "새 레귤레이션 공지 대기 중",
                  "직전 규정이 종료됐습니다. 공식 공지를 다시 확인할 때까지 참가 자격과 도구 제한을 확정할 수 없습니다.")

    if current:
        source = current.get("rules", {})
        profile["regulation"] = current.get("regulation")
        profile["megaPerBattle"] = source.get("megaPerBattle", 1)
        profile["itemClause"] = source.get("itemClause", True)
        names = source.get("eligible")
        earlier = [r for r in notices if r["kind"] == "regulation" and r.get("end")
                   and datetime.fromisoformat(r["end"]) <= now and r.get("rules", {}).get("eligible")]
        previous = max(earlier, key=lambda r: r["end"])["rules"]["eligible"] if earlier else []
        additions = list(dict.fromkeys([*source.get("newPokemon", []),
                                        *(n for n in names or [] if previous and n not in previous)]))
        profile["newPokemon"] = additions
        profile["newIds"] = sorted({pid for n in additions if not n.startswith("Mega ")
                                    for pid in _ROSTER_ALIASES.get(n, (_mon_id(n),)) if pid in roster})
        if not names and source.get("preview") and previous:
            names = [*previous, *additions]
            note(current, "새 규정의 참가 목록 대기 중", "직전 참가 목록과 새로 발표된 포켓몬으로 임시 적용합니다.")
        if names:
            base_names = [n for n in names if not n.startswith("Mega ")]
            mega_names = [n for n in names if n.startswith("Mega ")]
            wanted = {pid for n in base_names for pid in _ROSTER_ALIASES.get(n, (_mon_id(n),))}
            allowed = sorted(wanted & roster.keys())
            if allowed and len(wanted) - len(allowed) <= max(5, len(wanted) // 5):
                profile["allowed"] = allowed
                if mega_names:
                    profile["allowedMegas"] = sorted(set(map(tid, mega_names)) & forms.keys())
            else:
                alert(current, "참가 목록 연결 확인 필요", "공식 참가 목록을 현재 도감과 대조하지 못했습니다.")
        elif not source.get("preview"):
            alert(current, "참가 목록 연결 확인 필요", "공식 참가 목록을 읽을 수 없습니다. 목록을 다시 확인할 때까지 참가 가능 여부를 확정할 수 없습니다.")
        else:
            note(current, "새 규정의 참가 목록 대기 중",
                 "공식 세부 규정이 아직 공개되지 않았습니다. 그동안은 이전 규정의 포켓몬과 새로 발표된 포켓몬을 모두 쓸 수 있게 두고, "
                 "목록이 공개되면 자동으로 반영합니다.")
        if held := source.get("items"):
            # 공식 '지닐 수 있는 도구' 목록: 랭킹 데이터에 없는 도구도 고를 수 있게, 이번에 처음 나온 도구는 따로 표시
            known = dataset.get("items", {})
            profile["items"] = held
            profile["itemKo"] = {n: _item_ko().get(tid(n)) for n in held if n not in known}
            fresh_stones = {m["stone"] for ms in new_megas.values() for m in ms if m.get("stone")}
            fresh_stones |= {m["stone"] for p in roster.values() for m in p.get("megas", [])
                             if m.get("stone") and m["name"] in source.get("newPokemon", [])}
            known_stones = {m["stone"] for p in dataset["pokemon"].values() for m in p.get("megas", []) if m.get("stone")}
            baseline = (_item_baseline(current.get("regulation") or "", dataset) | known_stones) - fresh_stones
            profile["newItems"] = [n for n in held if n not in baseline]
        names_to_check = dict.fromkeys([*source.get("newPokemon", []), *source.get("eligible", [])])
        missing = [n for n in names_to_check
                   if (tid(n) not in forms if n.startswith("Mega ") else
                       not any(p in roster for p in _ROSTER_ALIASES.get(n, (_mon_id(n),))))]
        provisional = [roster[pid]["name"] for pid in roster if roster[pid].get("provisional")]
        if provisional:
            note(current, "새 포켓몬은 임시 데이터로 사용 중",
                 f"{', '.join(provisional)}: 랭킹 원본에 아직 없어 공개 도감(Showdown)의 능력치·특성·기술로 넣었습니다. "
                 "채용률·랭킹은 원본에 등록되면 자동으로 바뀝니다.")
        if missing and unknown is None:
            note(current, "새 포켓몬 데이터 준비 중",
                 f"{', '.join(missing[:8])}: 공개 도감을 받는 중입니다. 받으면 임시 데이터로 바로 쓸 수 있습니다.")
        elif missing:
            preview = ", ".join(missing[:8])
            suffix = f" 외 {len(missing) - 8}종" if len(missing) > 8 else ""
            alert(current, "새 포켓몬 데이터 없음", f"{preview}{suffix}: 랭킹 원본과 공개 도감 어디에서도 정보를 찾지 못했습니다. "
                  "앱 업데이트가 필요할 수 있습니다.")
        unread_clauses = source and not source.get("preview") and (
            source.get("megaPerBattle") is None or source.get("itemClause") is None)
        changed_timers = any(_BASE_TIMERS[k] != v for k, v in source.get("timers", {}).items())
        if unread_clauses or changed_timers or source.get("review"):
            detail = " · ".join(source.get("review", [])[:3])
            alert(current, "새 배틀 규칙 검토 필요",
                  "도구, 시간 제한 또는 세부 배틀 규칙에 앱에서 자동으로 처리할 수 없는 변경이 있습니다."
                  + (f" {detail}" if detail else ""))

    effective = []
    profile["balance"] = []
    for row, at, estimated in balance_schedule(notices):
        local = at.astimezone(_KST).strftime("%m월 %d일 %H:%M")
        if at <= now:
            effective.append((at, row))
            profile["balance"].append({"url": row["url"], "at": at.isoformat(), "estimated": estimated})
            note(row, "밸런스 조정 적용됨",
                 f"{row.get('title', '밸런스 조정')} · {local} (한국 시간){' 기준 (점검 공지가 없어 시즌 시작 시각으로 추정)' if estimated else ''}")
        else:
            note(row, "밸런스 조정 적용 예정",
                 f"{row.get('title', '밸런스 조정')} · {local} (한국 시간){' 예상 · 점검 공지가 나오면 그 시각으로 바꿉니다' if estimated else ''}")
    for _, row in sorted(effective, key=lambda entry: (entry[0], entry[1]["publishedAt"])):
        changes = row.get("changes", {})
        move_changes = profile["moveChanges"]
        learn_changes = profile["learnChanges"]
        missing = set()
        gap = set()
        for name, fields in changes.get("moves", {}).items():
            if name in dataset["moves"]:
                move_changes.setdefault(name, {}).update(fields)
            else:
                missing.add(name)
        for name, mons in changes.get("learn", {}).items():
            if name not in dataset["moves"]:
                missing.add(name)
                continue
            for mon in mons:
                if (pid := _mon_id(mon)) in roster:
                    learn_changes.setdefault(pid, [])
                    if name not in learn_changes[pid]:
                        learn_changes[pid].append(name)
                    if not move_data_supported(name, {**dataset["moves"][name], **move_changes.get(name, {})}):
                        gap.add(name)
                else:
                    missing.add(mon)
        profile["flags"].update(changes.get("flags", {}))
        if missing:
            alert(row, "밸런스 변경 데이터 확인 필요", "현재 데이터에서 찾을 수 없는 변경 항목 · " + ", ".join(sorted(missing)))
        if gap:
            alert(row, "가상 배틀 동작 검토 필요",
                  "습득 목록에 반영했습니다. 가상 배틀에서 효과 구현이 필요한 기술 · " + ", ".join(sorted(gap)))
        if not changes or changes.get("review"):
            details = "; ".join(changes.get("review", [])[:3])
            alert(row, "밸런스 변경 검토 필요", "자동으로 처리할 수 없는 공식 변경 사항이 있습니다."
                  + (f" {details}" if details else ""))

    signature = hashlib.sha256(json.dumps(profile, sort_keys=True).encode()).hexdigest()[:12]
    profile["version"] = f"{RULES_VERSION}/{signature}"
    from . import parties

    parties.sync()
    if ranker_key := ranker_feed.version():
        profile["version"] += f"+r{ranker_key}"
    profile["notes"] = notes
    return profile, alerts
