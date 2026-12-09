#!/usr/bin/env bash
# full install, fine to re-run:
# bash scripts/install.sh
# add --workbench to build and start the SCO Workbench as well (needs the network, a few minutes)
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

#     --bi to add the Superset report
#     --scenario frost-week to load that folder of data/scenarios on top of the contest data
#     --ipm to load the app as an IPM module (downloads the IPM client)
usage() { echo "usage: bash scripts/install.sh [--workbench] [--bi] [--ipm] [--scenario <name>]" >&2; exit 2; }
workbench=0 bi=0 ipm=0 scenario=""
while [ $# -gt 0 ]; do
    case $1 in
        --workbench) workbench=1 ;;
        --bi) bi=1 ;;
        --ipm) ipm=1 ;;
        --scenario) [ -n "${2:-}" ] || usage; scenario=$2; shift ;;
        *) usage ;;
    esac
    shift
done
# a typo here should not cost a whole install
if [ -n "$scenario" ] && [ ! -d "$ROOT/data/scenarios/$scenario" ]; then
    echo "No scenario folder data/scenarios/$scenario" >&2
    exit 2
fi
IPM_VERSION=0.10.11

# check now, not after a long load
find_python >/dev/null

SECONDS=0
step() { printf '[%4ss] %s\n' "$SECONDS" "$1"; }

# first, so a bad download or checksum stops the install before anything slow
step "Getting the contest dataset"
fetched=$(fetch_dataset) || exit 1
echo "       $fetched"
# forget the previous choice first, then merge again if one was asked for
rm -f "$SCENARIO_FILE"
if [ -d "$MERGED_DIR" ]; then remove_dir "$MERGED_DIR"; fi
DATA_DIR=$DATASET_FILES
if [ -n "$scenario" ]; then
    step "Adding the $scenario scenario to a copy of the contest files"
    # external/ may not exist yet on a first run
    mkdir -p "$ROOT/external"
    merge_scenario "$scenario" "$DATASET_FILES" "$MERGED_DIR"
    echo "$scenario" >"$SCENARIO_FILE"
    DATA_DIR=$MERGED_DIR
fi

IMAGES="containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3
containers.intersystems.com/intersystems/webgateway:2026.1
python:3.12-alpine"
if [ "$bi" = 1 ]; then IMAGES="$IMAGES
apache/superset:6.1.0"; fi
CUBES="ProductInventoryCube SalesOrderCube SalesOrderLineCube SalesShipmentCube SupplyShipmentCube"

wait_until() {
    local deadline=$((SECONDS + ${3:-420}))
    while [ "$SECONDS" -lt "$deadline" ]; do
        if "$2" >/dev/null 2>&1; then return 0; fi
        sleep 5
    done
    echo "Gave up waiting for $1" >&2
    return 1
}

step "Pulling images anonymously"
# throwaway docker config so a stale saved login is never sent.
# a bare {} was not enough, it needs a dummy auths entry
anon_dir=$(mktemp -d)
trap 'rm -rf "$anon_dir"' EXIT
echo '{"auths":{"anonymous.invalid":{}}}' > "$anon_dir/config.json"
anon_path=$anon_dir
if command -v cygpath >/dev/null 2>&1; then anon_path=$(cygpath -m "$anon_dir"); fi
for image in $IMAGES; do
    if ! DOCKER_CONFIG="$anon_path" docker pull --quiet "$image"; then
        docker image inspect "$image" >/dev/null 2>&1 || { echo "Could not pull $image" >&2; exit 1; }
        echo "Pull failed, using the local copy of $image" >&2
    fi
done

step "Starting the containers"
mkdir -p external
# on Linux the database user inside the container (uid 51773) must be able to write here. The
# folders are ours, so this needs no sudo. If they belong to someone else (an earlier run of
# docker compose as root creates them that way), the script says what to run.
if [ "$(uname -s)" = "Linux" ]; then
    if ! chmod 777 external webgateway; then
        echo "external/ or webgateway/ belongs to another user. Run this once, it needs sudo:" >&2
        echo "  sudo chown -R \"$(id -u):$(id -g)\" external webgateway" >&2
        exit 1
    fi
fi
# the weather feed, the WhatsApp stand-in and Superset read these as their own users, which a
# strict umask at clone time would stop
chmod -R a+rX tools dashboards/bi data/weather-replay.csv
# the gateway copies CSP.conf once and then ignores changes, so drop a stale copy
live=webgateway/durable/webgateway/CSP.conf
if [ -f "$live" ] && ! cmp -s <(tr -d '\r' <"$live") <(tr -d '\r' <webgateway/CSP.conf); then
    step "Gateway configuration changed, recreating the gateway"
    compose rm -sf webgateway
    remove_dir "$ROOT/webgateway/durable"
fi
compose up -d

step "Waiting for the database"
database_ready() {
    iris_run SC 'write !,"READY=",##class(%Dictionary.CompiledClass).%ExistsId("SC.Core.Util.DataLoader"),!' | grep -q 'READY=1'
}
wait_until "IRIS and the supply chain classes" database_ready

# fresh db wants a password change. flag lives in the db, so it resets with it
flag=$(iris_run SC 'write !,"DONE=",$get(^MondayRush("install","unexpired"),0),!')
if grep -q 'DONE=1' <<<"$flag"; then
    step "Default passwords were already un-expired"
else
    step "Un-expiring default passwords (local development only)"
    iris_step "Un-expire passwords" '%SYS' 'set sc=##class(Security.Users).UnExpireUserPasswords("*")' >/dev/null
    iris_step "Save install flag" SC 'set ^MondayRush("install","unexpired")=1,sc=1' >/dev/null
fi

step "Waiting for the portal and REST API"
portal_ready() {
    local page
    page=$(curl -sS -f -m 20 -u "$SCO_USER:$SCO_PASSWORD" "$BASE_URL/csp/sys/%25CSP.Portal.Home.zen?\$NAMESPACE=SC") || return 1
    if grep -q 'Password change' <<<"$page"; then return 1; fi
    curl -sS -f -m 20 -u "$SCO_USER:$SCO_PASSWORD" "$BASE_URL/api/SC/scdata/v1/backend-version"
}
wait_until "the portal" portal_ready

step "Staging the CSV files"
stage="$ROOT/external/contest_data"
rm -rf "$stage"
mkdir -p "$stage"
for pair in $TABLES; do
    if [ "${pair%%:*}" != BOM ]; then cp "$DATA_DIR/${pair%%:*}.csv" "$stage/"; fi
done
# BOM only: the loader needs a header without spaces and 0/1 instead of NO/YES.
# It also asks for bom.csv in lower case. Windows and most Macs do not mind, Linux does.
awk 'BEGIN { FS = OFS = "," }
     NR == 1 { gsub(/ /, ""); print; next }
     $7 == "NO" { $7 = "0" }
     $7 == "YES" { $7 = "1" }
     { print }' "$DATA_DIR/BOM.csv" > "$stage/bom.csv"
# the database user is not us, so readable whatever the umask says
chmod -R a+rX "$stage"

wrong_tables() {
    local pair want have
    for pair in $TABLES; do
        want=$(csv_rows "${pair%%:*}")
        have=$(table_rows "${pair##*:}")
        if [ "$have" != "$want" ]; then echo "${pair##*:} has $have rows, expected $want"; fi
    done
}

# equal counts are not enough when the choice of scenario changed
before=$(iris_run SC 'write !,"SCN=",$get(^MondayRush("install","scenario")),"|",!' | sed -n 's/^SCN=\([A-Za-z0-9_-]*\)|.*/[\1]/p')
wrong=$(wrong_tables)
if [ "$before" = "[$scenario]" ] && [ -z "$wrong" ]; then
    step "Row counts already match, not loading again"
else
    # the loader is only known to work on empty tables
    step "Emptying the tables"
    for pair in $TABLES; do
        rows=$(table_rows "${pair##*:}")
        if [ "$rows" != "0" ]; then sql "DELETE FROM SC_Data.${pair##*:}" >/dev/null; fi
    done
    step "Loading the data"
    iris_step "LoadData" SC 'set sc=##class(SC.Core.Util.DataLoader).LoadData("/external/contest_data/")' >/dev/null
    # LoadData skips BOM, so it has its own call
    bom_log=$(iris_step "LoadBOM" SC 'set sc=##class(SC.Core.Util.DataLoader).LoadBOM("/external/contest_data/")')
    # the loader reports success even when a table gets no rows, so count them
    wrong=$(wrong_tables)
    if [ -n "$wrong" ]; then
        printf '%s\n%s\n' "$bom_log" "$wrong" >&2
        echo "Load is incomplete" >&2
        exit 1
    fi
fi
iris_step "Remember the scenario" SC "set ^MondayRush(\"install\",\"scenario\")=\"$scenario\",sc=1" >/dev/null
step "Row counts match the CSV files"

# rebuild also drops dimension members left over from deleted rows
step "Rebuilding cubes"
for cube in $CUBES; do
    # SCO syncs cubes every minute and locks them, so retry
    attempt=1
    until iris_step "Build $cube" SC "set sc=##class(%DeepSee.Utils).%BuildCube(\"$cube\",0,0)" >/dev/null; do
        if [ "$attempt" -ge 12 ]; then exit 1; fi
        attempt=$((attempt + 1))
        step "$cube was not built, trying again in 10 s"
        sleep 10
    done
done

# our classes use the WeatherReading class, so the object has to exist before they compile
step "Creating the WeatherReading object"
if ! iris_run SC 'write !,"HAS=",##class(%Dictionary.CompiledClass).%ExistsId("SC.Data.WeatherReading"),!' | grep -q 'HAS=1'; then
    made=$(curl -sS -f -m 180 -u "$SCO_USER:$SCO_PASSWORD" -H 'Content-Type: application/json' \
        --data-binary @scripts/weather-object.json "$BASE_URL/api/SC/scmodel/v1/objects")
    grep -q '"status":"Success"' <<<"$made" || { echo "WeatherReading was not created: $made" >&2; exit 1; }
fi

if [ "$ipm" = 1 ]; then
    step "Installing the IPM client $IPM_VERSION (from pm.community.intersystems.com)"
    if ! iris_run SC 'write !,"IPM=",##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main"),!' | grep -q 'IPM=1'; then
        # the image keeps a routine mapping from a package manager it no longer has. with it in
        # place the client installer fails with "'Name' key value of 'zpm' was not found"
        iris_step "Old IPM routine mapping" '%SYS' 'set sc=$select(##class(Config.MapRoutines).Exists("SC","%IPM.*"):##class(Config.MapRoutines).Delete("SC","%IPM.*"),1:1)' >/dev/null
        # the documented installer, with a fixed version in place of "latest"
        iris_step "IPM client" SC \
            'set r=##class(%Net.HttpRequest).%New(),r.Server="pm.community.intersystems.com",r.SSLConfiguration="ISC.FeatureTracker.SSL.Config"' \
            "set sc=r.Get(\"/packages/zpm/$IPM_VERSION/installer\")" \
            'if $system.Status.IsOK(sc) set sc=$select(r.HttpResponse.StatusCode=200:$system.OBJ.LoadStream(r.HttpResponse.Data,"c"),1:$system.Status.Error(5001,"HTTP "_r.HttpResponse.StatusCode))' >/dev/null || {
            echo 'The IPM client did not install (see the lines above). Install again without --ipm.' >&2
            exit 1
        }
    fi
    step "Loading the app with IPM"
    copy_ipm_module
    loaded=$(iris_run SC 'zpm "load /external/ipm"' 'write !,"MODULE=",##class(%IPM.Storage.Module).NameExists("monday-rush"),!')
    if ! grep -q 'Activate SUCCESS' <<<"$loaded" || grep -q 'ERROR!' <<<"$loaded"; then
        printf '%s\n' "$loaded" >&2
        echo "IPM did not load the module" >&2
        exit 1
    fi
    iris_run SC 'zpm "list"'
    step "Setting up what the module loaded (cubes take most of a minute)"
    iris_step "Module setup" SC 'set sc=##class(MondayRush.Package).Install($system.Util.ManagerDirectory()_"monday-rush/")' >/dev/null
else
    step "Loading the MondayRush classes"
    copy_app_source
    iris_step "Compile MondayRush" SC 'set sc=$system.OBJ.LoadDir("/external/app/src","ck",.errors,1)' >/dev/null

    # LateOrderCube takes most of a minute
    step "Building the MondayRush cubes"
    iris_step "Build MondayRush cubes" SC 'set sc=##class(MondayRush.Cubes).BuildAll()' >/dev/null

    # KPIs need their cube to exist, so after the builds
    step "Loading the KPI definitions"
    kpi_url="$BASE_URL/api/SC/scbi/v1/kpi/definitions"
    for file in kpi/*.json; do
        name=$(basename "$file" .json)
        # POST rejects an existing name
        found=$(curl -sS -m 120 -o /dev/null -w '%{http_code}' -u "$SCO_USER:$SCO_PASSWORD" "$kpi_url/$name")
        case $found in
            200) method=PUT url="$kpi_url/$name" ;;
            404) method=POST url=$kpi_url ;;
            *) echo "Could not look up KPI $name (HTTP $found)" >&2; exit 1 ;;
        esac
        # a relative file path, so Git Bash has nothing to rewrite
        saved=$(curl -sS -m 120 -o /dev/null -w '%{http_code}' -u "$SCO_USER:$SCO_PASSWORD" -X "$method" \
            -H 'Content-Type: application/json' --data-binary "@$file" "$url")
        if [ "$saved" != "200" ]; then echo "KPI $name was not saved (HTTP $saved)" >&2; exit 1; fi
        echo "       $name ($method)"
    done

    step "Creating /monday-rush and switching Analytics on"
    iris_step "Web applications" SC 'set sc=##class(MondayRush.Setup).WebApps()' >/dev/null
    # left by a package install, and it would point the page at the wrong folder
    iris_step "Web folder" SC 'kill ^MondayRush("webRoot") set sc=1' >/dev/null
fi

step "Checking the weather feed container"
feed_ready() {
    iris_run SC 'write !,"FEED=",##class(MondayRush.Weather).FeedStatus(),"|",!' | grep -q 'FEED=|'
}
if ! wait_until "the weather feed" feed_ready 60; then
    iris_run SC 'write !,"FEED=",##class(MondayRush.Weather).FeedStatus(),!' | grep FEED= >&2 || true
    echo "The weather-feed container does not answer. See: docker compose ps weather-feed, docker compose logs weather-feed" >&2
    exit 1
fi

step "Setting up the weather feed"
bash "$ROOT/scripts/weather-setup.sh" --skip-copy

step "Setting up WhatsApp (off until switched on)"
iris_step "WhatsApp" SC 'set sc=##class(MondayRush.Setup).WhatsApp()' >/dev/null

step "Scheduling the action sync"
iris_step "Sync task" SC 'set sc=##class(MondayRush.SyncTask).Install()' >/dev/null

# second run is a no-op
step "Syncing actions to SCO issues"
synced=$(curl -sS -f -m 120 -u "$SCO_USER:$SCO_PASSWORD" -X POST -d '' "$BASE_URL/monday-rush/actions/sync")
echo "       $synced"

if [ "$workbench" = 1 ]; then
    step "Building and starting the Workbench"
    compose --profile workbench up -d --build workbench ||
        echo "WARNING: the Workbench did not start, the rest of the install is not affected" >&2
fi
step "Loading the Workbench dashboard"
bash "$ROOT/scripts/dashboard.sh" || echo "WARNING: the dashboard step failed" >&2

step "Creating the SQL views for BI tools"
iris_step "BI views" SC 'set sc=##class(MondayRush.BiViews).Create()' >/dev/null

if [ "$bi" = 1 ]; then
    step "Building and starting Superset"
    compose --profile bi up -d --build bi
    step "Waiting for Superset"
    bi_ready() { curl -sS -f -m 10 "$BI_URL/health"; }
    wait_until "Superset" bi_ready 300
    step "Importing the report"
    # wrapped in sh, or Git Bash turns the container paths into Windows ones
    compose exec -T bi sh -c 'exec /app/.venv/bin/python /app/monday/import.py'
fi

step "Running the checks"
result=0
bash "$ROOT/scripts/verify.sh" || result=$?
verdict=passed
if [ "$result" -ne 0 ]; then verdict=FAILED; fi
step "Install finished in ${SECONDS} s; checks $verdict"
echo "       The Monday page: $BASE_URL/monday-rush/"
if [ "$bi" = 1 ]; then echo "       The Superset report: $BI_URL/superset/dashboard/monday-rush/"; fi
exit "$result"
