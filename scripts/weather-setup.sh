#!/usr/bin/env bash
# add or repair the weather production items, SSL config and replay series. fine to re-run,
# e.g. after an SCO upgrade reloads its production class and drops our items
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

if [ "${1:-}" != "--skip-copy" ]; then copy_app_source; fi
iris_step "Weather setup" SC 'set sc=##class(MondayRush.Setup).Weather()' >/dev/null
echo "Weather feed is set up"
