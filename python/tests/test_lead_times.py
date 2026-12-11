import json
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from mondayrush import bridge, lead_times as lt  # noqa: E402


class Percentiles(unittest.TestCase):
    def test_empty(self):
        self.assertIsNone(lt.percentile([], 0.5))

    def test_one_value(self):
        self.assertEqual(lt.percentile([7], 0.9), 7)

    def test_interpolates(self):
        self.assertEqual(lt.percentile([1, 2, 3, 4], 0.5), 2.5)
        self.assertEqual(lt.percentile([1, 2, 3, 4, 5], 0.9), 4.6)

    def test_matches_statistics_inclusive(self):
        import statistics
        data = [1, 2, 2, 3, 5, 8, 9]
        cuts = statistics.quantiles(data, n=4, method="inclusive")
        self.assertAlmostEqual(lt.percentile(data, 0.25), cuts[0])
        self.assertAlmostEqual(lt.percentile(data, 0.75), cuts[2])


class Statistics(unittest.TestCase):
    def test_empty_list(self):
        for fn in (lt.median_days_late, lt.p90_days_late, lt.spread_days_late, lt.late_share, lt.reliability_score):
            self.assertIsNone(fn([]), fn.__name__)

    def test_never_late(self):
        days = [0, 0, 0]
        self.assertIsNone(lt.median_days_late(days))
        self.assertIsNone(lt.p90_days_late(days))
        self.assertEqual(lt.late_share(days), 0)
        self.assertEqual(lt.reliability_score(days), 100)

    def test_early_counts_as_on_time(self):
        self.assertEqual(lt.late_days([-2, 0, 3]), [3])

    def test_one_late_delivery(self):
        days = [4]
        self.assertEqual(lt.median_days_late(days), 4)
        self.assertEqual(lt.p90_days_late(days), 4)
        self.assertEqual(lt.spread_days_late(days), 0)
        self.assertEqual(lt.late_share(days), 1)

    def test_ties(self):
        days = [0, 2, 2, 2, 2, 5]
        self.assertEqual(lt.median_days_late(days), 2)
        self.assertEqual(lt.spread_days_late(days), 0)
        self.assertAlmostEqual(lt.p90_days_late(days), 3.8)

    def test_even_count_median_is_a_half(self):
        self.assertEqual(lt.median_days_late([1, 2]), 1.5)

    def test_input_order_does_not_matter(self):
        self.assertEqual(lt.p90_days_late([9, 0, 1, 5, 2]), lt.p90_days_late([0, 1, 2, 5, 9]))

    def test_spread(self):
        self.assertEqual(lt.spread_days_late([1, 2, 3, 4, 5]), 2)


class Reliability(unittest.TestCase):
    def test_worked_example(self):
        days = [0] * 6 + [5] * 4
        self.assertEqual(lt.reliability_score(days), 46)

    def test_always_late_and_long(self):
        self.assertEqual(lt.reliability_score([20, 20, 20]), 0)

    def test_stays_between_0_and_100(self):
        for days in ([0], [1], [30], [0, 1, 40], [3] * 50):
            self.assertTrue(0 <= lt.reliability_score(days) <= 100, days)

    def test_later_means_lower(self):
        self.assertGreater(lt.reliability_score([0, 0, 0, 1]), lt.reliability_score([0, 0, 0, 9]))
        self.assertGreater(lt.reliability_score([0, 0, 0, 1]), lt.reliability_score([0, 1, 1, 1]))


class Words(unittest.TestCase):
    def test_late_supplier(self):
        text = lt.explain("Prairie Crunch Snacks", [0] * 6 + [2, 2, 3, 5])
        self.assertEqual(text, "Prairie Crunch Snacks is late 40% of the time; plan on 3 extra days, 4 in a bad week.")

    def test_single_day(self):
        self.assertIn("plan on 1 extra day,", lt.explain("X", [0, 1]))

    def test_on_time_supplier(self):
        self.assertEqual(lt.explain("Ribbon", [0, 0]), "Ribbon was on time for all 2 deliveries.")

    def test_no_deliveries(self):
        self.assertIn("no deliveries", lt.explain("New Co", []))

    def test_half_goes_up(self):
        self.assertEqual(lt.round_half_up(4.5), 5)
        self.assertEqual(lt.round_half_up(2.4), 2)


class Bridge(unittest.TestCase):
    def test_round_trip(self):
        out = json.loads(bridge.summary_json("A", "0,0,3,5,"))
        self.assertEqual(out["deliveries"], 4)
        self.assertEqual(out["lateDeliveries"], 2)
        self.assertEqual(out["medianDaysLate"], 4)
        self.assertIn("late 50% of the time", out["explanation"])

    def test_median_lead_days(self):
        self.assertEqual(bridge.median_lead_days("9,2,5,"), "5")
        self.assertEqual(bridge.median_lead_days("4,5,"), "5")
        self.assertEqual(bridge.median_lead_days("3,3,8,8,"), "6")
        self.assertEqual(bridge.median_lead_days(""), "")

    def test_empty_text(self):
        out = json.loads(bridge.summary_json("A", ""))
        self.assertEqual(out["deliveries"], 0)
        self.assertIsNone(out["reliability"])


if __name__ == "__main__":
    unittest.main()
