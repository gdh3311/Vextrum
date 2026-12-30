import json
import shutil
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest import mock

from app import tournaments
from app.main import engine

NOW = datetime(2026, 12, 3, tzinfo=timezone.utc)


def _set(pid, name, item=None):
    return {"id": pid, "name": name, "item": item, "ability": None, "nature": "Adamant",
            "attacks": ["Protect", "Fake Out"], "tera": None}


TEAM_A = [_set("rillaboom", "Rillaboom", "Assault Vest"), _set("incineroar", "Incineroar"),
          _set("charizard", "Charizard", "Charizardite Y"), _set("garchomp", "Garchomp"),
          _set("floette-eternal", "Eternal Flower Floette"), _set("sneasler", "Sneasler")]
TEAM_B = [_set("incineroar", "Incineroar"), _set("garchomp", "Garchomp"), _set("kingambit", "Kingambit"),
          _set("sneasler", "Sneasler"), _set("whimsicott", "Whimsicott"), _set("basculegion", "Basculegion")]

LISTING = [
    {"game": "VGC", "name": "Big Cup Reg M-D", "date": "2026-11-30T18:00:00.000Z", "format": "M-C", "id": "aaa",
     "players": 120},
    {"game": "VGC", "name": "Small cup", "date": "2026-11-30T18:00:00.000Z", "format": "M-C", "id": "bbb",
     "players": 12},
    {"game": "VGC", "name": "Scarlet Violet Reg I", "date": "2026-11-30T18:00:00.000Z", "format": "SVI",
     "id": "ccc", "players": 90},
    {"game": "VGC", "name": "Still running", "date": "2026-12-02T23:00:00.000Z", "format": "M-C", "id": "ddd",
     "players": 90},
    {"game": "VGC", "name": "Weekly", "date": "2026-11-20T18:00:00.000Z", "format": "M-C", "id": "eee",
     "players": 60},
]
STANDINGS = [
    {"name": "Alice", "country": "KR", "placing": 1, "record": {"wins": 8, "losses": 1}, "decklist": TEAM_A},
    {"name": "Bob", "country": "JP", "placing": 2, "record": {"wins": 7, "losses": 2}, "decklist": TEAM_B},
    {"name": "Hidden", "placing": 3, "record": {}, "decklist": None},
]


class TournamentTest(unittest.TestCase):
    def setUp(self):
        self.dir = Path(tempfile.mkdtemp())
        self.patches = [mock.patch.object(tournaments, "CACHE_DIR", self.dir),
                        mock.patch.object(tournaments, "INDEX", self.dir / "index.json")]
        for p in self.patches:
            p.start()
        self.calls = []

    def tearDown(self):
        for p in self.patches:
            p.stop()
        shutil.rmtree(self.dir, ignore_errors=True)

    def fetch(self, url):
        self.calls.append(url)
        return LISTING if url.endswith("limit=500") else STANDINGS

    def test_regulation_from_name_then_format(self):
        self.assertEqual(tournaments.regulation({"name": "Alpensee Tour (Reg M-D) #86", "format": "M-C"}), "M-D")
        self.assertEqual(tournaments.regulation({"name": "ApexVGC REG MD TOUR-1", "format": "CUSTOM"}), "M-D")
        self.assertEqual(tournaments.regulation({"name": "Weekly", "format": "M-C"}), "M-C")
        self.assertIsNone(tournaments.regulation({"name": "Runback Reg I", "format": "SVI"}))

    def test_stale_listed_format_follows_official_regulation_period(self):
        """Limitless 형식이 M-C 로 남아 있어도 M-D 기간에 열린 대회는 M-D (이름에 적힌 레귤레이션이 우선)."""
        periods = [(datetime(2026, 9, 9, 2, tzinfo=timezone.utc), "M-C"),
                   (datetime(2026, 12, 2, 2, tzinfo=timezone.utc), "M-D")]
        reg = lambda name, date: tournaments.effective_regulation(  # noqa: E731
            {"name": name, "date": date, "regulation": "M-C"}, periods)
        self.assertEqual(reg("ValkrixVGC Champions League #13", "2026-12-13T18:00:00.000Z"), "M-D")
        self.assertEqual(reg("Weekly", "2026-11-20T18:00:00.000Z"), "M-C")
        self.assertEqual(reg("Late Reg M-C cup", "2026-12-13T18:00:00.000Z"), "M-C")
        self.assertEqual(tournaments.effective_regulation({"name": "x", "date": "2026-12-13", "regulation": "M-C"}, []),
                         "M-C")  # 공지가 없으면 저장된 값

    def test_dates_normalized_at_official_boundary(self):
        notices = [{"kind": "regulation", "regulation": "M-D", "start": start}
                   for start in ("invalid", "2026-12-02T02:00:00", "2026-12-02T02:00:00Z")]
        with mock.patch("app.official_news.notices", return_value=notices):
            for date, expected in [("2026-12-13", "M-D"), ("2026-12-02T02:00:00", "M-D"),
                                   ("2026-12-02T10:59:59+09:00", "M-C"), ("2026-12-02T11:00:00+09:00", "M-D"),
                                   (None, "M-C"), ("bad", "M-C")]:
                with self.subTest(date=date):
                    event = {"date": date, "regulation": "M-C"}
                    self.assertEqual(tournaments.effective_regulation(event), expected)

    def test_refresh_skips_bad_dates_and_sorts_by_instant(self):
        dates = [None, "bad", "2026-11-30", "2026-11-30T01:00:00+09:00"]
        listing = [dict(LISTING[0], id=str(i), date=d) for i, d in enumerate(dates)]
        fetch = lambda url: listing if url.endswith("limit=500") else STANDINGS
        self.assertEqual(tournaments.refresh(NOW, fetch=fetch, pause=0), 2)
        self.assertEqual([t["id"] for t in tournaments.cached()], ["2", "3"])

    def test_refresh_repairs_cached_date_without_refetching_standings(self):
        tournaments.refresh(NOW, fetch=self.fetch, pause=0)
        path = self.dir / "aaa.json"
        original = json.loads(path.read_text(encoding="utf-8"))
        path.write_text(json.dumps(dict(original, date=None)), encoding="utf-8")
        self.calls.clear()
        self.assertEqual(tournaments.refresh(NOW, fetch=self.fetch, pause=0), 0)
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(json.loads(path.read_text(encoding="utf-8")), original)

    def test_invalid_cache_timestamp_triggers_refresh(self):
        for stamp, expected in [("bad", True), ("2026-12-02T23:00:00", False)]:
            with mock.patch.object(tournaments, "last_checked", return_value=stamp):
                self.assertEqual(tournaments.stale(NOW), expected)

    def test_report_marks_pokemon_stronger_in_tournaments_than_on_ladder(self):
        e = engine()
        ids = sorted(e.P, key=lambda pid: e.P[pid]["ranks"].get("Current", {}).get("Doubles") or 999)
        top, deep = ids[0], ids[60]  # 랭크 1위와 랭크 60위 근처
        usage = [{"id": top, "count": 9}, {"id": deep, "count": 5}, {"id": ids[1], "count": 2}]
        sleepers = tournaments._ladder_gap(e, usage, "Doubles")
        self.assertEqual([r["id"] for r in sleepers], [deep])
        self.assertEqual((usage[1]["tourRank"], usage[1]["sleeper"]), (2, True))
        self.assertFalse(usage[0]["sleeper"])

    def test_refresh_keeps_finished_big_champions_events_once(self):
        self.assertEqual(tournaments.refresh(NOW, fetch=self.fetch, pause=0), 2)
        ids = {t["id"] for t in tournaments.cached()}
        self.assertEqual(ids, {"aaa", "eee"})
        aaa = next(t for t in tournaments.cached() if t["id"] == "aaa")
        self.assertEqual(aaa["regulation"], "M-D")
        self.assertEqual([x["placing"] for x in aaa["teams"]], [1, 2])  # 팀 비공개는 뺀다
        # 다시 갱신해도 받은 대회는 다시 받지 않는다
        self.calls.clear()
        self.assertEqual(tournaments.refresh(NOW, fetch=self.fetch, pause=0), 0)
        self.assertEqual(len(self.calls), 1)

    def test_report_maps_members_megas_usage_and_filter(self):
        tournaments.refresh(NOW, fetch=self.fetch, pause=0)
        e = engine()
        r = tournaments.report(e, "Doubles")
        self.assertEqual(r["regulations"], ["M-D", "M-C"])
        self.assertEqual(r["regulation"], "M-D")
        team = r["events"][0]["teams"][0]
        self.assertTrue(all(m["id"] for m in team["members"]))
        zard = next(m for m in team["members"] if m["id"] == "charizard")
        self.assertEqual(zard["mega"], "Mega Charizard Y")
        usage = {u["id"]: u for u in r["usage"]}
        self.assertEqual(usage["incineroar"]["count"], 2)
        self.assertEqual(usage["incineroar"]["pct"], 100.0)
        self.assertEqual(usage["rillaboom"]["wins"], 1)
        only = tournaments.report(e, "Doubles", "M-D", pokemon="kingambit")
        self.assertEqual([x["player"] for t in only["events"] for x in t["teams"]], ["Bob"])
        self.assertEqual(tournaments.report(e, "Singles")["events"], [])

    def test_archetypes_group_teams_sharing_four_core_pokemon(self):
        def member(pid, ability=None, moves=(), mega=None):
            return {"id": pid, "name": pid, "ko": pid, "sprite": pid, "types": [], "ability": ability,
                    "megaAbility": "Drought" if mega else None, "mega": mega,
                    "moves": [{"name": m} for m in moves]}

        sun = ["incineroar", "garchomp", "rillaboom", "whimsicott"]
        view = [{"id": "e1", "name": "Cup", "date": "2026-11-30", "players": 64, "teams": [
            {"player": "A", "placing": 1, "members": [member("charizard", mega="Mega Charizard Y")]
             + [member(p, moves=["Tailwind"] if p == "whimsicott" else []) for p in sun] + [member("sneasler")]},
            {"player": "B", "placing": 3, "members": [member("charizard", mega="Mega Charizard Y")]
             + [member(p, moves=["Tailwind"] if p == "whimsicott" else []) for p in sun] + [member("kingambit")]},
            {"player": "C", "placing": 2, "members": [member(p, moves=["Trick Room"] if p == "hatterene" else [])
                                                      for p in ["hatterene", "torkoal", "ursaluna", "amoonguss",
                                                                "indeedee", "farigiraf"]]},
        ]}]
        groups = tournaments.archetypes(view)
        self.assertEqual([g["count"] for g in groups], [2, 1])
        sun_group = groups[0]
        self.assertEqual(sun_group["wins"], 1)
        self.assertEqual(sun_group["best"], 1)
        self.assertEqual({m["id"] for m in sun_group["core"]}, set(sun) | {"charizard"})
        self.assertEqual({m["id"] for m in sun_group["flex"]}, {"sneasler", "kingambit"})
        self.assertEqual(set(sun_group["tags"]), {"쾌청", "순풍"})
        self.assertEqual([t["player"] for t in sun_group["teams"]], ["A", "B"])
        self.assertEqual(groups[1]["tags"], ["트릭룸"])


def _event_body(eid, reg, teams, date="2026-11-30T18:00:00.000Z"):
    return {"id": eid, "name": f"Cup {eid}", "date": date, "players": 100, "regulation": reg,
            "teams": [{"placing": i + 1, "player": f"P{eid}{i}", "team": [
                {"id": m["id"], "name": m["name"], "item": m["item"], "ability": m["ability"], "nature": m["nature"],
                 "moves": m["attacks"]} for m in team]} for i, team in enumerate(teams)]}


class TournamentPoolTest(unittest.TestCase):
    def setUp(self):
        self.e = engine()
        self.dir = Path(tempfile.mkdtemp())
        self.patches = [mock.patch.object(tournaments, "SIM_FILE", self.dir / "sim.json"),
                        mock.patch.object(tournaments, "FINALS_FILE", self.dir / "finals.json"),
                        mock.patch.object(tournaments, "current_regulation", lambda now=None: "M-D")]
        for p in self.patches:
            p.start()

    def tearDown(self):
        for p in self.patches:
            p.stop()
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_full_set_normalizes_names_and_replaces_unsupported_parts(self):
        base = self.e.default_set("gengar", "Doubles")
        raw = {"item": "Eject Button", "ability": "Cursed Body", "nature": "Bogus",
               "moves": ["hyper voice", "Perish Song", " Shadow Ball"]}
        s, changed = tournaments.full_set(self.e, "Doubles", raw, "gengar")
        self.assertEqual(s["moves"][:2], ["Hyper Voice", "Shadow Ball"])
        self.assertNotIn("Perish Song", s["moves"])
        self.assertEqual(len(s["moves"]), 4)
        self.assertEqual(s["item"], base["item"])
        self.assertIn(s["ability"], self.e.P["gengar"]["abilities"])  # 다른 특성이 없으면 그대로 둔다
        self.assertEqual(s["nature"], base["nature"])
        self.assertEqual(s["points"], base["points"])
        self.assertGreaterEqual(changed, 3)

    def test_pool_adds_previous_regulation_when_current_is_thin_and_dedupes(self):
        events = [_event_body("new", "M-D", [TEAM_B]),
                  _event_body("old", "M-C", [TEAM_A, TEAM_B], date="2026-11-20T18:00:00.000Z")]
        tour = tournaments.pool(self.e, "Doubles", events=events)
        self.assertEqual(tour["regulations"], ["M-D", "M-C"])
        self.assertEqual(len(tour["teams"]), 2)  # TEAM_B 는 두 번 나왔지만 한 팀
        b = next(t for t in tour["teams"] if t["player"] == "Pnew0")
        self.assertEqual((b["weight"], b["appearances"], b["regulation"]), (1.0, 2, "M-D"))
        a = next(t for t in tour["teams"] if t["player"] == "Pold0")
        self.assertEqual(a["weight"], tournaments.PREVIOUS_WEIGHT)
        zard = next(s for s in a["sets"] if s["id"] == "charizard")
        self.assertEqual(zard["mega"], "Mega Charizard Y")
        self.assertEqual(tournaments.pool(self.e, "Singles", events=events)["teams"], [])

    def test_pairs_reward_cores_seen_together(self):
        def team(ids, reg="M-D"):
            return {"sets": [{"id": pid} for pid in ids], "weight": 1., "regulation": reg}

        core = ["incineroar", "rillaboom"]
        tour = {"current": "M-D", "teams": [team(core + ["garchomp"]), team(core + ["kingambit"]),
                                            team(core + ["sneasler"]), team(["garchomp", "kingambit"])]}
        bonus = {(a, b): v for a, b, v in tournaments.pairs(self.e, tour)}
        self.assertIn(("incineroar", "rillaboom"), bonus)
        self.assertNotIn(("garchomp", "kingambit"), bonus)  # 두 번 미만
        older = {**tour, "teams": [{**t, "regulation": "M-C"} for t in tour["teams"]]}
        weaker = dict(((a, b), v) for a, b, v in tournaments.pairs(self.e, older))
        self.assertLess(weaker[("incineroar", "rillaboom")], bonus[("incineroar", "rillaboom")])

    def test_simulate_runs_each_team_once_and_ranks_by_lower_bound(self):
        events = [_event_body("new", "M-D", [TEAM_A, TEAM_B])]
        tour = tournaments.pool(self.e, "Doubles", events=events)
        calls = []

        def compare(teams):
            calls.append(len(teams))
            return [{"win": 20 if any(s["id"] == "kingambit" for s in t) else 8, "loss": 4, "draw": 0}
                    for t in teams]

        versus = lambda teams: [{"win": 10, "loss": 10, "draw": 0} for _ in teams]  # noqa: E731
        tournaments.simulate(self.e, "Doubles", tour, compare=compare, versus=versus)
        self.assertEqual(calls, [2])
        tournaments.simulate(self.e, "Doubles", tour, compare=compare, versus=versus)
        self.assertEqual(calls, [2])  # 저장된 결과를 다시 쓴다
        with mock.patch.object(tournaments, "pool", lambda e, fmt, now=None, events=None: tour):
            rows = tournaments.ranked(self.e, "Doubles", tour)
            self.assertEqual(rows[0]["player"], "Pnew1")  # 킹갬빗 팀이 더 많이 이겼다
            self.assertEqual(rows[0]["sim"]["metaRuns"], 24)
            self.assertEqual(rows[0]["sim"]["fieldRuns"], 20)
            report = tournaments.sim_report(self.e, "Doubles")
        self.assertEqual((report["status"], report["done"], report["total"]), ("done", 2, 2))
        self.assertEqual(len(report["teams"][0]["members"]), 6)

    def test_finals_league_plays_every_pair_once_and_names_a_clear_winner(self):
        third = [{**m, "item": None} for m in TEAM_B[:5]] + [_set("rillaboom", "Rillaboom")]
        events = [_event_body("new", "M-D", [TEAM_A, TEAM_B, third])]
        tour = tournaments.pool(self.e, "Doubles", events=events)
        self.assertEqual(len(tour["teams"]), 3)
        tournaments.simulate(self.e, "Doubles", tour,
                             compare=lambda teams: [{"win": 12, "loss": 12, "draw": 0} for _ in teams],
                             versus=lambda teams: [{"win": 10, "loss": 10, "draw": 0} for _ in teams])
        names = {t["key"]: t["player"] for t in tour["teams"]}
        strong = next(k for k, v in names.items() if v == "Pnew0")
        played = []

        def h2h(todo, games, seed):
            played.extend(todo)
            return [{"win": 18, "loss": 2, "draw": 0} if a == strong else
                    {"win": 2, "loss": 18, "draw": 0} if b == strong else {"win": 10, "loss": 10, "draw": 0}
                    for a, b in todo]

        meta = lambda teams, runs, seed: [{"win": runs // 2, "loss": runs // 2, "draw": 0} for _ in teams]  # noqa: E731
        with mock.patch.object(tournaments, "pool", lambda e, fmt, now=None, events=None: tour):
            self.assertTrue(tournaments.finals_pending(self.e, "Doubles", tour))
            stored = tournaments.finals(self.e, "Doubles", tour, h2h=h2h, compare=meta)
            self.assertEqual(len(played), 3)  # 3팀이면 3쌍
            tournaments.finals(self.e, "Doubles", tour, h2h=h2h, compare=meta)
            self.assertEqual(len(played), 3)  # 끝난 대전은 다시 돌리지 않는다
            self.assertFalse(tournaments.finals_pending(self.e, "Doubles", tour))
            table = tournaments.finals_table(stored)
            top = table["standings"][0]
            self.assertEqual(top["key"], strong)
            self.assertEqual(top["h2h"], .9)
            self.assertEqual(top["series"], {"won": 2, "drawn": 0, "lost": 0})
            self.assertEqual(top["runs"], 40 + 96)
            self.assertEqual(table["verdict"], "clear")
            report = tournaments.sim_report(self.e, "Doubles")
        self.assertEqual(report["finals"]["standings"][0]["player"], "Pnew0")
        self.assertEqual(report["finals"]["verdict"], "clear")

    def test_close_finals_go_to_playoff_rounds_among_contenders(self):
        events = [_event_body("new", "M-D", [TEAM_A, TEAM_B])]
        tour = tournaments.pool(self.e, "Doubles", events=events)
        even = lambda teams: [{"win": 12, "loss": 12, "draw": 0} for _ in teams]  # noqa: E731
        tournaments.simulate(self.e, "Doubles", tour, compare=even,
                             versus=lambda teams: [{"win": 10, "loss": 10, "draw": 0} for _ in teams])
        seeds = []

        def h2h(todo, games, seed):  # 첫 판은 접전, 연장전에서는 한 팀이 계속 이긴다
            seeds.append(seed)
            return [{"win": 11, "loss": 9, "draw": 0} if seed == tournaments.FINAL_SEED else
                    {"win": 17, "loss": 3, "draw": 0} for _ in todo]

        meta = lambda teams, runs, seed: [{"win": runs // 2, "loss": runs // 2, "draw": 0} for _ in teams]  # noqa: E731
        with mock.patch.object(tournaments, "pool", lambda e, fmt, now=None, events=None: tour):
            stored = tournaments.finals(self.e, "Doubles", tour, h2h=h2h, compare=meta)
        table = tournaments.finals_table(stored)
        rounds = stored["playoff"]["rounds"]
        self.assertGreaterEqual(rounds, 1)
        self.assertLessEqual(rounds, tournaments.PLAYOFF_ROUNDS)
        self.assertEqual(len(set(seeds)), len(seeds))  # 라운드마다 새 난수
        self.assertEqual(table["verdict"], "clear")
        self.assertEqual(table["standings"][0]["h2hRuns"], 20 + 20 * rounds)

    def test_tie_after_playoffs_is_broken_by_head_to_head(self):
        base = {"teams": ["a", "b", "c"], "complete": True,
                "playoff": {"rounds": tournaments.PLAYOFF_ROUNDS, "contenders": ["a", "b"]},
                "meta": {"a": {"win": 330, "loss": 54, "draw": 0}, "b": {"win": 296, "loss": 88, "draw": 0},
                         "c": {"win": 40, "loss": 56, "draw": 0}}}
        lopsided = {**base, "pairs": {"a|b": {"win": 53, "loss": 87, "draw": 0}, "a|c": {"win": 14, "loss": 6, "draw": 0},
                                      "b|c": {"win": 10, "loss": 10, "draw": 0}}}
        table = tournaments.finals_table(lopsided)
        self.assertEqual(table["verdict"], "tiebreak")
        self.assertEqual(table["standings"][0]["key"], "b")  # 종합은 a 가 조금 앞서도 맞대결은 b
        self.assertEqual((table["tiebreak"]["win"], table["tiebreak"]["loss"]), (87, 53))
        even = {**base, "meta": {**base["meta"], "a": {"win": 300, "loss": 84, "draw": 0}},
                "pairs": {"a|b": {"win": 70, "loss": 70, "draw": 0}, "a|c": {"win": 10, "loss": 10, "draw": 0},
                          "b|c": {"win": 10, "loss": 10, "draw": 0}}}
        self.assertEqual(tournaments.finals_table(even)["verdict"], "tied")

    def test_close_finals_are_not_called_clear(self):
        stored = {"teams": ["a", "b"], "complete": True, "pairs": {"a|b": {"win": 11, "loss": 9, "draw": 0}},
                  "meta": {"a": {"win": 50, "loss": 46, "draw": 0}, "b": {"win": 49, "loss": 47, "draw": 0}}}
        table = tournaments.finals_table(stored)
        self.assertEqual(table["standings"][0]["key"], "a")
        self.assertEqual(table["verdict"], "close")


if __name__ == "__main__":
    unittest.main()
