import math
import unittest

from app.main import speed_quiz


class SpeedQuizTest(unittest.TestCase):
    def test_speed_matches_lv50_formula_and_scarf(self):
        rows = speed_quiz("Doubles", 40)
        self.assertEqual(len(rows), 40)
        for r in rows:
            v = r["base"] + 20 + r["points"]
            boost = {"Timid": 1.1, "Jolly": 1.1, "Hasty": 1.1, "Naive": 1.1,
                     "Brave": .9, "Quiet": .9, "Relaxed": .9, "Sassy": .9}.get(r["nature"], 1)
            stat = math.floor(v * boost)
            self.assertEqual(r["stat"], stat, r["id"])
            self.assertEqual(r["speed"], int(stat * (1.5 if r["scarf"] else 1)), r["id"])


if __name__ == "__main__":
    unittest.main()
