"""새 시즌 랭커 파티 자동 반영: 글 찾기, 표 읽기, 시즌별 선택, 규칙 버전 지문."""
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

from app import parties, ranker_feed

ICON = '<img src="https://poke-data-r2.terurun.jp/icons/v2/pokemons/{}.webp?v=1" width="50" height="50" alt="x">'
BALL = '<img src="https://liberty-note.com/wp-content/uploads/2023/04/pokeball-sv.png" alt="モンスターボール">'


def row(rank, rating, player, mons):
    icons = "".join(ICON.format(m) for m in mons) if mons else BALL * 6
    return (f'<tr><td><strong>{rank}位</strong><br><strong>{rating}</strong></td><td><span>HN</span><br>'
            f'<strong>{player}</strong></td><td> -</td><td> -</td></tr>'
            f'<tr><td colspan="4" style="background:#fff;">{icons}</td></tr>')


TEAM = ["Garchomp", "Sneasler", "Kingambit", "Floette-Eternal", "Vivillon", "Basculegion"]
PAGE = "<table>" + "".join(row(i, 2400 - i, f"p{i}", TEAM) for i in range(1, 13)) + row(13, "-", "-", None) + "</table>"
LIST = ('<a href="https://liberty-note.com/2026/11/04/champions-seasonm7-top100/">M7</a>'
        '<a href="https://liberty-note.com/2026/12/03/champions-seasonm8-top100/">M8</a>'
        '<a href="https://liberty-note.com/2026/10/07/champions-seasonm6-top100/">M6</a>')


class RankerFeedTest(unittest.TestCase):
    def setUp(self):
        # 정리는 역순: 패치를 먼저 풀고 나서 실제 캐시로 랭커 목록을 되돌린다.
        self.addCleanup(parties.sync, True)
        folder = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(patch.object(ranker_feed, "CACHE_DIR", folder))
        self.enterContext(patch.object(ranker_feed, "known_ids",
                                       lambda: {"garchomp", "sneasler", "kingambit", "floetteeternal",
                                                "vivillonfancy", "basculegion"}))

    def test_discover_and_parse(self):
        found = ranker_feed.discover([LIST])
        self.assertEqual(found["M8"], ("https://liberty-note.com/2026/12/03/champions-seasonm8-top100/", "2026-12-03"))
        teams = ranker_feed.parse(PAGE, "M8", "u", known=ranker_feed.known_ids())
        self.assertEqual(len(teams), 12)  # 비공개(몬스터볼) 칸은 빠진다
        first = teams[0]
        self.assertEqual((first["id"], first["rank"], first["rating"], first["player"]), ("m8-d-1", 1, 2399, "p1"))
        self.assertEqual(first["ids"][3:5], ["floetteeternal", "vivillonfancy"])

    def test_refresh_fetches_newest_two_seasons_and_updates_rankers(self):
        pages = {ranker_feed.SEARCH: LIST, ranker_feed.FEED: ""}
        fetched = []

        def fetch(url):
            fetched.append(url)
            return pages.get(url, PAGE)

        now = datetime(2026, 12, 4, tzinfo=timezone.utc)
        self.assertTrue(ranker_feed.refresh(now, fetch=fetch))
        self.assertEqual(sorted(p.name for p in ranker_feed.CACHE_DIR.glob("*.json")), ["M7.json", "M8.json"])
        self.assertTrue(ranker_feed.version())
        # 방금 받은 시즌은 하루가 지나기 전엔 다시 받지 않는다.
        fetched.clear()
        self.assertFalse(ranker_feed.refresh(now, fetch=fetch))
        self.assertEqual(fetched, [ranker_feed.SEARCH, ranker_feed.FEED])

        self.assertTrue(parties.sync())
        seasons = {r["season"] for r in parties.RANKERS}
        self.assertEqual(seasons, {"M8", "M7"})
        self.assertEqual(sum(r["season"] == "M8" for r in parties.RANKERS), 12)
        self.assertLessEqual(sum(r["season"] == "M7" for r in parties.RANKERS), parties.PREVIOUS_TOP)
        self.assertTrue(any(r["id"].startswith("m8-") for r in parties._REPORTS))

    def test_too_few_rows_keeps_previous_copy(self):
        pages = {ranker_feed.SEARCH: LIST, ranker_feed.FEED: ""}
        now = datetime(2026, 12, 4, tzinfo=timezone.utc)
        self.assertFalse(ranker_feed.refresh(now, fetch=lambda url: pages.get(url, "<html>layout changed</html>")))
        self.assertFalse(list(ranker_feed.CACHE_DIR.glob("*.json")))

    def test_select_caps_newest_and_previous_season(self):
        rows = [{"id": f"{s}-{i}", "season": s, "format": "Doubles", "rank": i}
                for s in ("M6", "M7", "M8") for i in range(1, 41)]
        picked = parties.select_rankers(rows)
        self.assertEqual(sum(r["season"] == "M8" for r in picked), parties.NEWEST_TOP)
        self.assertEqual(sum(r["season"] == "M7" for r in picked), parties.PREVIOUS_TOP)
        self.assertFalse(any(r["season"] == "M6" for r in picked))
        self.assertEqual([r["rank"] for r in picked if r["season"] == "M8"][:3], [1, 2, 3])


if __name__ == "__main__":
    unittest.main()
