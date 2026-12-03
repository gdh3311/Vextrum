import unittest

from app import damage_calc as dc
from app.main import engine


class SpreadSolverTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.e = engine()

    def test_survive_options_are_minimal_and_actually_survive(self):
        e = self.e
        r = dc.solve(e, "Doubles", {"id": "rillaboom"}, {"id": "sneasler"}, "High Horsepower", spread=False)
        self.assertFalse(r["survivesNow"])
        self.assertTrue(r["survive"])
        for o in r["survive"]:
            pts = {**e.resolve({"id": "sneasler"}, "Doubles")["points"], **o["points"]}
            got = dc.calc(e, "Doubles", {"id": "rillaboom", "moves": ["High Horsepower"]},
                          {"id": "sneasler", "points": pts}, spread=False)["moves"][0]
            self.assertGreater(got["hits"], 1)
            # 한 포인트 덜 주면 쓰러진다
            k = r["defKey"]
            less = {**pts, k: pts[k] - 1} if pts[k] > 0 else {**pts, "hp": pts["hp"] - 1}
            got = dc.calc(e, "Doubles", {"id": "rillaboom", "moves": ["High Horsepower"]},
                          {"id": "sneasler", "points": less}, spread=False)["moves"][0]
            self.assertEqual(got["hits"], 1)
        least = min(r["survive"], key=lambda o: o["points"]["hp"] + o["points"][r["defKey"]])
        self.assertEqual(least["overBudget"], least["total"] > 66)

    def test_ko_points_are_the_minimum_for_a_sure_ko(self):
        e = self.e
        r = dc.solve(e, "Doubles", {"id": "rillaboom"}, {"id": "sneasler"}, "High Horsepower", spread=False)
        ko = r["ko"]
        self.assertEqual(ko["hits"], 1)
        base = e.resolve({"id": "rillaboom"}, "Doubles")["points"]
        sure = lambda p: dc.calc(e, "Doubles", {"id": "rillaboom", "moves": ["High Horsepower"], "points": {**base, "atk": p}},  # noqa: E731
                                 {"id": "sneasler"}, spread=False)["moves"][0]["sureHits"]
        self.assertEqual(sure(ko["points"]), 1)
        if ko["points"]:
            self.assertNotEqual(sure(ko["points"] - 1), 1)

    def test_status_move_is_skipped(self):
        r = dc.solve(self.e, "Doubles", {"id": "incineroar"}, {"id": "garchomp"}, "Fake Out")
        self.assertFalse(r.get("status"))  # 속이다는 공격기
        r = dc.solve(self.e, "Doubles", {"id": "incineroar"}, {"id": "garchomp"}, "Parting Shot")
        self.assertTrue(r["status"])


if __name__ == "__main__":
    unittest.main()
