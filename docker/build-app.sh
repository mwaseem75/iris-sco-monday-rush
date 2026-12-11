#!/bin/bash
# Runs once, inside the image build, as the database user. Starts IRIS, loads the contest data,
# the app and its setup, checks the result and stops IRIS again.
# Needs: /stage (CSV files and counts.txt), /external/app, /opt/monday-rush (see the Dockerfile).
set -euo pipefail
cd /opt/monday-rush
BASE=http://localhost:52773
AUTH=superuser:SYS
ASOF=${ASOF:-2026-12-11}
IPM_VERSION=${IPM_VERSION:-0.10.11}
SECONDS=0
say() { printf '[build %4ss] %s\n' "$SECONDS" "$1"; }

# isc <namespace> <command>...  runs the lines in a session. Fails unless the last line leaves
# sc as a good status, like the scripts do from outside.
isc() {
    local ns=$1 out
    shift
    out=$(printf '%s\n' 'kill sc' "$@" 'write !,$select('\''$data(sc):"MR-FAIL no status",$system.Status.IsOK(sc):"MR-OK",1:"MR-FAIL "_$system.Status.GetErrorText(sc)),!' halt | iris session IRIS -U "$ns")
    if ! grep -q '^MR-OK' <<<"$out" || grep -q '^MR-FAIL' <<<"$out"; then
        printf '%s\n' "$out" >&2
        echo "build step failed" >&2
        exit 1
    fi
}
# a REST call that must answer 200
rest() { curl -sS -f -m 180 -u "$AUTH" "$@"; }

say "Starting IRIS"
iris start IRIS >/dev/null
for _ in $(seq 1 60); do
    if printf 'write !,"READY=",##class(%%Dictionary.CompiledClass).%%ExistsId("SC.Core.Util.DataLoader"),!\nhalt\n' | iris session IRIS -U SC 2>/dev/null | grep -q 'READY=1'; then break; fi
    sleep 5
done
# the image ships the default passwords expired, which the REST API refuses
isc %SYS 'set sc=##class(Security.Users).UnExpireUserPasswords("*")'
for _ in $(seq 1 60); do
    if rest -o /dev/null "$BASE/api/SC/scdata/v1/backend-version" 2>/dev/null; then break; fi
    sleep 5
done
rest -o /dev/null "$BASE/api/SC/scdata/v1/backend-version"

say "Installing the IPM client $IPM_VERSION"
# SCO's image keeps a routine mapping from an IPM it no longer has; with it in place the client
# installer stops with "'Name' key value of 'zpm' was not found". Then the documented installer
# from the community registry, with a fixed version instead of "latest"
isc %SYS 'set sc=$select(##class(Config.MapRoutines).Exists("SC","%IPM.*"):##class(Config.MapRoutines).Delete("SC","%IPM.*"),1:1)'
# a subshell, so a failure here is a warning and not the end of the build
if ( isc SC \
    'set r=##class(%Net.HttpRequest).%New(),r.Server="pm.community.intersystems.com",r.SSLConfiguration="ISC.FeatureTracker.SSL.Config"' \
    "set sc=r.Get(\"/packages/zpm/$IPM_VERSION/installer\")" \
    'if $system.Status.IsOK(sc) set sc=$select(r.HttpResponse.StatusCode=200:$system.OBJ.LoadStream(r.HttpResponse.Data,"c"),1:$system.Status.Error(5001,"HTTP "_r.HttpResponse.StatusCode))' ) >/tmp/ipm-install.log 2>&1; then
    # the community registry is off by default since IPM 0.9, and "zpm install monday-rush" needs it
    printf '%s\n' 'zpm "repo -r -n registry -url https://pm.community.intersystems.com/ -user \"\" -pass \"\""' halt | iris session IRIS -U SC >/tmp/ipm-repo.log 2>&1 || true
    say "IPM client installed"
else
    # the app does not need IPM to run, so a registry that is down must not stop the install
    echo "WARNING: the IPM client did not install, so zpm will not be in this image:" >&2
    tail -5 /tmp/ipm-install.log >&2
fi

say "Loading the contest data"
isc SC 'set sc=##class(SC.Core.Util.DataLoader).LoadData("/stage/")'
isc SC 'set sc=##class(SC.Core.Util.DataLoader).LoadBOM("/stage/")'
# the loader reports success even when a table gets no rows, so count them
isc SC \
    'set f=##class(%Stream.FileCharacter).%New(),sc=f.LinkToFile("/stage/counts.txt"),bad=0' \
    'while f.AtEnd=0 { set l=f.ReadLine(),t=$piece(l," ",1),n=$piece(l," ",2),r=##class(%SQL.Statement).%ExecDirect(,"SELECT COUNT(*) FROM SC_Data."_t),x=r.%Next(),c=r.%GetData(1) if (c=n)=0 { write "MR-COUNT ",t," has ",c,", expected ",n,! set bad=1 } }' \
    'set sc=$select(bad:$system.Status.Error(5001,"row counts differ"),1:1)'
isc SC "set ^MondayRush(\"install\",\"scenario\")=\"${SCENARIO:-}\",sc=1"

say "Rebuilding the SCO cubes"
for cube in ProductInventoryCube SalesOrderCube SalesOrderLineCube SalesShipmentCube SupplyShipmentCube; do
    for attempt in $(seq 1 12); do
        # a subshell, because isc ends the script on a failure, and the error text is kept for the last try
        if ( isc SC "set sc=##class(%DeepSee.Utils).%BuildCube(\"$cube\",0,0)" ) 2>/tmp/cube-build.log; then break; fi
        [ "$attempt" -lt 12 ] || { tail -20 /tmp/cube-build.log >&2; echo "$cube was not built" >&2; exit 1; }
        sleep 10
    done
done

say "Creating the WeatherReading object, loading the classes"
# our classes use it, so it has to exist before they compile
made=$(rest -H 'Content-Type: application/json' --data-binary @weather-object.json "$BASE/api/SC/scmodel/v1/objects")
grep -q '"status":"Success"' <<<"$made" || { echo "WeatherReading was not created: $made" >&2; exit 1; }
isc SC 'set sc=$system.OBJ.LoadDir("/external/app/src","ck",.errors,1)'
if [ "$ASOF" != "2026-12-11" ]; then isc SC "set sc=##class(MondayRush.Config).SetAsOf(\"$ASOF\")"; fi

say "Building the app cubes"
isc SC 'set sc=##class(MondayRush.Cubes).BuildAll()'

say "Loading the KPI definitions"
for file in kpi/*.json; do
    name=$(basename "$file" .json)
    code=$(curl -sS -m 120 -o /dev/null -w '%{http_code}' -u "$AUTH" "$BASE/api/SC/scbi/v1/kpi/definitions/$name")
    case $code in
        200) method=PUT url="$BASE/api/SC/scbi/v1/kpi/definitions/$name" ;;
        404) method=POST url="$BASE/api/SC/scbi/v1/kpi/definitions" ;;
        *) echo "Could not look up KPI $name (HTTP $code)" >&2; exit 1 ;;
    esac
    rest -o /dev/null -X "$method" -H 'Content-Type: application/json' --data-binary "@$file" "$url"
done

say "Web applications, weather replay, WhatsApp, sync task"
isc SC 'set sc=##class(MondayRush.Setup).WebApps()'
# the weather feed is a separate container when the app runs. For the build it runs here for a
# moment, so the replay readings are in the image
PORT=8081 WEATHER_CSV=/opt/monday-rush/weather-replay.csv WEATHER_DIR=/opt/monday-rush/weather python3 -u /opt/monday-rush/feed/feed.py >/tmp/feed.log 2>&1 &
feed=$!
for _ in $(seq 1 20); do curl -fsS -o /dev/null http://localhost:8081/health 2>/dev/null && break; sleep 1; done
isc SC 'set ^MondayRush("weather","feed")="localhost:8081"' 'set sc=##class(MondayRush.Setup).Weather()'
isc SC 'kill ^MondayRush("weather","feed") set sc=1'
kill "$feed" 2>/dev/null || true
isc SC 'set sc=##class(MondayRush.Setup).WhatsApp()'
isc SC 'set sc=##class(MondayRush.SyncTask).Install()'
rest -o /dev/null -X POST -d '' "$BASE/monday-rush/actions/sync"
isc SC 'set sc=##class(MondayRush.BiViews).Create()'

say "Checks that do not depend on the clock"
isc SC \
    'set ok=1' \
    'for c="MondayRush.Api","MondayRush.Lots","MondayRush.Weather","MondayRush.WhatsAppChannel" { set ok=ok&&##class(%Dictionary.CompiledClass).%ExistsId(c) }' \
    'set sc=$select(ok:1,1:$system.Status.Error(5001,"app classes missing"))'
for path in monday-rush/ monday-rush/settings monday-rush/actions monday-rush/weather/latest monday-rush/suppliers/performance monday-rush/kpis/summary monday-rush/readiness 'monday-rush/lots/next?item=PART004'; do
    rest -o /dev/null "$BASE/$path" || { echo "GET $path failed" >&2; exit 1; }
done
for file in kpi/*.json; do
    rest -o /dev/null "$BASE/api/SC/scbi/v1/kpi/definitions/$(basename "$file" .json)" || { echo "KPI $file is not there" >&2; exit 1; }
done

say "Stopping IRIS"
# stop the production first: IRIS otherwise waits two minutes for it. Keep SCO's auto-start
# entry, so the production comes up again on every start of the container
isc SC 'set auto=$get(^Ens.AutoStart)' 'set sc=##class(Ens.Director).StopProduction(10,1)' 'if auto]"" { set ^Ens.AutoStart=auto }'
iris stop IRIS quietly >/dev/null
say "Done"
