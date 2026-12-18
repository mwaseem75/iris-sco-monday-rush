#!/usr/bin/env bash
# Sam's Monday on the WhatsApp stand-in, narrated. Starts from the default data and puts it back.
#   --fast   shorter timers        --check   no narration, short path, exit code 0 or 1 (used by verify)
#   --no-reset   do not reset first, for a caller that has just done it
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

PYTHON=$(find_python)
sync_pause
MR_RESET="bash \"$ROOT/scripts/demo-reset.sh\"" MR_BASE_URL="$BASE_URL" MR_MOCK_URL="$MOCK_URL" SCO_USER="$SCO_USER" SCO_PASSWORD="$SCO_PASSWORD" \
    "$PYTHON" -I "$ROOT/scripts/sams-monday.py" "$@"
