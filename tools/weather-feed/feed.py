#!/usr/bin/env python3
"""A stand-in for the Open-Meteo forecast API, fed from files in data/.

Answers GET /v1/forecast the way Open-Meteo does for the two fields the app reads, so the
weather adapter can call one kind of URL in both modes. Standard library only.

Two sources, chosen per request with source=recorded or source=synthetic (the default is
WEATHER_SOURCE, "recorded"):

  recorded   one real week of hourly humidity and temperature in five cities, downloaded from
             Open-Meteo's historical archive (data/weather). The week is played as the week
             of Monday 2026-12-07 and repeats every week, so any date has a reading.
  synthetic  the made-up series in data/weather-replay.csv, on its own dates.

  /v1/forecast?latitude=40.26&longitude=-76.80&hourly=relative_humidity_2m,temperature_2m
               &start_date=2026-12-04&end_date=2026-12-11&timezone=UTC
  /v1/forecast?latitude=40.26&longitude=-76.80&current=relative_humidity_2m,temperature_2m
               &timezone=UTC&asof=2026-12-11T08:00

"asof" is ours, not Open-Meteo's: it is the moment the app treats as now. The reply for
"current" is the last point at or before it.
"""
import csv
import json
import os
import sys
from datetime import date, datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

CSV_PATH = os.environ.get("WEATHER_CSV", "/data/weather-replay.csv")
WEATHER_DIR = os.environ.get("WEATHER_DIR", "/data/weather")
DEFAULT_SOURCE = os.environ.get("WEATHER_SOURCE", "recorded")
PORT = int(os.environ.get("PORT", "8080"))

# the recorded week (it starts on a Monday) plays as the week starting on this Monday
ANCHOR = datetime.strptime(os.environ.get("RECORDED_ANCHOR", "2026-12-07"), "%Y-%m-%d")
WEEK_HOURS = 7 * 24

# The CSV carries a location id, not coordinates. These are the coordinates of that
# warehouse in the contest data (locations.csv). Open-Meteo snaps a position to its own
# grid, so a match within 0.05 degrees is close enough here too.
SITES = {"LOC-WARE-001": (40.264070, -76.795410)}
NEAR = 0.05

# the recorded source has its own sites, read from data/weather/locations.csv
RECORDED_SITES = {}

FIELDS = {"relative_humidity_2m": "relativeHumidity", "temperature_2m": "temperatureC"}
UNITS = {"relative_humidity_2m": "%", "temperature_2m": "°C"}


def load(path):
    """{location id: [(datetime, humidity, temperature), ...]} sorted by time."""
    series = {}
    with open(path, newline="", encoding="utf-8-sig") as handle:
        for row in csv.DictReader(handle):
            when = datetime.strptime(row["time"], "%Y-%m-%d %H:%M:%S")
            series.setdefault(row["locationId"], []).append(
                (when, int(row["relativeHumidity"]), float(row["temperatureC"])))
    for points in series.values():
        points.sort()
    return series


def load_recorded(directory):
    """({location id: [(hour in the week, humidity, temperature), ...]}, sites) of the recorded
    week. Hour 0 is the first hour of the recording; the file has exactly one week per site."""
    sites = {}
    with open(os.path.join(directory, "locations.csv"), newline="", encoding="utf-8-sig") as handle:
        for row in csv.DictReader(handle):
            sites[row["locationId"]] = (float(row["siteLatitude"]), float(row["siteLongitude"]))
    series = {}
    start = None
    with open(os.path.join(directory, "recorded-week.csv"), newline="", encoding="utf-8-sig") as handle:
        for row in csv.DictReader(handle):
            when = datetime.strptime(row["time"], "%Y-%m-%d %H:%M:%S")
            start = when if start is None or when < start else start
            series.setdefault(row["locationId"], []).append((when, int(row["relativeHumidity"]), float(row["temperatureC"])))
    played = {}
    for name, points in series.items():
        points.sort()
        if len(points) != WEEK_HOURS:
            raise ValueError("%s has %d hours, the recording must be exactly one week" % (name, len(points)))
        played[name] = [(index, p[1], p[2]) for index, p in enumerate(points)]
    return played, sites


def recorded_point(points, when):
    """The recorded hour that plays at this moment: the week repeats from the anchor Monday."""
    hours = int((when - ANCHOR).total_seconds() // 3600)
    return points[hours % WEEK_HOURS]


def recorded_hours(points, first, last):
    """[(moment, humidity, temperature)] for every hour from first to last day inclusive."""
    moment = datetime(first.year, first.month, first.day)
    end = datetime(last.year, last.month, last.day, 23)
    chosen = []
    while moment <= end:
        point = recorded_point(points, moment)
        chosen.append((moment, point[1], point[2]))
        moment += timedelta(hours=1)
    return chosen


def site_for(latitude, longitude, sites=None):
    for name, (lat, lon) in (SITES if sites is None else sites).items():
        if abs(lat - latitude) <= NEAR and abs(lon - longitude) <= NEAR:
            return name
    return None


def iso(when):
    return when.strftime("%Y-%m-%dT%H:%M")


def pick(point, names):
    return {name: (point[1] if name == "relative_humidity_2m" else point[2]) for name in names}


def forecast(series, query):
    """Returns (status, body) for one /v1/forecast query."""
    def one(key):
        return query.get(key, [""])[0]

    try:
        latitude, longitude = float(one("latitude")), float(one("longitude"))
    except ValueError:
        return 400, {"error": True, "reason": "latitude and longitude are needed"}
    source = one("source") or DEFAULT_SOURCE
    if source not in ("recorded", "synthetic"):
        return 400, {"error": True, "reason": "source is recorded or synthetic"}
    recorded = source == "recorded"
    site = site_for(latitude, longitude, RECORDED_SITES if recorded else None)
    available = Handler.recorded if recorded else series
    if site is None or site not in available:
        return 400, {"error": True, "reason": "no %s data for %s, %s" % (source, latitude, longitude)}
    points = available[site]
    body = {"latitude": latitude, "longitude": longitude, "timezone": "UTC", "utc_offset_seconds": 0}

    hourly = [n for n in one("hourly").split(",") if n]
    current = [n for n in one("current").split(",") if n]
    for name in hourly + current:
        if name not in FIELDS:
            return 400, {"error": True, "reason": "unknown variable " + name}
    if not hourly and not current:
        return 400, {"error": True, "reason": "ask for hourly or current"}

    if hourly:
        try:
            first = date.fromisoformat(one("start_date")) if one("start_date") else points[0][0].date()
            last = date.fromisoformat(one("end_date")) if one("end_date") else points[-1][0].date()
        except ValueError:
            return 400, {"error": True, "reason": "start_date and end_date are YYYY-MM-DD"}
        chosen = recorded_hours(points, first, last) if recorded else [p for p in points if first <= p[0].date() <= last]
        body["hourly_units"] = dict({"time": "iso8601"}, **{n: UNITS[n] for n in hourly})
        body["hourly"] = dict({"time": [iso(p[0]) for p in chosen]},
                              **{n: [pick(p, [n])[n] for p in chosen] for n in hourly})

    if current:
        try:
            now = datetime.strptime(one("asof"), "%Y-%m-%dT%H:%M")
        except ValueError:
            return 400, {"error": True, "reason": "asof is YYYY-MM-DDTHH:MM"}
        # the synthetic series has a first and a last day; before it starts there is nothing to
        # report, so no "current" block. The recorded week repeats, so it always has a reading
        if recorded:
            hour = now.replace(minute=0)
            point = (hour,) + recorded_point(points, hour)[1:]
        else:
            before = [p for p in points if p[0] <= now]
            point = before[-1] if before else None
        if point:
            body["current_units"] = dict({"time": "iso8601", "interval": "seconds"}, **{n: UNITS[n] for n in current})
            body["current"] = dict({"time": iso(point[0]), "interval": 3600}, **pick(point, current))
    return 200, body


class Handler(BaseHTTPRequestHandler):
    series = {}
    recorded = {}

    def reply(self, status, body):
        raw = json.dumps(body).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/health":
            self.reply(200, {"status": "ok", "locations": sorted(self.series), "points": sum(map(len, self.series.values())),
                             "defaultSource": DEFAULT_SOURCE, "recordedLocations": sorted(self.recorded)})
        elif url.path == "/v1/forecast":
            self.reply(*forecast(self.series, parse_qs(url.query)))
        else:
            self.reply(404, {"error": True, "reason": "not found"})

    def log_message(self, fmt, *args):
        sys.stderr.write("%s\n" % (fmt % args))


def main():
    Handler.series = load(CSV_PATH)
    Handler.recorded, sites = load_recorded(WEATHER_DIR)
    RECORDED_SITES.update(sites)
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    print("weather feed on port %d, %d points from %s" % (PORT, sum(map(len, Handler.series.values())), CSV_PATH), flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
