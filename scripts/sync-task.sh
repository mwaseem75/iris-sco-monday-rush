#!/usr/bin/env bash
# the 10 minute sync task: status, pause or resume. The check scripts pause it themselves and put
# it back; run "resume" by hand only if one of them was killed before it could
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

case "${1:-status}" in
    status) sync_state ;;
    pause) iris_step "Pause the sync task" SC 'set sc=##class(MondayRush.SyncTask).Pause()' >/dev/null && sync_state ;;
    resume) iris_step "Resume the sync task" SC 'set sc=##class(MondayRush.SyncTask).Resume()' >/dev/null && sync_state ;;
    *) echo "usage: scripts/sync-task.sh [status|pause|resume]" >&2; exit 2 ;;
esac
