"""시뮬레이터 규칙 회귀 테스트 (진단 보고서 9장 후속 수정).

각 테스트는 한 규칙만 본다. 상대 행동이 끼어들지 않도록 필요한 경우 내부 함수를 직접 부른다.
"""
import json
import os
import unittest

os.environ.setdefault("SIM_PARALLEL", "0")

from app import collector, simulation  # noqa: E402
from app.engine import Engine  # noqa: E402

FMT = "Doubles"


@unittest.skipUnless(collector.DATASET.is_file(), "requires the collected Champions dataset")
class SimRulesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.e = Engine(json.loads(collector.DATASET.read_text(encoding="utf-8")))

    def s(self, pid, **kw):
        base = self.e.default_set(pid, FMT)
        if "mega" not in kw and base.get("mega"):
            kw["mega"] = None  # 기본 세트가 메가면 명시하지 않는 한 비메가로
            if kw.get("item") is None and self.e.find_mega(self.e.P[pid], stone=base.get("item")):
                kw["item"] = "Sitrus Berry"
        return {**base, **kw}

    def battle(self, mine, foes, seed=1):
        return simulation.Battle(self.e, FMT, mine, foes, seed, log=False)

    def foes(self):
        return [self.s(p) for p in ("incineroar", "whimsicott", "sneasler", "kingambit")]

    def test_canonical_ground_moves_keep_their_distinct_effects_and_labels(self):
        e = self.e
        resolved = e.resolve(self.s("garchomp", moves=["stompingtantrum", "bulldoze"]), FMT)
        self.assertEqual(resolved["moves"], ["Stomping Tantrum", "Bulldoze"])
        self.assertEqual(e.M["Stomping Tantrum"]["ko"], "분함의발구르기")
        self.assertEqual(e.M["Bulldoze"]["ko"], "땅고르기")
        self.assertEqual(e.M["Stomping Tantrum"]["target"], "normal")
        self.assertEqual(e.M["Bulldoze"]["target"], "allAdjacent")

    def test_stomping_tantrum_boost_after_immunity_and_expires(self):
        b = self.battle([self.s("garchomp", moves=["Stomping Tantrum", "Earthquake"], item=None)],
                        [self.s("dragonite", item=None), self.s("kingambit", item=None)])
        actor = b.teams[0][0]
        target = b.teams[1][1]
        base = b._damage(actor, target, "Stomping Tantrum", False)[0]
        self.assertFalse(b._attack(0, 0, actor, "Stomping Tantrum", 0, 0, ()))
        b.turn = 2
        self.assertGreater(b._damage(actor, target, "Stomping Tantrum", False)[0], 1.8 * base)
        b.turn = 3
        self.assertEqual(b._damage(actor, target, "Stomping Tantrum", False)[0], base)

    def test_protean_changes_type_once_per_switch_in(self):
        b = self.battle([self.s("meowscarada", moves=["Flower Trick", "Triple Axel", "Knock Off", "U-turn"],
                                ability="Protean", item=None)],
                        [self.s("incineroar", item=None)])
        actor, target = b.teams[0][0], b.teams[1][0]
        actor.withdraw()  # 위협으로 내려간 공격을 지우고 비교한다
        fresh = b._damage(actor, target, "Triple Axel", False)[0]
        actor.protean_type = "Grass"  # 처음 쓴 기술이 트릭플라워였다
        self.assertLess(b._damage(actor, target, "Triple Axel", False)[0], fresh / 1.4)
        actor.withdraw()  # 교체하면 다시 한 번 바뀔 수 있다
        self.assertEqual(b._damage(actor, target, "Triple Axel", False)[0], fresh)

    def test_stomping_tantrum_protected_attack_is_neutral(self):
        b = self.battle([self.s("garchomp", moves=["Stomping Tantrum"], item=None)],
                        [self.s("kingambit", item=None)])
        actor = b.teams[0][0]
        target = b.teams[1][0]
        base = b._damage(actor, target, "Stomping Tantrum", False)[0]
        target.protected = True
        self.assertFalse(b._attack(0, 0, actor, "Stomping Tantrum", 0, 0, ()))
        b.turn = 2
        self.assertEqual(b._damage(actor, target, "Stomping Tantrum", False)[0], base)

    def test_unsupported_effects_report_the_exact_set_elements(self):
        sets = [self.s("sableye", moves=["Trick", "Protect"], item="Eject Button")]
        report = simulation.rules_report(self.e, FMT, sets)
        self.assertEqual(report["status"], "UNSIMULATABLE")
        self.assertEqual({r["name"] for r in report["issues"]}, {"Trick", "Eject Button"})

    def test_imprison_stops_queued_trick_room_and_ends_when_user_switches(self):
        b = self.battle([self.s("chandelure", moves=["Imprison", "Trick Room"]),
                         self.s("garchomp"), self.s("rillaboom")],
                        [self.s("chandelure", moves=["Trick Room", "Protect"]),
                         self.s("arcanine", moves=["Protect"])])
        b._resolve_actions([{"slot": 0, "kind": "move", "move": "Imprison"}],
                           [{"slot": 0, "kind": "move", "move": "Trick Room"}])
        foe = b.teams[1][0]
        self.assertEqual(b.trick_room, 0)
        self.assertNotIn("Trick Room", b._moves(foe))
        b._switch(0, 0, 2)
        self.assertIn("Trick Room", b._moves(foe))

    def test_disable_blocks_queued_move_and_mental_herb_cures_it(self):
        b = self.battle([self.s("gengar", moves=["Disable"])],
                        [self.s("kingambit", moves=["Iron Head", "Protect"], item=None)])
        foe = b.teams[1][0]
        foe.last_move = "Iron Head"
        b._resolve_actions([{"slot": 0, "kind": "move", "move": "Disable", "target": 0}],
                           [{"slot": 0, "kind": "move", "move": "Iron Head", "target": 0}])
        self.assertEqual(foe.disable, 4)
        self.assertEqual(foe.failed_move_turn, b.turn)
        self.assertNotIn("Iron Head", b._moves(foe))
        for _ in range(4):
            b._end_turn()
        self.assertIsNone(foe.disabled_move)
        self.assertIn("Iron Head", b._moves(foe))

        herb = self.battle([self.s("gengar", moves=["Disable"])],
                           [self.s("kingambit", moves=["Iron Head"], item="Mental Herb")])
        target = herb.teams[1][0]
        target.last_move = "Iron Head"
        self.assertTrue(herb._targeted(0, herb.teams[0][0], target, "Disable"))
        self.assertTrue(target.item_used)
        self.assertIsNone(target.disabled_move)

    def test_champions_move_numbers_and_aura_guard(self):
        self.assertEqual([self.e.M[m]["power"] for m in ("Slash", "Meteor Assault", "Snipe Shot")], [80, 170, 85])
        self.assertEqual(self.e.M["Make It Rain"]["accuracy"], 95)
        b = self.battle([self.s("garchomp", moves=["Dragon Claw", "Earthquake"], item=None)],
                        [self.s("golisopod", item=None)])
        actor, target = b.teams[0][0], b.teams[1][0]
        target.mon["ability"] = None
        reference = [b._damage(actor, target, move, False)[0] for move in actor.mon["moves"]]
        target.mon["ability"] = "Aura Guard"
        guarded = [b._damage(actor, target, move, False)[0] for move in actor.mon["moves"]]
        self.assertAlmostEqual(guarded[0], reference[0] / 2)
        self.assertEqual(guarded[1], reference[1])

    # ---------------- 메가진화
    def mega_sets(self):
        e = self.e
        golisopod = {**e.default_set("golisopod", FMT), "item": "Golisopite"}
        dragonite = {**e.default_set("dragonite", FMT), "item": "Dragoninite"}
        return golisopod, dragonite

    def test_mega_candidates_start_in_base_form(self):
        g, d = self.mega_sets()
        b = self.battle([g, d, self.s("garchomp", item="Choice Scarf"), self.s("rillaboom", item="Expert Belt")],
                        self.foes())
        self.assertFalse(any(f.mon["mega"] for f in b.teams[0]))
        self.assertIsNotNone(b.teams[0][0].mega_form)
        self.assertIsNotNone(b.teams[0][1].mega_form)

    def test_manual_mega_can_be_held_and_invalid_actions_do_not_consume_it(self):
        g, d = self.mega_sets()
        g, d = ({**s, "moves": ["Protect"]} for s in (g, d))
        foe = self.s("chandelure", moves=["Protect"], item=None)
        b = simulation.Battle(self.e, FMT, [g, d], [foe], 2, log=False, manual=True)
        actions = [{"slot": i, "kind": "move", "move": "Protect", "target": None} for i in range(2)]
        b.advance(actions)
        self.assertTrue(b.mega_left[0])
        with self.assertRaises(ValueError):
            b.advance(actions, mega_slot=2)
        self.assertTrue(b.mega_left[0])
        b.advance(actions, mega_slot=1)
        self.assertFalse(b.mega_left[0])
        self.assertFalse(b.teams[0][0].mon["mega"])
        self.assertTrue(b.teams[0][1].mon["mega"])

    def test_one_mega_per_battle_chosen_at_turn_start(self):
        g, d = self.mega_sets()
        b = self.battle([g, d, self.s("garchomp", item="Choice Scarf"), self.s("rillaboom", item="Expert Belt")],
                        self.foes())
        b._mega_turn()
        evolved = [f for f in b.teams[0] if f.mon["mega"]]
        self.assertEqual(len(evolved), 1)  # 둘 다 필드에 있어도 하나만
        self.assertFalse(b.mega_left[0])
        before = [f.mon["name"] for f in b.teams[0]]
        b._mega_turn()
        self.assertEqual(before, [f.mon["name"] for f in b.teams[0]])  # 다시는 진화하지 않는다

    def test_back_mega_can_evolve_after_entering(self):
        g, _ = self.mega_sets()
        b = self.battle([self.s("garchomp", item="Choice Scarf"), self.s("rillaboom", item="Expert Belt"), g,
                         self.s("sylveon", item="Fairy Feather")], self.foes())
        b._mega_turn()
        self.assertTrue(b.mega_left[0])  # 필드에 메가 후보가 없으면 아껴 둔다
        b.active[0][0] = 2  # 후발 갑주무사가 나왔다고 치고
        b._mega_turn()
        self.assertTrue(b.teams[0][2].mon["mega"])

    def test_mega_keeps_hp_ratio_and_stone_is_not_removable(self):
        _, d = self.mega_sets()
        b = self.battle([d, self.s("garchomp", item="Choice Scarf")], self.foes())
        f = b.teams[0][0]
        self.assertFalse(b._removable(f))  # 진화 전에도 메가스톤은 빼앗기지 않는다
        f.hp = f.max_hp // 2
        b._mega_turn()
        self.assertAlmostEqual(f.hp / f.max_hp, .5, delta=.02)

    # ---------------- 날씨 무효
    def test_cloud_nine_suppresses_weather_effects(self):
        b = self.battle([self.s("garchomp"), self.s("rillaboom")], self.foes())
        b.weather, b.weather_turns = "sun", 5
        self.assertEqual(b._wx, "sun")
        b.teams[0][0].mon = {**b.teams[0][0].mon, "ability": "Cloud Nine"}
        self.assertEqual(b._wx, "")
        self.assertEqual(b.weather, "sun")  # 날씨 자체는 남아 있다 (턴은 그대로 줄어든다)

    # ---------------- 위력 변동 기술
    def test_eruption_scales_with_hp(self):
        b = self.battle([self.s("typhlosionhisui") if "typhlosionhisui" in self.e.P else self.s("chandelure"),
                         self.s("rillaboom")], self.foes())
        actor = b.teams[0][0]
        # 맹화(체력 1/3 이하 불꽃 1.5배)가 섞이지 않게 특성을 고정한다
        actor.mon = {**actor.mon, "moves": ["Eruption"], "ability": "Flash Fire"}
        target = b.teams[1][0]
        full, _ = b._damage(actor, target, "Eruption", False)
        actor.hp = actor.max_hp // 4
        quarter, _ = b._damage(actor, target, "Eruption", False)
        self.assertLess(quarter, full * .35)

    def test_last_respects_grows_with_fainted_allies(self):
        b = self.battle([self.s("basculegion"), self.s("rillaboom"), self.s("garchomp")], self.foes())
        actor, target = b.teams[0][0], b.teams[1][0]
        none, _ = b._damage(actor, target, "Last Respects", False)
        b.teams[0][2].hp = 0
        one, _ = b._damage(actor, target, "Last Respects", False)
        self.assertAlmostEqual(one / none, 2, delta=.15)

    # ---------------- 특성
    def test_moxie_boosts_attack_after_ko(self):
        b = self.battle([self.s("garchomp"), self.s("rillaboom")], self.foes())
        actor = b.teams[0][0]
        actor.mon = {**actor.mon, "ability": "Moxie"}
        target = b.teams[1][0]
        target.hp = 1
        before = actor.stages.get("atk", 0)  # 상대 위협으로 이미 -1 일 수 있다
        b._run_actions([(0, .5, 0, actor, {"kind": "move", "slot": 0, "move": "Earthquake", "target": None})],
                       interactive=False)
        self.assertEqual(target.hp, 0)
        self.assertEqual(actor.stages.get("atk", 0), before + 1)

    def test_battle_bond_boosts_three_stats_once(self):
        b = self.battle([self.s("garchomp"), self.s("rillaboom")], self.foes())
        actor = b.teams[0][0]
        actor.mon = {**actor.mon, "ability": "Battle Bond"}
        before = {k: actor.stages.get(k, 0) for k in ("atk", "spa", "spe")}
        for target in b.teams[1][:2]:
            target.hp = 1
            b._run_actions([(0, .5, 0, actor, {"kind": "move", "slot": 0, "move": "Earthquake", "target": None})],
                           interactive=False)
        self.assertEqual(actor.kos, 2)
        self.assertEqual({k: actor.stages.get(k, 0) for k in before}, {k: v + 1 for k, v in before.items()})

    def test_justified_raises_attack_when_hit_by_dark(self):
        b = self.battle([self.s("garchomp"), self.s("rillaboom")], self.foes())
        target = b.teams[0][0]
        target.mon = {**target.mon, "ability": "Justified"}
        before = target.stages.get("atk", 0)  # 상대 위협으로 이미 -1 일 수 있다
        b._on_hit(b.teams[1][3], target, "Sucker Punch", True)
        self.assertEqual(target.stages.get("atk", 0), before + 1)

    def mega(self, pid, name, **kw):
        form = self.e.find_mega(self.e.P[pid], name=name)
        return self.s(pid, mega=name, item=form["stone"], **kw)

    def test_special_order_raises_special_attack_on_mega_evolution(self):
        b = self.battle([self.mega("tatsugiri", "Mega Tatsugiri"), self.s("rillaboom")], self.foes())
        actor = b.teams[0][0]
        before = actor.stages.get("spa", 0)
        b._mega_turn()
        self.assertEqual(actor.mon["ability"], "Special Order")
        self.assertEqual(actor.stages.get("spa", 0), before + 1)
        self.assertTrue(actor.ability_revealed)

    def test_special_order_applies_again_on_reentry(self):
        b = self.battle([self.mega("tatsugiri", "Mega Tatsugiri"), self.s("rillaboom"), self.s("garchomp")],
                        self.foes())
        actor = b.teams[0][0]
        b._mega_turn()
        b._switch(0, 0, 2)
        self.assertEqual(actor.stages.get("spa", 0), 0)
        b._switch(0, 0, 0)
        self.assertEqual(actor.stages.get("spa", 0), 1)

    def hit_heatran(self, move, *, ally=False):
        """메가히드런이 move 에 맞은 뒤 오른 방어 단계."""
        b = self.battle([self.mega("heatran", "Mega Heatran"), self.s("rillaboom")], self.foes())
        target = b.teams[0][0]
        b._mega_turn()
        self.assertEqual(target.mon["ability"], "Water Compaction")
        target.hp = full = target.max_hp
        side, actor = (0, b.teams[0][1]) if ally else (1, b.teams[1][0])
        before = target.stages.get("def", 0)
        action = {"kind": "move", "slot": 1 if ally else 0, "move": move, "target": None if ally else 0}
        b._run_actions([(0, .5, side, actor, action)], interactive=False)
        self.assertTrue(0 < target.hp < full)
        return target.stages.get("def", 0) - before

    def test_water_compaction_raises_defense_only_when_hit_by_water(self):
        self.assertEqual(self.hit_heatran("Aqua Jet"), 2)
        self.assertEqual(self.hit_heatran("Close Combat"), 0)

    def test_water_compaction_triggers_from_ally_surf(self):
        self.assertEqual(self.hit_heatran("Surf", ally=True), 2)

    def mega_battle(self, pid, name, *, foes=None, **kw):
        """첫 자리가 이미 메가진화한 배틀."""
        b = self.battle([self.mega(pid, name, **kw), self.s("rillaboom"), self.s("garchomp")], foes or self.foes())
        b._mega_turn()
        return b, b.teams[0][0]

    def use(self, b, side, slot, move, target=0):
        actor = b.teams[side][b.active[side][slot]]
        b._run_actions([(0, .5, side, actor, {"kind": "move", "slot": slot, "move": move, "target": target})],
                       interactive=False)

    def without_ability(self, fighter):
        return {**fighter.mon, "ability": "Pressure"}

    def test_dragonize_turns_normal_moves_into_boosted_dragon_moves(self):
        b, actor = self.mega_battle("feraligatr", "Mega Feraligatr", moves=["Double-Edge", "Liquidation"])
        self.assertEqual(actor.mon["ability"], "Dragonize")
        self.assertEqual(b._move_type(actor, "Double-Edge"), "Dragon")
        self.assertEqual(b._move_type(actor, "Liquidation"), "Water")
        target = b.teams[1][0]
        boosted = b._damage(actor, target, "Double-Edge", False)[0]
        actor.mon = self.without_ability(actor)
        self.assertAlmostEqual(boosted / b._damage(actor, target, "Double-Edge", False)[0], 1.2 * 1.5, delta=.04)  # 자속 포함
        fairy = self.battle([self.mega("feraligatr", "Mega Feraligatr", moves=["Double-Edge"])],
                            [self.s("whimsicott", item=None)])
        fairy._mega_turn()
        self.assertEqual(fairy._damage(fairy.teams[0][0], fairy.teams[1][0], "Double-Edge", False)[0], 0)
        option = next(o for o in fairy._options(0, 0, fairy.teams[0][0]) if o.get("move") == "Double-Edge")
        self.assertEqual(option["eff"], 0)

    def test_fire_mane_boosts_only_fire_moves(self):
        b, actor = self.mega_battle("pyroar", "Mega Pyroar", moves=["Overheat", "Hyper Voice"])
        self.assertEqual(actor.mon["ability"], "Fire Mane")
        target = b.teams[1][0]
        fire, normal = (b._damage(actor, target, m, False)[0] for m in ("Overheat", "Hyper Voice"))
        actor.mon = self.without_ability(actor)
        self.assertAlmostEqual(fire / b._damage(actor, target, "Overheat", False)[0], 1.5, delta=.04)
        self.assertEqual(normal, b._damage(actor, target, "Hyper Voice", False)[0])

    def test_eelevate_floats_and_raises_highest_stat_on_knockout(self):
        b, actor = self.mega_battle("eelektross", "Mega Eelektross", moves=["Wild Charge", "Discharge"])
        self.assertEqual(actor.mon["ability"], "Eelevate")
        self.assertFalse(b._grounded(actor))
        self.assertEqual(b._damage(b.teams[1][0], actor, "Earthquake", False)[0], 0)
        digger = b.teams[1][1]
        digger.mon = {**digger.mon, "ability": "Mold Breaker"}
        self.assertGreater(b._damage(digger, actor, "Earthquake", False)[0], 0)
        actor.mon = {**actor.mon, "stats": {**actor.mon["stats"], "atk": 200, "spa": 199}}
        actor.stages.clear()
        actor.stages["spa"] = 6  # 랭크 변화는 '가장 높은 능력치' 계산에 넣지 않는다
        b.teams[1][0].hp = 1
        b.rng.random = lambda: 0.
        self.use(b, 0, 0, "Wild Charge")
        self.assertEqual(b.teams[1][0].hp, 0)
        self.assertEqual(actor.stages, {"spa": 6, "atk": 1})

    def test_shadow_tag_blocks_manual_switches_except_ghosts(self):
        b, _ = self.mega_battle("gengar", "Mega Gengar")
        foe = b.teams[1][0]
        switches = lambda f: [o for o in b._options(1, 0, f) if o["kind"] == "switch"]
        self.assertEqual(switches(foe), [])
        self.assertTrue(b._options(1, 0, foe))
        foe.mon = {**foe.mon, "types": ["Ghost"]}
        self.assertTrue(switches(foe))
        foe.mon = {**foe.mon, "types": ["Fire"], "ability": "Shadow Tag"}
        self.assertTrue(switches(foe))
        foe.mon = self.without_ability(foe)
        self.assertEqual(switches(foe), [])
        self.assertTrue([o for o in b._options(0, 1, b.teams[0][1]) if o["kind"] == "switch"])  # 아군은 자유롭다
        b._switch(0, 0, 2)
        self.assertTrue(switches(foe))

    def test_shadow_tag_does_not_stop_pivot_moves(self):
        b, _ = self.mega_battle("gengar", "Mega Gengar",
                                foes=[self.s("incineroar", moves=["Flare Blitz", "U-turn"], item=None), *self.foes()[1:]])
        b.rng.random = lambda: .5
        self.use(b, 1, 0, "U-turn", 1)
        self.assertNotEqual(b.active[1][0], 0)

    def test_berserk_triggers_once_when_crossing_half(self):
        b, target = self.mega_battle("drampa", "Mega Drampa")
        self.assertEqual(target.mon["ability"], "Berserk")
        target.stages.clear()
        b.rng.random = lambda: .5
        b.rng.uniform = lambda *_: .85
        self.use(b, 1, 0, "Fake Out")
        self.assertGreater(target.hp * 2, target.max_hp)
        self.assertEqual(target.stages.get("spa", 0), 0)
        target.hp = target.max_hp // 2 + 1
        self.use(b, 1, 1, "Fake Out")
        self.assertTrue(0 < target.hp * 2 <= target.max_hp)
        self.assertEqual(target.stages.get("spa", 0), 1)
        self.use(b, 1, 1, "Fake Out")
        self.assertTrue(target.hp)
        self.assertEqual(target.stages.get("spa", 0), 1)

    def test_innards_out_returns_the_final_damage(self):
        for ability, lost in (("Intimidate", 40), ("Magic Guard", 0)):
            b, target = self.mega_battle("victreebel", "Mega Victreebel")
            self.assertEqual(target.mon["ability"], "Innards Out")
            attacker = b.teams[1][0]
            attacker.mon = {**attacker.mon, "ability": ability, "item": None}
            target.hp = 40
            b.rng.random = lambda: .5
            before = attacker.hp
            self.use(b, 1, 0, "Fire Punch")
            self.assertEqual(target.hp, 0)
            self.assertEqual(before - attacker.hp, lost)

    def test_healer_cures_only_the_ally_half_the_time(self):
        for roll, cured in ((.49, True), (.51, False)):
            b, healer = self.mega_battle("audino", "Mega Audino")
            ally = b.teams[0][1]
            self.assertEqual(healer.mon["ability"], "Healer")
            healer.status = ally.status = "par"
            b.rng.random = lambda: roll
            b._end_turn()
            self.assertEqual(ally.status, "" if cured else "par")
            self.assertEqual(healer.status, "par")

    def test_battles_with_new_mega_abilities_finish(self):
        teams = [[("gengar", "Mega Gengar"), ("audino", "Mega Audino")], [("victreebel", "Mega Victreebel")],
                 [("drampa", "Mega Drampa")], [("eelektross", "Mega Eelektross")], [("feraligatr", "Mega Feraligatr")],
                 [("pyroar", "Mega Pyroar")]]
        for seed, team in enumerate(teams):
            for flip in (False, True):
                mine = [self.mega(*team[0]), self.s("rillaboom"), self.s("garchomp"), self.s("kingambit")]
                pair = (self.foes(), mine) if flip else (mine, self.foes())
                b = self.battle(*pair, seed=seed)
                while not b.winner:
                    b.advance()
                self.assertIn(b.winner, {"win", "loss", "draw"})

    def test_unnerve_blocks_berries(self):
        b = self.battle([self.s("garchomp", item="Lum Berry"), self.s("rillaboom")], self.foes())
        me = b.teams[0][0]
        self.assertFalse(b._unnerved(me))
        b.teams[1][0].mon = {**b.teams[1][0].mon, "ability": "Unnerve"}
        self.assertTrue(b._unnerved(me))
        b._inflict(me, "brn")
        self.assertEqual(me.status, "brn")  # 리샘열매를 먹지 못한다
        self.assertFalse(me.item_used)

    def test_single_status_berries_cure_only_their_status(self):
        b = self.battle([self.s("garchomp", item="Rawst Berry"), self.s("rillaboom", item="Pecha Berry")], self.foes())
        burned, poisoned = b.teams[0][0], b.teams[0][1]
        burned.mon = {**burned.mon, "ability": "Rough Skin"}
        b._inflict(burned, "brn")
        self.assertEqual(burned.status, "")
        self.assertTrue(burned.item_used)
        b._inflict(poisoned, "par")
        self.assertEqual(poisoned.status, "par")  # 복슝열매는 마비를 못 고친다
        self.assertFalse(poisoned.item_used)
        poisoned.status = ""
        b._inflict(poisoned, "tox")
        self.assertEqual(poisoned.status, "")  # 맹독은 고친다

    def test_trace_copies_a_foe_ability_on_entry(self):
        b = self.battle([self.s("garchomp"), self.s("rillaboom")], self.foes())
        me = b.teams[0][0]
        me.mon = {**me.mon, "ability": "Trace"}
        b._on_entry(0, me)
        foe_abilities = {f.mon["ability"] for _, f in b._present(1)}
        self.assertIn(me.mon["ability"], foe_abilities)


if __name__ == "__main__":
    unittest.main()


@unittest.skipUnless(collector.DATASET.is_file(), "requires the collected Champions dataset")
class DecemberBalanceMovesTest(unittest.TestCase):
    """12월 2일 밸런스 조정으로 새로 배우는 기술 중 모의전에 없던 것: 자기암시, 원더룸."""

    @classmethod
    def setUpClass(cls):
        cls.e = Engine(json.loads(collector.DATASET.read_text(encoding="utf-8")))

    s = SimRulesTest.s
    battle = SimRulesTest.battle
    foes = SimRulesTest.foes

    def test_psych_up_copies_target_stages(self):
        b = self.battle([self.s("alakazam", moves=["Psych Up", "Psychic"])],
                        [self.s("kingambit", moves=["Swords Dance", "Iron Head"])])
        me, foe = b.teams[0][0], b.teams[1][0]
        foe.stages = {"atk": 2, "spe": -1}
        me.stages = {"spa": -1}
        self.assertTrue(b._targeted(0, me, foe, "Psych Up"))
        self.assertEqual(me.stages, {"atk": 2, "spe": -1})
        self.assertFalse(b._targeted(0, me, foe, "Psych Up"))  # 이미 같으면 실패

    def test_wonder_room_swaps_defenses_for_five_turns(self):
        b = self.battle([self.s("umbreon", moves=["Wonder Room", "Foul Play"])],
                        [self.s("kingambit", moves=["Iron Head"])])
        umbreon, foe = b.teams[0][0], b.teams[1][0]
        before, _ = b._damage(foe, umbreon, "Iron Head", False)
        b._support(0, 0, umbreon, "Wonder Room", None)
        self.assertEqual(b.wonder_room, 5)
        after, _ = b._damage(foe, umbreon, "Iron Head", False)
        stats = umbreon.mon["stats"]
        self.assertEqual(after > before, stats["spd"] < stats["def"])  # 물리 기술이 특방으로 계산된다
        for _ in range(5):
            b._end_turn()
        self.assertEqual(b.wonder_room, 0)

    def test_new_moves_are_supported_and_battles_finish(self):
        self.assertTrue(simulation.move_supported(self.e, "Psych Up"))
        self.assertTrue(simulation.move_supported(self.e, "Wonder Room"))
        mine = [self.s("umbreon", moves=["Wonder Room", "Foul Play", "Protect", "Moonlight"]),
                self.s("alakazam", moves=["Psych Up", "Psychic", "Protect", "Dazzling Gleam"])]
        b = self.battle(mine, self.foes(), seed=3)
        for _ in range(80):
            if b.winner:
                break
            b.advance()
        self.assertTrue(b.winner)
