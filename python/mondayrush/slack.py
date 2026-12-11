"""One plain sentence from the delivery slack table.

The slack of a supplier is the number of days its open deliveries can run late before the
number of packable baskets drops. The table comes from MondayRush.Slack; this turns it into
the line Sam reads, for example "Ribbon & Box Packaging can run 6 days late before any basket
fails; Prairie Crunch Snacks has 0 days."
"""


def days_word(count):
    return "%d day%s" % (count, "" if count == 1 else "s")


def one_part(row):
    name = row["name"]
    slack = int(row["slackDays"])
    if row.get("slackAtLeast"):
        return "%s can run %s or more late without losing a basket" % (name, days_word(slack))
    if slack == 0:
        return "%s has 0 days" % name
    return "%s can run %s late before any basket fails" % (name, days_word(slack))


def summarize(rows):
    """Most room first, then by name. An empty table has nothing to say."""
    if not rows:
        return "No supplier has open deliveries to delay."
    ordered = sorted(rows, key=lambda row: (-int(row["slackDays"]), row["name"]))
    return "; ".join(one_part(row) for row in ordered) + "."
