import json
import os
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

os.environ.setdefault("SIM_PARALLEL", "0")

from app import auto_team, battle_lab, collector, regulation, research  # noqa: E402
from app.engine import Engine  # noqa: E402


@unittest.skipUnless(collector.DATASET.is_file(), "requires the collected Champions dataset")
class ResearchTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = Engine(json.loads(collector.DATASET.read_text(encoding="utf-8")))
        cls.tmp = tempfile.TemporaryDirectory()
        cls.original = research.DB
        research.DB = Path(cls.tmp.name) / "research.sqlite"
        cls.lab = research.Lab()
        cls.lab.set_setting("intensity", "low")
        cls.lab.rng.seed(7)
        for _ in range(4):
            cls.lab.step(cls.engine, "Doubles")

    @classmethod
    def tearDownClass(cls):
        cls.lab.db().close()
        research.DB = cls.original
        cls.tmp.cleanup()

    def test_generations_accumulate_valid_teams_and_pair_stats(self):
        rows = self.lab.rows("Doubles", regulation.version_key(self.engine.d))
        self.assertGreaterEqual(len(rows), 10)
        ctx = self.lab.context(self.engine, "Doubles")
        for r in rows:
            roster = [ctx.candidate(s) for s in r["sets"]]
            self.assertTrue(ctx.valid(roster), r["species"])
            self.assertIn(r["archetype"], research.ARCHETYPES)
            self.assertIn(r["bucket"], research.BUCKETS)
            self.assertGreater(r["games"], 0)
        pairs, singles = self.lab.synergy("Doubles", regulation.version_key(self.engine.d))
        self.assertTrue(pairs and singles)

    def test_retests_add_games_to_existing_teams(self):
        before = {r["sig"]: r["games"] for r in self.lab.rows("Doubles", regulation.version_key(self.engine.d))}
        self.lab.step(self.engine, "Doubles")
        after = {r["sig"]: r["games"] for r in self.lab.rows("Doubles", regulation.version_key(self.engine.d))}
        self.assertTrue(any(after[sig] > games for sig, games in before.items() if sig in after))

    def test_views_and_builder_seeds(self):
        board = self.lab.leaderboard(self.engine, "Doubles", minimum=1, limit=5)
        self.assertTrue(board)
        self.assertEqual(len(board[0]["members"]), 6)
        self.assertTrue(board[0]["guide"]["plans"])
        self.assertEqual(board[0]["guide"]["lead"]["evidence"], "simulation")
        self.assertEqual(board, sorted(board, key=lambda t: -t["low"]))
        status = self.lab.status(self.engine, "Doubles")
        self.assertGreater(status["battles"], 0)
        seeds = self.lab.seeds(self.engine, "Doubles", lambda roster: len(roster) == 6, minimum=1)
        self.assertTrue(seeds)
        self.assertTrue(all(arch in auto_team.STYLES for arch, _ in seeds))

    def test_holdout_scores_are_persisted_without_changing_search_scores(self):
        fmt, e = "Doubles", self.engine
        version = regulation.version_key(e.d)
        # 검증 대상은 40판 이상 쌓인 상위 팀이다. 데이터(시즌)에 따라 4세대만으로는 모자랄 수 있어 더 돌린다.
        for _ in range(8):
            if any(r["games"] >= 40 for r in self.lab.rows(fmt, version)[:12]):
                break
            self.lab.step(e, fmt)
        before = {r["sig"]: (r["games"], r["wins"]) for r in self.lab.rows(fmt, version)}
        self.lab.evaluate_holdout(e, fmt, version)
        after = {r["sig"]: (r["games"], r["wins"]) for r in self.lab.rows(fmt, version)}
        self.assertEqual(before, after)
        rows = self.lab.leaderboard(e, fmt, minimum=1, limit=60)
        self.assertTrue(any(row.get("holdout", {}).get("kind") == "synthetic_core_holdout" for row in rows))


class ResearchControlTest(unittest.TestCase):
    def setUp(self):
        folder = self.enterContext(tempfile.TemporaryDirectory())
        self.enterContext(patch.object(research, "DB", Path(folder) / "research.sqlite"))
        self.lab = research.Lab()
        self.addCleanup(self.lab.db().close)

    def test_startup_requires_opt_in_and_remembers_stop(self):
        from app import main

        with patch.object(research, "LAB", self.lab), patch.object(self.lab, "start") as start:
            self.lab.set_setting("enabled", True)
            main.start_research()
            start.assert_not_called()
            self.lab.set_setting("opted_in", True)
            main.start_research()
            start.assert_called_once_with(main.engine)
            self.lab.stop()
            main.start_research()
            self.assertEqual(start.call_count, 1)
        self.assertFalse(self.lab.setting("opted_in"))
        self.assertFalse(self.lab.setting("enabled"))

    def test_stop_interrupts_active_research_and_serializes_restart(self):
        entered, allow_check = threading.Event(), threading.Event()
        engine = object()

        def step(e, fmt, *, check):
            entered.set()
            allow_check.wait(10)
            check()
            self.fail("Research advanced after cancellation")

        with patch.object(self.lab, "step", side_effect=step):
            self.assertTrue(self.lab.start(lambda: engine))
            thread = self.lab.thread
            try:
                self.assertTrue(entered.wait(6))
                self.lab.stop()
                self.assertTrue(self.lab.control_state()["stopping"])
                self.assertFalse(self.lab.start(lambda: engine))
                self.assertFalse(self.lab.setting("opted_in"))
            finally:
                self.lab.stop()
                allow_check.set()
                thread.join(5)
        self.assertFalse(thread.is_alive())
        self.assertEqual(self.lab.control_state(), {"running": False, "stopping": False, "intensity": "low"})
        self.assertIsNone(self.lab.error)
        self.assertEqual(self.lab.session_battles, 0)
        self.assertTrue(self.lab.start(lambda: engine))
        thread = self.lab.thread
        self.lab.stop()
        thread.join(5)
        self.assertFalse(thread.is_alive())

    def test_battle_checks_cancellation_between_turns(self):
        class Battle:
            winner = None
            turns = 0

            def advance(self):
                self.turns += 1

        sim = Battle()
        match = type("Match", (), {"ours": [], "roster": [], "theirs": [], "battle_seed": 1, "style": "balance"})()

        def check():
            if sim.turns == 1:
                raise research.ResearchStopped

        with patch.object(battle_lab.simulation, "Battle", return_value=sim):
            with self.assertRaises(research.ResearchStopped):
                battle_lab._play(None, "Doubles", [], match, "ultra", check=check)
        self.assertEqual(sim.turns, 1)


if __name__ == "__main__":
    unittest.main()
