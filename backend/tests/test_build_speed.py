"""팀 자동 구성 속도·편의: 랭커 연습 경기 분할, 같은 조건 결과 재사용, 서버 쪽 취소."""
import time
import unittest
from unittest.mock import patch

from app import auto_team, main, recommend


def _fake_build(calls):
    def build(e, fmt, *args, progress=None, **kwargs):
        calls.append(fmt)
        for step in range(40):
            if progress:
                progress({"stage": "screen", "done": step, "total": 40})
            time.sleep(.02)
        return {"candidates": [{"id": "x", "members": []}], "evaluation": {"screened": 1, "seconds": 1}}

    return build


class BuildSpeedTest(unittest.TestCase):
    def setUp(self):
        main._build_cache.clear()

    @staticmethod
    def start(**body):
        return main.start_team_build(main.AutoTeamRequest(**body))

    def wait(self, job):
        for _ in range(300):
            body = main.team_build_status(job)
            if body["state"] != "running":
                return body
            time.sleep(.02)
        self.fail("build did not finish")

    def test_ranker_games_split_by_party_match_serial_result(self):
        e = main.engine()
        team = [e.default_set(f["id"], "Doubles") for f in e.meta("Doubles", 6)]
        whole = recommend.versus_rankers(e, "Doubles", team, 1, 77)
        count = len(recommend.ranker_rosters(e, "Doubles"))
        merged = {}
        for start in range(3):  # 3묶음으로 나눠 돌려도 같은 판이 나온다
            merged.update(recommend.ranker_rows(e, "Doubles", team, 1, 77, only=frozenset(range(start, count, 3))))
        self.assertEqual(recommend.ranker_report(e, "Doubles", merged), whole)

    def test_same_conditions_reuse_result(self):
        calls = []
        with patch.object(auto_team, "build", _fake_build(calls)):
            body = {"format": "Doubles", "styles": ["rain"], "depth": "quick"}
            first = self.start(**body)
            self.assertEqual(self.wait(first["id"])["state"], "done")
            second = self.start(**body)
            self.assertTrue(second.get("cached"))
            again = main.team_build_status(second["id"])
            self.assertEqual(again["state"], "done")
            self.assertTrue(again["result"]["cached"])
            # 다른 조건이거나 새로 만들기를 요청하면 다시 계산한다.
            self.wait(self.start(**{**body, "depth": "standard"})["id"])
            self.wait(self.start(**body, fresh=True)["id"])
        self.assertEqual(len(calls), 3)

    def test_cancel_stops_server_work(self):
        calls = []
        with patch.object(auto_team, "build", _fake_build(calls)):
            job = self.start(format="Doubles", styles=["sun"])["id"]
            self.assertEqual(main.cancel_team_build(job)["state"], "running")
            self.assertEqual(self.wait(job)["state"], "cancelled")
        self.assertFalse(main._build_cache)  # 취소된 작업은 저장하지 않는다
        with self.assertRaises(main.HTTPException):
            main.cancel_team_build("nope")


if __name__ == "__main__":
    unittest.main()
