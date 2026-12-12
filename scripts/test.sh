#!/usr/bin/env bash
# reload code + tests and run them (data must be loaded)
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# the sync task must not warm the plan or send an alert while the tests change settings
sync_pause
copy_app_source
iris_step "Compile MondayRush" SC 'set sc=$system.OBJ.LoadDir("/external/app/src","ck",.errors,1)' >/dev/null
iris_step "Compile tests" SC 'set sc=$system.OBJ.LoadDir("/external/app/tests","ck",.errors,1)' >/dev/null
out=$(iris_step "Unit tests" SC 'set sc=##class(MondayRush.Tests.Runner).Run()')
sed -n 's/^RESULT //p' <<<"$out"
