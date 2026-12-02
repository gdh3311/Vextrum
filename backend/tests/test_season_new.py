import unittest
from unittest.mock import patch

from app import live_rules, main, official_news, season_new


class HeldItemListTest(unittest.TestCase):
    def test_parses_official_item_page(self):
        page = "<div class=\"grid\">" + "".join(f"<p>・Item {i}</p>" for i in range(25)) + "<p>・King&#8217;s Rock</p></div>"
        with patch.object(official_news, "_read", return_value=page.replace("&#8217;", "’")):
            items = official_news._held_items("https://example/item.html")
        self.assertEqual(len(items), 26)
        self.assertEqual(items[-1], "King's Rock")

    def test_expired_empty_item_page_is_an_error(self):
        with patch.object(official_news, "_read", return_value='<div class="grid"></div>'):
            with self.assertRaises(ValueError):
                official_news._held_items("https://example/item.html")


class SeasonNewReportTest(unittest.TestCase):
    def test_report_lists_newcomers_with_styles_sets_and_item_uses(self):
        e = main.engine()
        report = season_new.report(e, "Doubles")
        if report is None or not report["pokemon"]:
            self.skipTest("no active regulation with new Pokémon in the cached notices")
        for mon in report["pokemon"]:
            self.assertIn(mon["style"], {"물리 어태커", "특수 어태커", "양면 어태커", "서포터", "탱커"})
            self.assertTrue(mon["set"]["moves"])
            self.assertIn(mon["set"]["basis"], {"랭킹 초반 채용", "예상 (능력치·기술표 기준)"})
        for item in report["items"]:
            self.assertTrue(item["use"], item["name"])
            self.assertFalse(item["users"] and item["fits"])  # 쓰는 포켓몬이 있으면 예상 대신 실제


class ItemRulesTest(unittest.TestCase):
    def test_official_items_are_added_and_new_ones_marked(self):
        regulation = {"kind": "regulation", "url": "u", "regulation": "M-T",
                      "start": "2026-01-01T00:00:00+00:00", "end": "2099-01-01T00:00:00+00:00",
                      "rules": {"megaPerBattle": 1, "itemClause": True, "items": ["Old Item", "Cheri Berry"]}}
        dataset = {"pokemon": {}, "moves": {}, "items": {"Old Item": {"ko": "옛도구"}}, "dataVersion": "t-items"}
        live_rules._provisional_cache.clear()
        with patch.object(live_rules, "_item_baseline", return_value={"Old Item"}), \
                patch.object(live_rules.provisional, "ready", return_value=True):
            profile, _ = live_rules.compile_rules(dataset, [regulation])
        self.assertEqual(profile["newItems"], ["Cheri Berry"])
        self.assertIn("Cheri Berry", profile["itemKo"])
        live_rules._provisional_cache.clear()
