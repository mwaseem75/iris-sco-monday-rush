#!/usr/bin/env bash
# checks the Monday page and every call it makes: status 200 and the fields the page reads
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

PYTHON=$(find_python)
failures=0
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

report() {
    if [ "$1" = 0 ]; then printf 'ok    %s  (%s)\n' "$2" "$3"; else printf 'FAIL  %s  (%s)\n' "$2" "$3"; failures=$((failures + 1)); fi
}

# prints "status content-type", body goes to $work/body
fetch() {
    curl -sS -m 120 -u "$SCO_USER:$SCO_PASSWORD" -o "$work/body" -w '%{http_code} %{content_type}' "$BASE_URL/monday-rush/$1"
}

for entry in "|text/html|Monday Rush" "web/app.css|text/css|prefers-color-scheme" "web/app.js|javascript|kpis/summary" "web/selfcheck.js|javascript|selfcheck.json" "selfcheck|text/html|selfcheck.js" "api-docs|text/html|swagger-ui-bundle.js" "web/api-docs.js|javascript|openapi.yaml" "web/swagger-ui/swagger-ui-bundle.js|javascript|SwaggerUIBundle" "web/swagger-ui/swagger-ui.css|text/css|swagger-ui" "openapi.yaml|yaml|openapi: 3.0" "web/app.js|javascript|placeHold" "web/app.js|javascript|releaseHold" "web/app.js|javascript|runWhatIf" "web/app.css|text/css|.banner" "|text/html|hold-banner" "|text/html|hold-text" "|text/html|hold-list" "|text/html|hold-release-all" "|text/html|id=\"slack\"" "|text/html|id=\"whatif\"" "|text/html|whatif-result" "|text/html|slack-summary" "|text/html|id=\"expiring\"" "|text/html|hold-form" "|text/html|id=\"tour-start\"" "|text/html|id=\"print-sheet-button\"" "|text/html|id=\"print-sheet\"" "|text/html|id=\"mark-reviewed\"" "|text/html|changes-body" "web/app.js|javascript|TOUR_STEPS" "web/app.js|javascript|tour=1" "|text/html|id=\"orders\"" "|text/html|orders-filters" "|text/html|orders-note" "web/app.js|javascript|loadOrders" "web/app.js|javascript|noteVerdictChanges" "web/app.css|text/css|#orders-scroll" "web/app.js|javascript|writeSheet" "web/app.js|javascript|showChanges" "web/app.css|text/css|@media print" "web/app.css|text/css|tour-card"; do
    IFS='|' read -r path kind text <<<"$entry"
    answer=$(fetch "$path" || true)
    if [[ $answer == "200 "*"$kind"* ]] && grep -q "$text" "$work/body"; then ok=0; else ok=1; fi
    report $ok "GET /monday-rush/$path" "${answer%% *}"
done

# a browser only shows its login box when the 401 carries a challenge, and IRIS' own web server
# sends none, so the image adds it (docker/httpd-local.conf)
head=$(curl -sS -m 30 -D - -o /dev/null "$BASE_URL/monday-rush/" | tr -d '\r')
if grep -q '^HTTP/[0-9.]* 401' <<<"$head" && grep -qi '^www-authenticate: Basic' <<<"$head"; then ok=0; else ok=1; fi
report $ok "GET /monday-rush/ without a login asks for one" "401 and a Basic challenge"

# name.name walks objects, name[] takes the first row of a list. prints what is missing
cat >"$work/fields.py" <<'EOF'
import json, sys

with open(sys.argv[1], encoding='utf-8') as source:
    data = json.load(source)
missing = []
for wanted in sys.argv[2].split():
    value = data
    for part in wanted.split('.'):
        name = part[:-2] if part.endswith('[]') else part
        if not isinstance(value, dict) or name not in value:
            missing.append(wanted)
            break
        value = value[name]
        if part.endswith('[]'):
            if not value:
                missing.append(wanted)
                break
            value = value[0]
print(' '.join(missing))
EOF

check() {
    local answer missing
    answer=$(fetch "$1" || true)
    missing=$("$PYTHON" -I "$work/fields.py" "$work/body" "$2" 2>/dev/null | tr -d '\r') || missing="not JSON"
    if [[ $answer == "200 "* ]] && [ -z "$missing" ]; then
        report 0 "GET $1" 200
    else
        report 1 "GET $1" "${answer%% *} ${missing:+missing $missing}"
    fi
}

check settings "asOf minDays mode"
check selfcheck.json "status passed failed seconds limitSeconds checks[].name checks[].result checks[].detail"
check readiness "asOf minDays mode totals.buildablePct totals.buildableBaskets totals.plannedBaskets totals.shortfallBaskets totals.revenueAtRisk supplierLatenessEffect.difference baskets[].name baskets[].planned baskets[].buildable baskets[].buildablePct baskets[].revenueAtRisk baskets[].limitingParts suppliers[].supplierId suppliers[].delayUsedDays suppliers[].reliability suppliers[].p90DaysLate suppliers[].explanation suppliers[].overdueShipments suppliers[].revenueLostIfNeverArrive parts[].part parts[].name parts[].humidityRisk"
check kpis/summary "minDays lateSalesOrders.count lateSalesOrders.pct lateSalesOrders.totalOrders lateSalesOrders.deliveredLate lateSalesOrders.openOverdue expiry.expiring.pct expiry.expired.pct expiry.expired.quantity suppliers.list[].supplierId suppliers.list[].onTimeVsRequested.pct suppliers.list[].lateVsRequested.pct suppliers.list[].lateVsCommitted.pct revenue.byProduct[].name revenue.byProduct[].revenue revenue.byProduct[].pctOfLargest kpiStatus[].label kpiStatus[].pct kpiStatus[].status kpiStatus[].watchingThreshold kpiStatus[].warningThreshold"
check actions "decisionOrder hidden actions[].explain.why actions[].explain.lines actions[].explain.facts.moneyAtStake actions[].explain.facts.daysUntil actions[].id actions[].title actions[].why actions[].severity actions[].suggestedOwner actions[].dueDate actions[].moneyAtStake actions[].decision.state actions[].decideBy actions[].decideByText"
first_action=$("$PYTHON" -I -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["actions"][0]["id"])' "$work/body" | tr -d '\r')
check weather/latest "mode baseMode stormLocation thresholds.warning thresholds.critical readings[].locationId readings[].relativeHumidity readings[].readingTime readings[].source readings[].level readings[].issueOpen replaySource attribution"
check whatsapp/status "mode samNumber messages received.ignored received.badSignature"
check whatsapp/check "mode modeNote summary checks[].name checks[].ok checks[].fix"
check slack "asOf maxDays today.planned today.packable weakest summary suppliers[].supplierId suppliers[].name suppliers[].openDeliveries suppliers[].slackDays suppliers[].slackAtLeast suppliers[].zeroSlack suppliers[].basketsLostByDay suppliers[].weakest"
check changes "hasSnapshot"
check decisions "decisions count"
check holds "count holds impact.basketsChange impact.revenueNewlyAtRisk impact.firstFailingBasket impact.ordersChanged"
check "orders?limit=5" "summary.orders summary.verdicts.SHIPS_NOW.orders summary.verdicts.SHIPS_WHEN.orders summary.verdicts.BLOCKED.orders summary.alreadyLate.stillShip.orders summary.missPromise.orders summary.topBlockedParts matching rows[].orderId rows[].customer rows[].product rows[].promiseDate rows[].verdict rows[].shipDate rows[].limitingPart rows[].alreadyLate"
check "lots/expiring?limit=8" "asOf lots[].uid lots[].part lots[].partName lots[].quantity lots[].expirationDate lots[].daysToExpiry lots[].held"
check "lots/next?item=PART004" "why lot.uid lot.locationId lot.quantity lot.expirationDate skipped[].uid skipped[].reason skipped[].quantity skipped[].expirationDate"

# the page posts JSON. anything else must be turned away before it changes something
for path in settings reviewed holds weather/mode weather/storm whatsapp/settings whatsapp/briefing whatsapp/alerts decisions/undo "actions/$first_action/decision"; do
    code=$(curl -sS -m 60 -u "$SCO_USER:$SCO_PASSWORD" -o /dev/null -w '%{http_code}' -H 'Content-Type: text/plain' \
        -d '{"reset":true}' "$BASE_URL/monday-rush/$path" || true)
    if [ "$code" = 400 ]; then ok=0; else ok=1; fi
    report $ok "POST $path without the JSON content type is refused" "$code"
done

if [ "$failures" -gt 0 ]; then
    echo "SCREEN TEST FAILED: $failures"
    exit 1
fi
echo "SCREEN TEST PASSED"
