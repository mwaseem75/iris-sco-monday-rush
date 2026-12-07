#!/bin/sh
# metadata lives in a SQLite file inside the container, so this is all safe to repeat
set -e
superset db upgrade
superset fab create-admin --username "$SCO_USER" --password "$SCO_PASSWORD" \
    --firstname Sam --lastname Warehouse --email sam@example.invalid || true
superset init
exec /usr/bin/run-server.sh
