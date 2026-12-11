"""How late is a supplier, and how much should Sam trust the delivery date?

Input is the number of days each delivery arrived after the date that was requested: 0 for a
delivery that was on time, 3 for one that came three days late. Standard library only.

Terms used below:
  late share   the share of deliveries that came after the requested date.
  median       the middle value of the days late, counting only the late deliveries.
  p90          the value that nine in ten late deliveries stay below ("in a bad week").
  spread       the interquartile range of the late deliveries: p75 minus p25.
  reliability  a score from 0 (never trust it) to 100 (always on time), see reliability_score.

Percentiles use straight line interpolation between the two nearest values, the same rule as
statistics.quantiles(method="inclusive"), written out so that the result for a short list can
be checked by hand.
"""
import math
import statistics

# a delay longer than this does not make the score any worse
SCORE_DAYS_CAP = 14


def late_days(days):
    """The days of the deliveries that were late, as ints, in order. Zero and negative mean on time."""
    return sorted(int(d) for d in days if int(d) > 0)


def percentile(values, share):
    """The value below which `share` (0 to 1) of the sorted values lie; None for an empty list."""
    values = sorted(values)
    if not values:
        return None
    position = (len(values) - 1) * share
    low = math.floor(position)
    high = math.ceil(position)
    return values[low] + (values[high] - values[low]) * (position - low)


def median_days_late(days):
    """Median days late over the late deliveries; None when nothing was late."""
    late = late_days(days)
    return statistics.median(late) if late else None


def p90_days_late(days):
    """90th percentile of the days late over the late deliveries; None when nothing was late."""
    return percentile(late_days(days), 0.9)


def spread_days_late(days):
    """Interquartile range of the days late; None when nothing was late, 0 for a single late delivery."""
    late = late_days(days)
    if not late:
        return None
    return percentile(late, 0.75) - percentile(late, 0.25)


def late_share(days):
    """Late deliveries divided by all deliveries, 0 to 1; None for an empty list."""
    days = list(days)
    if not days:
        return None
    return len(late_days(days)) / len(days)


def reliability_score(days):
    """0 to 100, a whole number; None for an empty list.

    penalty = late share * (1 + p90 / 14), where p90 counts at most 14 days. Late often and
    badly: the penalty is large. Late seldom, or only by a day: it is small. The score is
    100 * (1 - penalty), and a penalty above 1 gives 0.

    Examples: always on time gives 100. Late 40% of the time with a p90 of 5 days gives
    1 - 0.4 * (1 + 5/14) = 46. Late every time with a p90 of 14 days or more gives 0.
    """
    days = list(days)
    if not days:
        return None
    share = late_share(days)
    if share == 0:
        return 100
    worst = min(p90_days_late(days), SCORE_DAYS_CAP)
    penalty = min(1.0, share * (1 + worst / SCORE_DAYS_CAP))
    return round_half_up(100 * (1 - penalty))


def round_half_up(value):
    """Whole number, halves going up. Python's round() sends 4.5 to 4, which reads wrong here."""
    return int(math.floor(value + 0.5))


def median_whole_days(days):
    """Median of a list of whole days, rounded half up; None for an empty list."""
    days = [int(d) for d in days]
    return round_half_up(statistics.median(days)) if days else None


def explain(name, days):
    """One plain sentence about the supplier, for a person who has to decide whether to call."""
    days = list(days)
    if not days:
        return "%s has no deliveries on record, so there is nothing to judge it by." % name
    share = late_share(days)
    if share == 0:
        return "%s was on time for all %d deliveries." % (name, len(days))
    typical = round_half_up(median_days_late(days))
    bad = round_half_up(p90_days_late(days))
    return "%s is late %d%% of the time; plan on %d extra day%s, %d in a bad week." % (
        name, round_half_up(100 * share), typical, "" if typical == 1 else "s", bad)


def _two(value):
    return None if value is None else round(value, 2)


def summarize(name, days):
    """Everything above for one supplier, as plain values ready to be put in JSON."""
    days = list(days)
    return {
        "deliveries": len(days),
        "lateDeliveries": len(late_days(days)),
        "latePct": None if not days else round(100 * late_share(days), 1),
        "medianDaysLate": _two(median_days_late(days)),
        "p90DaysLate": _two(p90_days_late(days)),
        "spreadDaysLate": _two(spread_days_late(days)),
        "reliability": reliability_score(days),
        "explanation": explain(name, days),
    }
