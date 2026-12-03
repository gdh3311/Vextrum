import unittest
from unittest import mock

from app import tiers
from app.main import engine


class TierTest(unittest.TestCase):
    def test_tiers_have_fixed_sizes_and_sorted_scores(self):
        r = tiers.report(engine(), "Singles")
        sizes = [len(t["mons"]) for t in r["tiers"]]
        self.assertEqual(sizes[:4], [6, 12, 18, 24])
        scores = [m["score"] for t in r["tiers"] for m in t["mons"]]
        self.assertEqual(scores, sorted(scores, reverse=True))
        self.assertEqual(len({m["id"] for t in r["tiers"] for m in t["mons"]}), len(scores))

    def test_ranker_share_lifts_and_newcomers_are_estimated(self):
        e = engine()
        ranked = [p for p in e.ranked("Doubles") if e.eligible(p["id"])][:40]
        a, b = ranked[10], ranked[11]
        season = "M8"
        teams = [{"season": season, "format": "Doubles", "ids": [b["id"], "x", "y", "z", "w", "v"]}] * 10 + \
                [{"season": season, "format": "Doubles", "ids": [a["id"], "x", "y", "z", "w", "v"]}]
        with mock.patch.object(tiers.ranker_feed, "cached", return_value=teams):
            r = tiers.report(e, "Doubles")
        flat = {m["id"]: m for t in r["tiers"] for m in t["mons"]}
        if b["ranks"].get(season, {}).get("Doubles") and a["ranks"].get(season, {}).get("Doubles"):
            self.assertGreater(flat[b["id"]]["score"], flat[a["id"]]["score"])
        for m in flat.values():
            p = e.P[m["id"]]
            if not p["ranks"].get(season, {}).get("Doubles"):
                self.assertIsNone(m["ranker"])
                self.assertTrue(m.get("estimated"))


if __name__ == "__main__":
    unittest.main()
