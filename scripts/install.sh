#!/usr/bin/env bash
# the advanced route. The plain install is one command: docker compose up -d --build --wait
# This script adds the options (Workbench, Superset, a scenario, IPM) and runs the checks. Fine to re-run:
# bash scripts/install.sh
# add --workbench to build and start the SCO Workbench as well (needs the network, a few minutes)
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

#     --bi to add the Superset report
#     --scenario frost-week to load that folder of data/scenarios on top of the contest data
#     --ipm to also load the app as an IPM module (the IPM client is in the image)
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

# check now, not after a long load
find_python >/dev/null

SECONDS=0
step() { printf '[%4ss] %s\n' "$SECONDS" "$1"; }

# first, so a bad download or checksum stops the install before anything slow. The image build
# downloads the same files again; this copy is what the checks compare with
step "Getting the contest dataset"
fetched=$(fetch_dataset) || exit 1
echo "       $fetched"

IMAGES="containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3
python:3.12-alpine"
if [ "$bi" = 1 ]; then IMAGES="$IMAGES
apache/superset:6.1.0"; fi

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

# the image build reads these; an empty SCENARIO is the contest data alone
export SCENARIO="$scenario"
step "Building the image and starting the containers (the first build takes a few minutes)"
compose up -d --build --wait

if [ "$ipm" = 1 ]; then
    step "Loading the app as an IPM module"
    bash "$ROOT/scripts/ipm-load.sh"
fi

if [ "$workbench" = 1 ]; then
    step "Building and starting the Workbench"
    compose --profile workbench up -d --build workbench ||
        echo "WARNING: the Workbench did not start, the rest of the install is not affected" >&2
fi
step "Loading the Workbench dashboard"
bash "$ROOT/scripts/dashboard.sh" || echo "WARNING: the dashboard step failed" >&2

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
