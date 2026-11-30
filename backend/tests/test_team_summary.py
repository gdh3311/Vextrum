"""팀 빌더 요약 타일과 스피드 컨트롤 경고 등급."""
import unittest

from app import main


class TeamSummaryTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.e = main.engine()

    def summary(self, team, fmt="Doubles"):
        res = self.e.analyze_team(team, fmt)
        return {t["key"]: t for t in res["summary"]}, res["warnings"]

    def set_of(self, pid, moves):
        s = self.e.default_set(pid, "Doubles")
        s["moves"] = moves
        return s

    def test_tiles_cover_double_roles_and_flag_missing_speed_control(self):
        meta = [f["id"] for f in self.e.meta("Doubles", 6)]
        team = [self.set_of(pid, ["Protect", "Earthquake", "Rock Slide", "Iron Head"]) for pid in meta]
        tiles, warnings = self.summary(team)
        self.assertEqual(list(tiles), ["physical", "special", "speedcontrol", "intimidate", "fakeout", "priority",
                                       "redirect"])
        self.assertEqual(tiles["speedcontrol"]["status"], "missing")
        self.assertEqual(tiles["physical"]["count"], 6)
        self.assertEqual(tiles["special"]["status"], "short")
        speed = [w for w in warnings if w["text"] == "스피드 컨트롤이 없습니다"]
        self.assertEqual(speed[0]["severity"], "mid")
        # 빠진 역할 목록에는 스피드 컨트롤을 다시 넣지 않는다.
        self.assertFalse(any("스피드 컨트롤" in w["text"] for w in warnings if w["text"].startswith("빠진 역할")))

    def test_counts_kinds_and_single_setter_is_thin(self):
        meta = [f["id"] for f in self.e.meta("Doubles", 6)]
        team = [self.set_of(pid, ["Protect", "Earthquake", "Rock Slide", "Iron Head"]) for pid in meta]
        team[0]["moves"] = ["Tailwind", "Icy Wind", "Protect", "Earthquake"]
        tiles, warnings = self.summary(team)
        self.assertEqual(tiles["speedcontrol"]["count"], 1)
        self.assertEqual(tiles["speedcontrol"]["status"], "thin")
        self.assertEqual(len(tiles["speedcontrol"]["kinds"]), 2)
        self.assertFalse(any(w["text"] == "스피드 컨트롤이 없습니다" for w in warnings))

    def test_singles_rows(self):
        team = [self.e.default_set(f["id"], "Singles") for f in self.e.meta("Singles", 6)]
        tiles, _ = self.summary(team, "Singles")
        self.assertEqual(list(tiles), ["physical", "special", "priority", "pivot", "hazard", "setup", "recovery"])


if __name__ == "__main__":
    unittest.main()
