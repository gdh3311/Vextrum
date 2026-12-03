import unittest

from app import counterplay, main


class CounterplayTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.e = main.engine()

    def team(self, *sets):
        team = []
        for pid, changes in sets:
            r = dict(self.e.default_resolved(pid, "Doubles"))
            r.update(changes)
            team.append(r)
        return team, [{"ko": r["ko"], "name": r["name"]} for r in team]

    def rows(self, *sets):
        team, members = self.team(*sets)
        return {r["key"]: r for r in counterplay.check(self.e, team, members, "Doubles")}

    def test_taunt_and_own_trick_room_answer_trick_room(self):
        rows = self.rows(("incineroar", {"moves": ["Taunt", "Flare Blitz", "Protect", "Knock Off"]}),
                         ("garchomp", {"moves": ["Trick Room", "Earthquake", "Protect", "Rock Slide"]}))
        self.assertEqual(rows["trickroom"]["status"], "covered")
        self.assertEqual(len(rows["trickroom"]["answers"]), 2)
        self.assertIn("역트릭룸", rows["trickroom"]["answers"][1]["how"])

    def test_fake_out_alone_only_thins_trick_room(self):
        rows = self.rows(("incineroar", {"moves": ["Fake Out", "Flare Blitz", "Protect", "Knock Off"], "speed": 200}),
                         ("garchomp", {"moves": ["Earthquake", "Protect", "Rock Slide", "Dragon Claw"], "speed": 200}))
        self.assertEqual(rows["trickroom"]["status"], "thin")
        # 광역기(지진·스톤샤워)는 한카리아스만 있어 유도 대응은 한 마리
        self.assertEqual(rows["redirect"]["status"], "thin")

    def test_singles_skip_doubles_only_threats(self):
        team, members = self.team(("garchomp", {}), ("incineroar", {}))
        keys = {r["key"] for r in counterplay.check(self.e, team, members, "Singles")}
        self.assertEqual(keys, {"setup", "weather"})
