#!/usr/bin/env bash
# Loads the app as an IPM module from a copy inside the running container, then runs the setup
# step that cannot be part of the load. The IPM client is in the image. Safe to run twice.
# Needs the stack up: docker compose up -d --build --wait
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

if ! iris_run SC 'write !,"IPM=",##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main"),!' | grep -q 'IPM=1'; then
    echo "The IPM client is not in this container. Rebuild it: docker compose up -d --build --wait" >&2
    exit 1
fi
copy_ipm_module
loaded=$(iris_run SC 'zpm "load /external/ipm"' 'write !,"MODULE=",##class(%IPM.Storage.Module).NameExists("monday-rush"),!')
if ! grep -q 'Activate SUCCESS' <<<"$loaded" || grep -q 'ERROR!' <<<"$loaded" || ! grep -q 'MODULE=1' <<<"$loaded"; then
    printf '%s\n' "$loaded" >&2
    echo "IPM did not load the module" >&2
    exit 1
fi
listed=$(iris_run SC 'zpm "list"')
printf '%s\n' "$listed"
grep -q 'monday-rush' <<<"$listed" || { echo "monday-rush is not in zpm list" >&2; exit 1; }
echo "Setting up what the module loaded (cubes take most of a minute)"
iris_step "Module setup" SC 'set sc=##class(MondayRush.Package).Install($system.Util.ManagerDirectory()_"monday-rush/")' >/dev/null
curl -fsS -o /dev/null -u superuser:SYS "http://localhost:${SCO_WEB_PORT:-52773}/monday-rush/settings" || { echo "The app does not answer after the IPM load" >&2; exit 1; }
echo "IPM LOAD OK: module loaded, setup done, app answers"
