"""Glue between the ObjectScript classes and lead_times: text in, JSON text out.

ObjectScript hands over the days late of one supplier's deliveries as "0,0,3,5" and gets the
summary back as JSON, so no Python objects cross the boundary.
"""
import json

from . import lead_times


def summary_json(name, days_text):
    days = [int(item) for item in days_text.split(",") if item.strip()]
    return json.dumps(lead_times.summarize(name, days))


def median_lead_days(days_text):
    """Median of "3,5,8," in whole days, half a day going up; "" for an empty list."""
    days = [int(item) for item in days_text.split(",") if item.strip()]
    median = lead_times.median_whole_days(days)
    return "" if median is None else str(median)


def slack_summary(rows_text):
    """The slack table as JSON text in, one sentence out."""
    from . import slack
    return slack.summarize(json.loads(rows_text))
