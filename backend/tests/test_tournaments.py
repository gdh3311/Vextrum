import json
import shutil
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest import mock

from app import tournaments
from app.main import engine

NOW = datetime(2026, 12, 3, tzinfo=timezone.utc)


def _set(pid, name, item=None):
    return {"id": pid, "name": name, "item": item, "ability": None, "nature": "Adamant",
            "attacks": ["Protect", "Fake Out"], "tera": None}


TEAM_A = [_set("rillaboom", "Rillaboom", "Assault Vest"), _set("incineroar", "Incineroar"),
          _set("charizard", "Charizard", "Charizardite Y"), _set("garchomp", "Garchomp"),
          _set("floette-eternal", "Eternal Flower Floette"), _set("sneasler", "Sneasler")]
TEAM_B = [_set("incineroar", "Incineroar"), _set("garchomp", "Garchomp"), _set("kingambit", "Kingambit"),
          _set("sneasler", "Sneasler"), _set("whimsicott", "Whimsicott"), _set("basculegion", "Basculegion")]

LISTING = [
    {"game": "VGC", "name": "Big Cup Reg M-D", "date": "2026-11-30T18:00:00.000Z", "format": "M-C", "id": "aaa",
     "players": 120},
    {"game": "VGC", "name": "Small cup", "date": "2026-11-30T18:00:00.000Z", "format": "M-C", "id": "bbb",
     "players": 12},
    {"game": "VGC", "name": "Scarlet Violet Reg I", "date": "2026-11-30T18:00:00.000Z", "format": "SVI",
     "id": "ccc", "players": 90},
    {"game": "VGC", "name": "Still running", "date": "2026-12-02T23:00:00.000Z", "format": "M-C", "id": "ddd",
     "players": 90},
    {"game": "VGC", "name": "Weekly", "date": "2026-11-20T18:00:00.000Z", "format": "M-C", "id": "eee",
     "players": 60},
]
STANDINGS = [
    {"name": "Alice", "country": "KR", "placing": 1, "record": {"wins": 8, "losses": 1}, "decklist": TEAM_A},
    {"name": "Bob", "country": "JP", "placing": 2, "record": {"wins": 7, "losses": 2}, "decklist": TEAM_B},
    {"name": "Hidden", "placing": 3, "record": {}, "decklist": None},
]


class TournamentTest(unittest.TestCase):
    def setUp(self):
        self.dir = Path(tempfile.mkdtemp())
        self.patches = [mock.patch.object(tournaments, "CACHE_DIR", self.dir),
                        mock.patch.object(tournaments, "INDEX", self.dir / "index.json")]
        for p in self.patches:
            p.start()
        self.calls = []

    def tearDown(self):
        for p in self.patches:
            p.stop()
        shutil.rmtree(self.dir, ignore_errors=True)

    def fetch(self, url):
        self.calls.append(url)
        return LISTING if url.endswith("limit=500") else STANDINGS

    def test_regulation_from_name_then_format(self):
        self.assertEqual(tournaments.regulation({"name": "Alpensee Tour (Reg M-D) #86", "format": "M-C"}), "M-D")
        self.assertEqual(tournaments.regulation({"name": "ApexVGC REG MD TOUR-1", "format": "CUSTOM"}), "M-D")
        self.assertEqual(tournaments.regulation({"name": "Weekly", "format": "M-C"}), "M-C")
        self.assertIsNone(tournaments.regulation({"name": "Runback Reg I", "format": "SVI"}))

    def test_refresh_keeps_finished_big_champions_events_once(self):
        self.assertEqual(tournaments.refresh(NOW, fetch=self.fetch, pause=0), 2)
        ids = {t["id"] for t in tournaments.cached()}
        self.assertEqual(ids, {"aaa", "eee"})
        aaa = next(t for t in tournaments.cached() if t["id"] == "aaa")
        self.assertEqual(aaa["regulation"], "M-D")
        self.assertEqual([x["placing"] for x in aaa["teams"]], [1, 2])  # 팀 비공개는 뺀다
        # 다시 갱신해도 받은 대회는 다시 받지 않는다
        self.calls.clear()
        self.assertEqual(tournaments.refresh(NOW, fetch=self.fetch, pause=0), 0)
        self.assertEqual(len(self.calls), 1)

    def test_report_maps_members_megas_usage_and_filter(self):
        tournaments.refresh(NOW, fetch=self.fetch, pause=0)
        e = engine()
        r = tournaments.report(e, "Doubles")
        self.assertEqual(r["regulations"], ["M-D", "M-C"])
        self.assertEqual(r["regulation"], "M-D")
        team = r["events"][0]["teams"][0]
        self.assertTrue(all(m["id"] for m in team["members"]))
        zard = next(m for m in team["members"] if m["id"] == "charizard")
        self.assertEqual(zard["mega"], "Mega Charizard Y")
        usage = {u["id"]: u for u in r["usage"]}
        self.assertEqual(usage["incineroar"]["count"], 2)
        self.assertEqual(usage["incineroar"]["pct"], 100.0)
        self.assertEqual(usage["rillaboom"]["wins"], 1)
        only = tournaments.report(e, "Doubles", "M-D", pokemon="kingambit")
        self.assertEqual([x["player"] for t in only["events"] for x in t["teams"]], ["Bob"])
        self.assertEqual(tournaments.report(e, "Singles")["events"], [])


if __name__ == "__main__":
    unittest.main()
