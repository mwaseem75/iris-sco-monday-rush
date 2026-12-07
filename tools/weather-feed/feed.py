#!/usr/bin/env python3
"""A stand-in for the Open-Meteo forecast API, fed from data/weather-replay.csv.

Answers GET /v1/forecast the way Open-Meteo does for the two fields the app reads, so the
weather adapter can call one kind of URL in both modes. Standard library only.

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
from datetime import date, datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

CSV_PATH = os.environ.get("WEATHER_CSV", "/data/weather-replay.csv")
PORT = int(os.environ.get("PORT", "8080"))

# The CSV carries a location id, not coordinates. These are the coordinates of that
# warehouse in the contest data (locations.csv). Open-Meteo snaps a position to its own
# grid, so a match within 0.05 degrees is close enough here too.
SITES = {"LOC-WARE-001": (40.264070, -76.795410)}
NEAR = 0.05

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


def site_for(latitude, longitude):
    for name, (lat, lon) in SITES.items():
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
    site = site_for(latitude, longitude)
    if site is None or site not in series:
        return 400, {"error": True, "reason": "no replay data for %s, %s" % (latitude, longitude)}
    points = series[site]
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
        chosen = [p for p in points if first <= p[0].date() <= last]
        body["hourly_units"] = dict({"time": "iso8601"}, **{n: UNITS[n] for n in hourly})
        body["hourly"] = dict({"time": [iso(p[0]) for p in chosen]},
                              **{n: [pick(p, [n])[n] for p in chosen] for n in hourly})

    if current:
        try:
            now = datetime.strptime(one("asof"), "%Y-%m-%dT%H:%M")
        except ValueError:
            return 400, {"error": True, "reason": "asof is YYYY-MM-DDTHH:MM"}
        before = [p for p in points if p[0] <= now]
        # before the series starts there is nothing to report, so no "current" block
        if before:
            point = before[-1]
            body["current_units"] = dict({"time": "iso8601", "interval": "seconds"}, **{n: UNITS[n] for n in current})
            body["current"] = dict({"time": iso(point[0]), "interval": 3600}, **pick(point, current))
    return 200, body


class Handler(BaseHTTPRequestHandler):
    series = {}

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
            self.reply(200, {"status": "ok", "locations": sorted(self.series), "points": sum(map(len, self.series.values()))})
        elif url.path == "/v1/forecast":
            self.reply(*forecast(self.series, parse_qs(url.query)))
        else:
            self.reply(404, {"error": True, "reason": "not found"})

    def log_message(self, fmt, *args):
        sys.stderr.write("%s\n" % (fmt % args))


def main():
    Handler.series = load(CSV_PATH)
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    print("weather feed on port %d, %d points from %s" % (PORT, sum(map(len, Handler.series.values())), CSV_PATH), flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
