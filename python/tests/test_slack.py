import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from mondayrush import bridge, slack  # noqa: E402


def row(name, days, at_least=False):
    return {"name": name, "slackDays": days, "slackAtLeast": at_least}


class Summary(unittest.TestCase):
    def test_empty(self):
        self.assertEqual(slack.summarize([]), "No supplier has open deliveries to delay.")

    def test_example_from_the_page(self):
        text = slack.summarize([row("Prairie Crunch Snacks", 0), row("Ribbon & Box Packaging", 6)])
        self.assertEqual(text, "Ribbon & Box Packaging can run 6 days late before any basket fails; "
                               "Prairie Crunch Snacks has 0 days.")

    def test_one_day_is_singular(self):
        self.assertEqual(slack.summarize([row("A", 1)]), "A can run 1 day late before any basket fails.")

    def test_ties_go_by_name(self):
        text = slack.summarize([row("Zed", 3), row("Alpha", 3)])
        self.assertTrue(text.startswith("Alpha"))

    def test_limit_reached(self):
        text = slack.summarize([row("A", 14, True)])
        self.assertEqual(text, "A can run 14 days or more late without losing a basket.")

    def test_all_zero(self):
        self.assertEqual(slack.summarize([row("A", 0), row("B", 0)]), "A has 0 days; B has 0 days.")

    def test_bridge_takes_json(self):
        self.assertEqual(bridge.slack_summary('[{"name": "A", "slackDays": 2}]'),
                         "A can run 2 days late before any basket fails.")


if __name__ == "__main__":
    unittest.main()
