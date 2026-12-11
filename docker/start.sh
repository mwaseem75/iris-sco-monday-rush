#!/bin/bash
# Run by iris-main right after IRIS is up, on every start. Safe to run twice, takes seconds.
# The image already holds the data, the app and its setup. This only does what depends on
# the other containers or on the moment of starting.
cd /opt/monday-rush
say() { echo "[monday-rush start] $1"; }

feed="" mock=""
if [ "${EMBED_FEEDS:-0}" = 1 ]; then
    # one-container demo: the two stand-ins run here instead of in their own containers
    say "Starting the weather feed and the WhatsApp stand-in inside this container"
    PORT=8081 WEATHER_CSV=/opt/monday-rush/weather-replay.csv WEATHER_DIR=/opt/monday-rush/weather nohup python3 -u feed/feed.py >/tmp/feed.log 2>&1 &
    PORT=8080 SAM_NUMBER=000000000001 PHONE_NUMBER_ID=000000000000000 ACCESS_TOKEN=mock-access-token \
        APP_SECRET=mock-app-secret WEBHOOK_URL=http://localhost:52773/monday-rush-whatsapp/webhook \
        nohup python3 -u mock/mock.py >/tmp/mock.log 2>&1 &
    feed=localhost:8081 mock=localhost:8080
    for _ in $(seq 1 30); do curl -fsS -o /dev/null http://localhost:8081/health 2>/dev/null && break; sleep 1; done
fi

out=$(printf '%s\n' "set sc=##class(MondayRush.Setup).Start(\"$feed\",\"$mock\")" 'write !,"START=",$select($system.Status.IsOK(sc):"OK",1:$system.Status.GetErrorText(sc)),!' halt | iris session IRIS -U SC)
echo "$out" | grep 'START=' || true
touch /tmp/monday-rush-ready
say "ready"
