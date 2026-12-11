"""Checks the feed against the shipped series: python -m unittest in this folder."""
import os
import unittest
from urllib.parse import parse_qs

import feed

CSV = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "data", "weather-replay.csv")
WEATHER_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "data", "weather")
SERIES = feed.load(CSV)
feed.Handler.recorded, _sites = feed.load_recorded(WEATHER_DIR)
feed.RECORDED_SITES.update(_sites)
BASE = "latitude=40.26407&longitude=-76.79541&timezone=UTC"


def ask(extra):
    """the made-up series, which these first tests were written for"""
    return feed.forecast(SERIES, parse_qs(BASE + "&source=synthetic&" + extra))


def ask_recorded(extra, base=BASE):
    return feed.forecast(SERIES, parse_qs(base + "&source=recorded&" + extra))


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


class RecordedTest(unittest.TestCase):
    def test_the_recorded_week_plays_as_the_week_of_the_anchor(self):
        # Tuesday 8 December is the recorded Tuesday 17 November, 08:00: 92 percent in Harrisburg
        status, body = ask_recorded("current=relative_humidity_2m,temperature_2m&asof=2026-12-08T08:00")
        self.assertEqual(status, 200)
        self.assertEqual(body["current"]["relative_humidity_2m"], 92)
        self.assertEqual(body["current"]["time"], "2026-12-08T08:00")

    def test_default_friday_is_calm(self):
        status, body = ask_recorded("current=relative_humidity_2m&asof=2026-12-11T08:00")
        self.assertEqual(body["current"]["relative_humidity_2m"], 70)

    def test_the_week_repeats_before_and_after(self):
        for day in ("2026-11-24", "2026-12-15", "2027-01-26"):
            status, body = ask_recorded("current=relative_humidity_2m&asof=%sT08:00" % day)
            self.assertEqual(body["current"]["relative_humidity_2m"], 92, day)

    def test_hourly_has_every_hour_and_matches_current(self):
        status, body = ask_recorded("hourly=relative_humidity_2m,temperature_2m&start_date=2026-12-04&end_date=2026-12-11")
        self.assertEqual(len(body["hourly"]["time"]), 8 * 24)
        index = body["hourly"]["time"].index("2026-12-08T08:00")
        self.assertEqual(body["hourly"]["relative_humidity_2m"][index], 92)

    def test_other_cities_answer_at_their_own_sites(self):
        # the Pittsburgh site in the contest data
        status, body = ask_recorded("current=temperature_2m&asof=2026-12-08T08:00", "latitude=40.440625&longitude=-79.995886&timezone=UTC")
        self.assertEqual(status, 200)

    def test_unknown_source_is_an_error(self):
        status, body = feed.forecast(SERIES, parse_qs(BASE + "&source=made-up&current=relative_humidity_2m&asof=2026-12-11T08:00"))
        self.assertEqual(status, 400)


if __name__ == "__main__":
    unittest.main()
