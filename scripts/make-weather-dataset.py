#!/usr/bin/env python3
"""Writes data/weather-replay.csv, the made-up warehouse weather used by replay mode.

    python scripts/make-weather-dataset.py              rewrite the committed file
    python scripts/make-weather-dataset.py out.csv      write somewhere else

Standard library only. The same seed gives the same bytes on every machine.
"""
import math
import random
import sys
from datetime import date, datetime, timedelta
from pathlib import Path

SEED = 20261211
LOCATION = "LOC-WARE-001"
FIRST_DAY = date(2026, 12, 4)
LAST_DAY = date(2027, 1, 31)
# the contest snapshot day keeps the plain curve, so the page reads 61% at 08:00
SNAPSHOT_DAY = date(2026, 12, 11)

# percent. normal days must stay under the 75% warning level
HUMIDITY_MEAN = 53
HUMIDITY_SWING = 11
HUMIDITY_PEAK_HOUR = 5
HUMIDITY_SHIFT = (-1, 7)  # lowest and highest daily shift

# tenths of a degree C, coldest at 03:00
TEMP_MEAN = 12
TEMP_SWING = 40
TEMP_COLD_HOUR = 3
TEMP_SHIFT = (-22, 16)

# the wet spell: climbs from the first time, holds, then dries out again
WET_MEAN = 92
WET_SWING = 3
WET_RISE = datetime(2026, 12, 16, 6)
WET_FALL = datetime(2026, 12, 18, 12)
RAMP_HOURS = 6

# cosine of each hour in thousandths. whole numbers from here on, so rounding
# cannot differ between maths libraries
WAVE = [round(1000 * math.cos(2 * math.pi * hour / 24)) for hour in range(24)]


def rounded(top, bottom):
    """top / bottom to the nearest whole number, halves going up."""
    return (2 * top + bottom) // (2 * bottom)


def daily_shift(rng, low, high):
    # random() is the one call Python promises to keep stable between versions
    return low + int(rng.random() * (high - low + 1))


def wetness(moment):
    """0 on a normal hour up to RAMP_HOURS in the thick of the wet spell."""
    hours_in = int((moment - WET_RISE).total_seconds() // 3600)
    hours_out = int((moment - WET_FALL).total_seconds() // 3600)
    return max(0, min(RAMP_HOURS, hours_in) - max(0, min(RAMP_HOURS, hours_out)))


def rows():
    rng = random.Random(SEED)
    day = FIRST_DAY
    while day <= LAST_DAY:
        # drawn for every day, the snapshot day too, so one rule never moves the others
        humidity_shift = daily_shift(rng, *HUMIDITY_SHIFT)
        temp_shift = daily_shift(rng, *TEMP_SHIFT)
        if day == SNAPSHOT_DAY:
            humidity_shift = 0
        for hour in range(24):
            moment = datetime(day.year, day.month, day.day, hour)
            damp = WAVE[(hour - HUMIDITY_PEAK_HOUR) % 24]
            normal = rounded((HUMIDITY_MEAN + humidity_shift) * 1000 + HUMIDITY_SWING * damp, 1000)
            wet = rounded(WET_MEAN * 1000 + WET_SWING * damp, 1000)
            share = wetness(moment)
            humidity = rounded(normal * (RAMP_HOURS - share) + wet * share, RAMP_HOURS)
            cold = WAVE[(hour - TEMP_COLD_HOUR) % 24]
            tenths = rounded((TEMP_MEAN + temp_shift) * 1000 - TEMP_SWING * cold, 1000)
            yield "%s,%s,%d,%.1f" % (LOCATION, moment.strftime("%Y-%m-%d %H:%M:%S"), humidity, tenths / 10)
        day += timedelta(days=1)


def main():
    default = Path(__file__).resolve().parent.parent / "data" / "weather-replay.csv"
    target = Path(sys.argv[1]) if len(sys.argv) > 1 else default
    lines = ["locationId,time,relativeHumidity,temperatureC"] + list(rows())
    # bytes, so Windows does not turn the line ends into CRLF
    target.write_bytes(("\n".join(lines) + "\n").encode("ascii"))
    print("wrote %d readings to %s" % (len(lines) - 1, target))


if __name__ == "__main__":
    main()
