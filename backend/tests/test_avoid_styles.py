import json
import os
import unittest

os.environ.setdefault("SIM_PARALLEL", "0")

from app import auto_team, collector  # noqa: E402
from app.engine import Engine  # noqa: E402


def _moves(m):
    s = m.get("set") or m
    return set(s.get("moves") or ())


def _ability(m):
    return (m.get("set") or m).get("ability")


@unittest.skipUnless(collector.DATASET.is_file(), "requires the collected Champions dataset")
class AvoidStylesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = Engine(json.loads(collector.DATASET.read_text(encoding="utf-8")))

    def test_avoided_styles_leave_no_setters_except_pinned(self):
        e = self.engine
        result = auto_team.build(e, "Doubles", [], ["whimsicott"], [], depth="quick", tune="off", rankers=False,
                                 avoid=["tailwind", "trickroom", "rain"])
        self.assertTrue(result["candidates"])
        for c in result["candidates"]:
            for m in c["members"]:
                if m["id"] == "whimsicott":
                    continue  # 꼭 넣을 포켓몬은 비선호 전략이어도 그대로 둔다
                self.assertNotIn("Tailwind", _moves(m), c["name"])
                self.assertNotIn("Trick Room", _moves(m), c["name"])
                self.assertNotIn("Rain Dance", _moves(m), c["name"])
                self.assertNotEqual(_ability(m), "Drizzle", c["name"])

    def test_same_style_cannot_be_preferred_and_avoided(self):
        with self.assertRaises(ValueError):
            auto_team.build(self.engine, "Doubles", ["tailwind"], [], [], depth="quick", avoid=["tailwind"])
        with self.assertRaises(ValueError):
            auto_team.build(self.engine, "Doubles", [], [], [], depth="quick", avoid=["nope"])


if __name__ == "__main__":
    unittest.main()
