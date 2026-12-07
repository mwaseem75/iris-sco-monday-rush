"""Checks the feed against the shipped series: python -m unittest in this folder."""
import os
import unittest
from urllib.parse import parse_qs

import feed

CSV = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "data", "weather-replay.csv")
SERIES = feed.load(CSV)
BASE = "latitude=40.26407&longitude=-76.79541&timezone=UTC"


def ask(extra):
    return feed.forecast(SERIES, parse_qs(BASE + "&" + extra))


class FeedTest(unittest.TestCase):
    def test_current_on_the_two_dates_the_app_uses(self):
        for day, humidity in (("2026-12-11", 61), ("2026-12-17", 94)):
            status, body = ask("current=relative_humidity_2m,temperature_2m&asof=%sT08:00" % day)
            self.assertEqual(status, 200)
            self.assertEqual(body["current"]["time"], day + "T08:00")
            self.assertEqual(body["current"]["relative_humidity_2m"], humidity)

    def test_current_takes_the_last_point_at_or_before(self):
        status, body = ask("current=relative_humidity_2m&asof=2026-12-11T08:40")
        self.assertEqual(body["current"]["time"], "2026-12-11T08:00")

    def test_nothing_before_the_series_starts(self):
        status, body = ask("current=relative_humidity_2m&asof=2026-12-03T23:00")
        self.assertEqual(status, 200)
        self.assertNotIn("current", body)

    def test_hourly_covers_whole_days(self):
        status, body = ask("hourly=relative_humidity_2m,temperature_2m&start_date=2026-12-04&end_date=2026-12-11")
        self.assertEqual(status, 200)
        self.assertEqual(len(body["hourly"]["time"]), 8 * 24)
        self.assertEqual(body["hourly"]["time"][0], "2026-12-04T00:00")
        self.assertEqual(len(body["hourly"]["temperature_2m"]), 8 * 24)

    def test_unknown_place_and_variable_are_errors(self):
        status, body = feed.forecast(SERIES, parse_qs("latitude=1&longitude=2&current=temperature_2m&asof=2026-12-11T08:00"))
        self.assertEqual((status, body["error"]), (400, True))
        status, body = ask("hourly=wind_speed_10m")
        self.assertEqual(status, 400)


if __name__ == "__main__":
    unittest.main()
