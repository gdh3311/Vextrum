import unittest

from app import profile

MOVES = {"Fake Out": {"category": "Physical"}, "Parting Shot": {"category": "Status"},
         "Flare Blitz": {"category": "Physical"}, "Knock Off": {"category": "Physical"},
         "Protect": {"category": "Status"}, "Draco Meteor": {"category": "Special"},
         "Earthquake": {"category": "Physical"}}


def mon(**base):
    stats = {"hp": 80, "atk": 80, "def": 80, "spa": 80, "spd": 80, "spe": 80, **base}
    return {"stats": {k: v + (75 if k == "hp" else 20) for k, v in stats.items()}}


class ProfileTest(unittest.TestCase):
    def test_fake_out_and_pivot_make_a_support_and_protect_is_ignored(self):
        usage = {"moves": [{"name": "Fake Out", "pct": 95}, {"name": "Parting Shot", "pct": 70},
                           {"name": "Flare Blitz", "pct": 60}, {"name": "Knock Off", "pct": 50},
                           {"name": "Protect", "pct": 90}]}
        self.assertEqual(profile.playstyle(mon(), MOVES, usage)["style"], "서포터")

    def test_usage_decides_attacker_kind(self):
        usage = {"moves": [{"name": "Earthquake", "pct": 90}, {"name": "Draco Meteor", "pct": 20}]}
        out = profile.playstyle(mon(atk=130, spe=102), MOVES, usage)
        self.assertEqual(out["style"], "물리 어태커")
        self.assertEqual(out["basis"], "채용 기술 기준")
        self.assertIn("빠른 편", out["tags"])
        self.assertIn("화력 높음", out["tags"])

    def test_new_pokemon_fall_back_to_stats(self):
        out = profile.playstyle(mon(hp=100, atk=50, spa=150, spe=110), MOVES, None)
        self.assertEqual(out["style"], "특수 어태커")
        self.assertTrue(out["basis"].startswith("능력치 기준"))
        tank = profile.playstyle(mon(hp=150, atk=80, **{"def": 110}, spa=60, spd=100, spe=30), MOVES, None)
        self.assertEqual(tank["style"], "탱커")
        self.assertIn("느림 · 트릭룸 후보", tank["tags"])
        self.assertEqual(tank["baseTotal"], 150 + 80 + 110 + 60 + 100 + 30)
