# source me: . "$(dirname "$0")/common.sh"

set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# same order as docker compose: environment first, then .env, then the default
WEB_PORT=${SCO_WEB_PORT:-}
if [ -z "$WEB_PORT" ] && [ -f "$ROOT/.env" ]; then
    WEB_PORT=$(sed -n 's/^[[:space:]]*SCO_WEB_PORT[[:space:]]*=[[:space:]]*\([0-9]*\).*/\1/p' "$ROOT/.env" | tail -n 1)
fi
BASE_URL=${MR_BASE_URL:-http://localhost:${WEB_PORT:-52773}}
BI_PORT_SET=${BI_PORT:-}
if [ -z "$BI_PORT_SET" ] && [ -f "$ROOT/.env" ]; then
    BI_PORT_SET=$(sed -n 's/^[[:space:]]*BI_PORT[[:space:]]*=[[:space:]]*\([0-9]*\).*/\1/p' "$ROOT/.env" | tail -n 1)
fi
BI_URL=http://localhost:${BI_PORT_SET:-8088}
MOCK_PORT_SET=${WHATSAPP_MOCK_PORT:-}
if [ -z "$MOCK_PORT_SET" ] && [ -f "$ROOT/.env" ]; then
    MOCK_PORT_SET=$(sed -n 's/^[[:space:]]*WHATSAPP_MOCK_PORT[[:space:]]*=[[:space:]]*\([0-9]*\).*/\1/p' "$ROOT/.env" | tail -n 1)
fi
MOCK_URL=http://localhost:${MOCK_PORT_SET:-8089}
# local development defaults only
SCO_USER=${SCO_USER:-superuser}
SCO_PASSWORD=${SCO_PASSWORD:-SYS}

# The 17 contest CSV files are not in this repo. The installer downloads them from the contest
# setup repository at one fixed commit and checks each file against scripts/dataset.sha256.
# DATASET_DIR points at a folder that already holds the files (offline use).
DATASET_COMMIT=90f15b90705043aab2cd79092db925acc3604a62
DATASET_URL=${DATASET_URL:-https://raw.githubusercontent.com/isc-chlangle/sc-developer-contest-setup/$DATASET_COMMIT/dataset}
DATASET_FILES=${DATASET_DIR:-$ROOT/data/dataset}

# A stack built with SCENARIO=<name> holds the contest rows plus the rows of that scenario folder.
# prepare_data_dir asks the stack which one it has and points DATA_DIR at matching files, so the
# checks compare with what was really loaded.
MERGED_DIR=$ROOT/external/scenario_data
ACTIVE_SCENARIO=""
DATA_DIR=$DATASET_FILES

# csv:Table, children first so deletes go in a safe order
TABLES="BOM:BOM purchaseOrderLines:PurchaseOrderLine salesOrderLines:SalesOrderLine
salesShipmentLines:SalesShipmentLine supplyShipmentLines:SupplyShipmentLine demandPlan:DemandPlan
inventoryThresholds:InventoryThreshold productInventory:ProductInventory salesShipments:SalesShipment
supplyShipments:SupplyShipment purchaseOrders:PurchaseOrder salesOrders:SalesOrder carriers:Carrier
customers:Customer suppliers:Supplier products:Product locations:Location"

# the compose file path is relative, so Git Bash has no path to rewrite
cd "$ROOT"
compose() { docker compose "$@"; }

# Windows can have a "python3" that only opens the app store, so try running it
find_python() {
    for candidate in python3 python; do
        if "$candidate" -c 'import sys; sys.exit(sys.version_info[0] != 3)' >/dev/null 2>&1; then
            echo "$candidate"
            return 0
        fi
    done
    echo "Python 3 is required for the checks" >&2
    return 1
}

# iris_run <namespace> <line>...
iris_run() {
    local namespace=$1
    shift
    printf '%s\n' "$@" halt | compose exec -T sco sh -c "tr -d '\r' | iris session iris -U $namespace"
}

# iris_step <name> <ns> <cmd>...  (cmds must set sc, the session
# itself exits 0 whatever happens)
iris_step() {
    local name=$1 namespace=$2 out
    shift 2
    local check='write !,$select('\''$data(sc):"MR-FAIL command did not run",$system.Status.IsOK(sc):"MR-OK",1:"MR-FAIL "_$system.Status.GetErrorText(sc)),!'
    out=$(iris_run "$namespace" 'kill sc' "$@" "$check")
    if ! grep -q '^MR-OK' <<<"$out" || grep -q '^MR-FAIL' <<<"$out"; then
        printf '%s\n' "$out" >&2
        echo "$name failed" >&2
        return 1
    fi
    printf '%s\n' "$out"
}

sql() {
    local reply
    reply=$(curl -sS -f -m 120 -u "$SCO_USER:$SCO_PASSWORD" -H 'Content-Type: application/json' \
        -d "{\"query\":\"$1\"}" "$BASE_URL/api/atelier/v1/SC/action/query")
    if ! grep -q '"errors":\[\]' <<<"$reply"; then
        echo "SQL failed: $reply" >&2
        return 1
    fi
    printf '%s\n' "$reply"
}

table_rows() {
    local reply
    reply=$(sql "SELECT COUNT(*) AS n FROM SC_Data.$1")
    sed -n 's/.*"n":\([0-9]*\).*/\1/p' <<<"$reply"
}

# data rows only: skip the header and blank lines (no field in these files spans lines)
csv_rows() {
    awk 'NR > 1 && $0 !~ /^[ \t\r]*$/ { n++ } END { print n + 0 }' "$DATA_DIR/$1.csv"
}

# Containers write files here as their own user (SCO runs as uid 51773, the gateway as root), so
# a plain rm can fail on Linux. Fall back to deleting from inside a container, which needs no sudo.
remove_dir() {
    rm -rf "$1" 2>/dev/null || true
    if [ -e "$1" ]; then
        docker run --rm -v "$(dirname "$1"):/mnt" python:3.12-alpine rm -rf "/mnt/$(basename "$1")"
    fi
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
    else echo "Need sha256sum or shasum to check the dataset" >&2; return 1; fi
}

# fetch_dataset: leaves 17 checked files in $DATASET_FILES, or stops with a message.
# Files that already match their checksum are not downloaded again.
fetch_dataset() {
    local sums="$ROOT/scripts/dataset.sha256" want name got fresh=0 total=0
    if [ -n "${DATASET_DIR:-}" ] && [ ! -d "$DATASET_DIR" ]; then
        echo "DATASET_DIR is set to $DATASET_DIR, which is not a folder" >&2
        return 1
    fi
    mkdir -p "$DATASET_FILES"
    while read -r want name; do
        want=$(printf '%s' "$want" | tr -d '\r'); name=$(printf '%s' "$name" | tr -d '\r')
        [ -n "$name" ] || continue
        total=$((total + 1))
        got=""
        if [ -f "$DATASET_FILES/$name" ]; then got=$(sha256_of "$DATASET_FILES/$name") || return 1; fi
        if [ "$got" = "$want" ]; then continue; fi
        if [ -n "${DATASET_DIR:-}" ]; then
            if [ -z "$got" ]; then echo "DATASET_DIR is missing $name" >&2
            else echo "$name in DATASET_DIR does not match scripts/dataset.sha256" >&2; fi
            return 1
        fi
        if ! command -v curl >/dev/null 2>&1; then echo "curl is needed to download the dataset" >&2; return 1; fi
        fresh=$((fresh + 1))
        if ! curl -sS -f -L --retry 3 -m 120 -o "$DATASET_FILES/$name.part" "$DATASET_URL/$name"; then
            rm -f "$DATASET_FILES/$name.part"
            echo "Could not download $DATASET_URL/$name. Check the network, or get the files yourself and set DATASET_DIR." >&2
            return 1
        fi
        got=$(sha256_of "$DATASET_FILES/$name.part") || return 1
        if [ "$got" != "$want" ]; then
            rm -f "$DATASET_FILES/$name.part"
            echo "Checksum failed for $name: expected $want, got $got" >&2
            return 1
        fi
        mv -f "$DATASET_FILES/$name.part" "$DATASET_FILES/$name"
    done <"$sums"
    echo "$total files checked, $fresh downloaded"
}


# merge_scenario <name> <source dir> <target dir>: contest files plus the scenario rows,
# appended to the tables of the same name
merge_scenario() {
    local folder="$ROOT/data/scenarios/$1" source=$2 target=$3 pair extra name
    if ! [[ "$1" =~ ^[A-Za-z0-9_-]+$ ]] || [ ! -d "$folder" ]; then echo "No scenario folder data/scenarios/$1" >&2; return 1; fi
    rm -rf "$target"
    mkdir -p "$target"
    for pair in $TABLES; do cp "$source/${pair%%:*}.csv" "$target/" || return 1; done
    for extra in "$folder"/*.csv; do
        name=$(basename "$extra")
        if [ ! -f "$target/$name" ]; then echo "$name matches no contest table" >&2; return 1; fi
        if [ "$(head -n 1 "$target/$name" | tr -d '')" != "$(head -n 1 "$extra" | tr -d '')" ]; then
            echo "$name has a different header than the contest file" >&2
            return 1
        fi
        # a missing last newline would glue two rows together
        if [ -n "$(tail -c 1 "$target/$name")" ]; then printf '
' >>"$target/$name"; fi
        tail -n +2 "$extra" >>"$target/$name"
    done
}

# a clean module folder for IPM, copied into the container as /external/ipm
copy_ipm_module() {
    rm -rf "$ROOT/external/ipm"
    mkdir -p "$ROOT/external/ipm/src/MondayRush"
    cp "$ROOT/module.xml" "$ROOT/external/ipm/"
    cp "$ROOT"/src/MondayRush/*.cls "$ROOT/external/ipm/src/MondayRush/"
    cp -r "$ROOT/src/MondayRush/WhatsApp" "$ROOT/external/ipm/src/MondayRush/"
    mkdir -p "$ROOT/external/ipm/python"
    cp -r "$ROOT/python/mondayrush" "$ROOT/external/ipm/python/"
    find "$ROOT/external/ipm/python" -name __pycache__ -type d -prune -exec rm -rf {} +
    cp -r "$ROOT/web" "$ROOT/kpi" "$ROOT/external/ipm/"
    mkdir -p "$ROOT/external/ipm/docs"
    cp "$ROOT/docs/openapi.yaml" "$ROOT/external/ipm/docs/"
    chmod -R a+rX "$ROOT/external/ipm"
    MSYS_NO_PATHCONV=1 compose exec -T -u root sco rm -rf /external/ipm
    compose cp "$ROOT/external/ipm" sco:/external/ipm
}

# fetch the contest files if they are missing and, when the running stack was built with a
# scenario, merge it into MERGED_DIR. Sets ACTIVE_SCENARIO and DATA_DIR.
prepare_data_dir() {
    fetch_dataset >/dev/null || return 1
    local answer
    answer=$(iris_run SC 'write !,"SCN=",$get(^MondayRush("install","scenario")),"|",!' 2>/dev/null | sed -n 's/^SCN=\([A-Za-z0-9_-]*\)|.*/\1/p') || answer=""
    ACTIVE_SCENARIO=$answer
    DATA_DIR=$DATASET_FILES
    if [ -n "$ACTIVE_SCENARIO" ]; then
        mkdir -p "$ROOT/external"
        merge_scenario "$ACTIVE_SCENARIO" "$DATASET_FILES" "$MERGED_DIR" || return 1
        DATA_DIR=$MERGED_DIR
    fi
}

# the working tree's source and tests into the running container, so test.sh checks what is on
# disk and not only what the image was built with. The app itself reads /external/app/web
copy_app_source() {
    rm -rf "$ROOT/external/app"
    mkdir -p "$ROOT/external/app/src" "$ROOT/external/app/tests" "$ROOT/external/app/web"
    cp -r "$ROOT"/web/* "$ROOT/external/app/web/"
    cp "$ROOT/docs/openapi.yaml" "$ROOT/external/app/web/openapi.yaml"
    cp "$ROOT"/src/MondayRush/*.cls "$ROOT/external/app/src/"
    cp -r "$ROOT/src/MondayRush/WhatsApp" "$ROOT/external/app/src/"
    cp "$ROOT"/tests/*.cls "$ROOT/external/app/tests/"
    chmod -R a+rX "$ROOT/external/app"
    MSYS_NO_PATHCONV=1 compose exec -T -u root sco rm -rf /external/app/src /external/app/tests /external/app/web
    # Git Bash drops a trailing "/." from a path it converts, which would copy the folder into itself
    local from=$ROOT/external/app
    if command -v cygpath >/dev/null 2>&1; then from=$(cygpath -m "$from"); fi
    compose cp "$from/." sco:/external/app
    # the Embedded Python module sits in IRIS's Python folder, not with the classes
    MSYS_NO_PATHCONV=1 compose exec -T -u root sco rm -rf /usr/irissys/mgr/python/mondayrush
    compose cp "$ROOT/python/mondayrush" sco:/usr/irissys/mgr/python/
    # docker cp makes root the owner; IPM (which runs as the database user) must be able to replace the files
    MSYS_NO_PATHCONV=1 compose exec -T -u root sco chown -R irisowner:irisowner /usr/irissys/mgr/python/mondayrush /external/app
}

# The sync task runs every ten minutes. It sends its own WhatsApp alert and warms the plan, which
# can land in the middle of a check that counts alerts or times a call. The scripts that do that
# pause the task while they run and put it back as they found it, also when they fail or are
# stopped. A script that runs inside another one leaves it to the outer one.
sync_pause() {
    if [ -n "${MR_SYNC_PAUSED:-}" ]; then return 0; fi
    iris_step "Pause the sync task" SC 'set sc=##class(MondayRush.SyncTask).Pause()' >/dev/null || return 1
    export MR_SYNC_PAUSED=1
    SYNC_OWNER=$$
    trap 'sync_resume' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
}

sync_resume() {
    if [ "${SYNC_OWNER:-}" != "$$" ]; then return 0; fi
    SYNC_OWNER=""
    unset MR_SYNC_PAUSED
    iris_step "Resume the sync task" SC 'set sc=##class(MondayRush.SyncTask).Resume()' >/dev/null         || echo "The sync task could not be resumed. Run scripts/sync-task.sh resume." >&2
}

# sync_state: one line, e.g. "found=1 suspended=0 paused=0 next=2026-12-12_10:20:00"
sync_state() {
    iris_run SC 'write !,"SYNCSTATE ",##class(MondayRush.SyncTask).StateLine(),!' | tr -d '' | sed -n 's/^SYNCSTATE //p'
}
