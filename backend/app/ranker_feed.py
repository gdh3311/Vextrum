"""시즌 최종 순위 상위 파티를 자동으로 받아 온다.

출처: liberty-note.com 의 "ランクバトルシーズンM-N ダブルバトルトップ100" 글
(https://liberty-note.com/YYYY/MM/DD/champions-seasonmN-top100/). 시즌이 끝나면 새 글이 올라온다.
글 목록은 사이트 검색 결과에서 찾고, 글마다 순위·레이팅·이름·포켓몬 6마리(아이콘 파일 이름)를 읽어
data/cache/rankers/<시즌>.json 에 저장한다. parties.sync() 가 이 파일을 랭커 목록에 합친다.
"""
from __future__ import annotations

import hashlib
import html as html_lib
import json
import re
import time
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

from . import collector

SEARCH = "https://liberty-note.com/?s=champions-season"
FEED = "https://liberty-note.com/feed/"
LINK = re.compile(r"https://liberty-note\.com/(\d{4})/(\d{2})/(\d{2})/champions-season(m\d+)-top100/")
CACHE_DIR = collector.CACHE / "rankers"
KEEP_SEASONS = 2          # 받아 두는 최근 시즌 수
RECHECK_DAYS = 14         # 새 글은 올라온 뒤 한동안 이름·파티가 채워지므로 이 기간엔 하루 한 번 다시 받는다
MIN_TEAMS = 10            # 이보다 적게 읽히면 글 형식이 바뀐 것으로 보고 저장하지 않는다

_ROW = re.compile(
    r"<tr><td><strong>(\d+)位</strong><br><strong>([\d.\-]+)</strong></td>"
    r"<td>.*?<strong>(.*?)</strong></td>.*?</tr>\s*"
    r"<tr><td colspan=\"4\"[^>]*>(.*?)</td></tr>", re.S)
_ICON = re.compile(r"/icons/v2/pokemons/([A-Za-z0-9\-]+)\.webp")


def _get(url: str) -> str:
    req = urllib.request.Request(url, headers=collector.UA)
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8", "replace")


def discover(pages: list[str]) -> dict[str, tuple[str, str]]:
    """{'M8': (url, 'YYYY-MM-DD')} — 글 목록 HTML/RSS 에서 시즌별 top100 글 주소."""
    found = {}
    for text in pages:
        for m in LINK.finditer(text):
            season = m.group(4).upper()
            found[season] = (m.group(0), f"{m.group(1)}-{m.group(2)}-{m.group(3)}")
    return found


def species_id(icon: str, known: set[str] | None = None) -> str:
    """아이콘 파일 이름(Showdown 표기) → 데이터 id. 'Floette-Eternal' → 'floetteeternal'.
    기본 모습 아이콘이 데이터에서는 특정 폼 id 인 경우(Vivillon → vivillonfancy, Maushold → mausholdfour),
    그 이름으로 시작하는 폼이 하나뿐이면 그 폼으로 맞춘다."""
    pid = collector.tid(icon)
    if known and pid not in known:
        forms = [k for k in known if k.startswith(pid)]
        if len(forms) == 1:
            return forms[0]
    return pid


def known_ids() -> set[str]:
    try:
        data = json.loads(collector.DATASET.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return set()
    pokemon = data.get("pokemon", {})
    return set(pokemon) if isinstance(pokemon, dict) else {p["id"] for p in pokemon}


def parse(text: str, season: str, url: str, fmt: str = "Doubles", known: set[str] | None = None) -> list[dict]:
    out = []
    for rank, rating, player, icons in _ROW.findall(text):
        ids = [species_id(i, known) for i in _ICON.findall(icons)]
        if len(ids) != 6:
            continue  # 파티 비공개 칸 (몬스터볼 그림)
        player = html_lib.unescape(re.sub(r"<[^>]+>", "", player)).strip()
        player = "" if player in ("", "-") else player
        rank = int(rank)
        rating = float(rating) if rating.replace(".", "").isdigit() else None
        out.append({"id": f"{season.lower()}-{fmt[0].lower()}-{rank}", "season": season, "format": fmt,
                    "rank": rank, "rating": round(rating) if rating else None,
                    "player": player or f"{rank}위",
                    "name": f"{player}의 파티" if player else f"{season} {rank}위 파티",
                    "source": url, "ids": ids, "auto": True})
    return out


def _season_number(season: str) -> int:
    return int(season[1:]) if season[1:].isdigit() else -1


def cached() -> list[dict]:
    rows = []
    for path in sorted(CACHE_DIR.glob("M*.json")):
        try:
            rows.extend(json.loads(path.read_text(encoding="utf-8"))["teams"])
        except (OSError, ValueError, KeyError):
            continue
    return rows


def version() -> str:
    """저장된 랭커 목록의 지문. 바뀌면 규칙 버전에 붙어 분석·캐시가 다시 계산된다."""
    files = sorted(CACHE_DIR.glob("M*.json"))
    if not files:
        return ""
    digest = hashlib.sha256()
    for path in files:
        try:
            digest.update(path.name.encode())
            digest.update(json.dumps(json.loads(path.read_text(encoding="utf-8"))["teams"], sort_keys=True).encode())
        except (OSError, ValueError, KeyError):
            continue
    return digest.hexdigest()[:8]


def refresh(now: datetime | None = None, fetch=_get) -> bool:
    """새 시즌 글을 찾아 받아 둔다. 바뀐 것이 있으면 True."""
    now = now or datetime.now(timezone.utc)
    pages = []
    for url in (SEARCH, FEED):
        try:
            pages.append(fetch(url))
        except OSError as error:
            print(f"ranker list check failed ({url}): {error}", flush=True)
    found = discover(pages)
    if not found:
        return False
    newest = sorted(found, key=_season_number)[-KEEP_SEASONS:]
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    changed = False
    known = known_ids()
    for season in newest:
        url, posted = found[season]
        path = CACHE_DIR / f"{season}.json"
        if path.exists():
            age_days = (time.time() - path.stat().st_mtime) / 86400
            post_age = (now - datetime.fromisoformat(posted).replace(tzinfo=timezone.utc)).days
            if post_age > RECHECK_DAYS or age_days < 1:
                continue
        try:
            teams = parse(fetch(url), season, url, known=known)
        except OSError as error:
            print(f"ranker page fetch failed ({url}): {error}", flush=True)
            continue
        if len(teams) < MIN_TEAMS:
            print(f"ranker page {season}: only {len(teams)} teams parsed; keeping the previous copy", flush=True)
            continue
        old = None
        if path.exists():
            try:
                old = json.loads(path.read_text(encoding="utf-8"))["teams"]
            except (OSError, ValueError, KeyError):
                old = None
        body = {"season": season, "source": url, "posted": posted, "checkedAt": now.isoformat(), "teams": teams}
        path.write_text(json.dumps(body, ensure_ascii=False, indent=1), encoding="utf-8")
        changed |= old != teams
    return changed
