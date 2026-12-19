#!/usr/bin/env bash
# Proves the WhatsApp adapter package stands on its own. Makes a new empty namespace in the running
# container, loads only src/MondayRush/WhatsApp and samples/whatsapp-adapter (nothing else of Monday
# Rush), starts the sample production, sends one text through its operation to the stand-in, sends one
# inbound message from the stand-in to its webhook, checks that the echo arrives, and removes the
# namespace again. Needs the stack running, with the stand-in. About 40 seconds.
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

NAMESPACE=SAMPLEWA
DATABASE_DIR=/usr/irissys/mgr/samplewa/
STAGE=$(mktemp -d)
PYTHON=$(find_python)
sync_pause
NUMBER=000000000001

step() { echo "  $*"; }

remove_namespace() {
    iris_run %SYS \
        'set sc=##class(Config.Namespaces).Delete("'$NAMESPACE'")' \
        'set sc=##class(Config.Databases).Delete("'$NAMESPACE'")' \
        'set sc=##class(SYS.Database).DeleteDatabase("'$DATABASE_DIR'")' \
        'set sc=##class(Security.Applications).Delete("/sample-whatsapp")' \
        'set sc=##class(Security.Roles).Delete("SampleWhatsAppWebhook")' >/dev/null 2>&1 || true
    MSYS_NO_PATHCONV=1 compose exec -T -u root sco rm -rf /tmp/whatsapp-sample /tmp/whatsapp-snippets "$DATABASE_DIR" >/dev/null 2>&1 || true
}

finish() {
    local code=$?
    rm -rf "$STAGE"
    iris_run "$NAMESPACE" 'do ##class(Sample.WhatsApp.Setup).Remove()' >/dev/null 2>&1 || true
    remove_namespace
    "$PYTHON" -I -c 'import sys, urllib.request; urllib.request.urlopen(urllib.request.Request(sys.argv[1] + "/api/clear", data=b"{}", headers={"Content-Type": "application/json"}), timeout=30).read()' "$MOCK_URL" >/dev/null 2>&1 || true
    sync_resume
    if [ "$code" -ne 0 ]; then echo "ADAPTER SAMPLE FAILED"; fi
    exit "$code"
}
# sync_pause set its own trap for the exit, so this one resumes the task as well
trap finish EXIT

fail() { echo "  $*" >&2; exit 1; }

# the leftovers of an earlier run that was stopped
remove_namespace

step "copy the adapter package and the sample into the container"
mkdir -p "$STAGE/MondayRush/WhatsApp" "$STAGE/sample"
cp "$ROOT"/src/MondayRush/WhatsApp/*.cls "$STAGE/MondayRush/WhatsApp/"
cp -r "$ROOT"/samples/whatsapp-adapter/src/Sample "$STAGE/sample/"
from=$STAGE
if command -v cygpath >/dev/null 2>&1; then from=$(cygpath -m "$STAGE"); fi
chmod -R a+rX "$STAGE"
MSYS_NO_PATHCONV=1 compose exec -T -u root sco rm -rf /tmp/whatsapp-sample
compose cp "$from/." sco:/tmp/whatsapp-sample
MSYS_NO_PATHCONV=1 compose exec -T -u root sco chmod -R a+rX /tmp/whatsapp-sample

step "create the namespace $NAMESPACE with its own database"
iris_step "Create the namespace" %SYS \
    'set dir="'$DATABASE_DIR'"' \
    'if ##class(%File).CreateDirectoryChain(dir) set sc=##class(SYS.Database).CreateDatabase(dir)' \
    'if sc set p("Directory")=dir set sc=##class(Config.Databases).Create("'$NAMESPACE'",.p)' \
    'if sc set n("Globals")="'$NAMESPACE'",n("Routines")="'$NAMESPACE'" set sc=##class(Config.Namespaces).Create("'$NAMESPACE'",.n)' \
    'if sc set sc=##class(%EnsembleMgr).EnableNamespace("'$NAMESPACE'",1)' >/dev/null

step "load only the adapter package and the sample, and compile"
iris_step "Load the classes" "$NAMESPACE" \
    'set sc=$system.OBJ.LoadDir("/tmp/whatsapp-sample","ck",.errors,1)' >/dev/null
classes=$(iris_run "$NAMESPACE" 'set a=0,b=0,c="" for  set c=$order(^oddDEF(c)) quit:c=""  do:$extract(c,1,20)="MondayRush.WhatsApp." $increment(a) do:$extract(c,1,16)="Sample.WhatsApp." $increment(b)' 'write !,"MR-CLASSES ",a," and ",b,!' | sed -n 's/^MR-CLASSES //p' | tr -d '\r')
other=$(iris_run "$NAMESPACE" 'write !,"MR-OTHER ",##class(%Dictionary.CompiledClass).%ExistsId("MondayRush.Api"),##class(%Dictionary.CompiledClass).%ExistsId("MondayRush.Setup"),##class(%Dictionary.CompiledClass).%ExistsId("MondayRush.Actions"),##class(%Dictionary.CompiledClass).%ExistsId("SC.Core.BP.SCDefaultProduction"),!' | sed -n 's/^MR-OTHER //p' | tr -d '\r')
[ "$other" = "0000" ] || fail "classes of Monday Rush or SCO are in the new namespace ($other)"
step "classes in the namespace: $classes (adapter and sample), none of Monday Rush or SCO"

step "create the credentials, the web application and start the production"
iris_step "Set up the sample" "$NAMESPACE" 'set sc=##class(Sample.WhatsApp.Setup).Run()' >/dev/null

# the stand-in has no other messages in this check
"$PYTHON" -I - "$MOCK_URL" <<'PY'
import json, sys, urllib.request
urllib.request.urlopen(urllib.request.Request(sys.argv[1] + "/api/clear", data=b"{}", headers={"Content-Type": "application/json"}), timeout=30).read()
PY

step "send one text through the operation to the stand-in"
iris_step "Send a text" "$NAMESPACE" 'set sc=##class(Sample.WhatsApp.Setup).Send("'$NUMBER'","Sample hello",.id)' >/dev/null

step "send one inbound message from the stand-in to the sample webhook"
"$PYTHON" -I "$ROOT/scripts/adapter-sample-check.py" "$MOCK_URL" "$BASE_URL" "$NUMBER" || exit 1

step "run the snippets of docs/WHATSAPP_ADAPTER.md as they are written"
"$PYTHON" -I "$ROOT/scripts/adapter-snippets.py" make "$ROOT/docs/WHATSAPP_ADAPTER.md" "$STAGE/Snippets.cls" || exit 1
rm -rf "$STAGE/sample" "$STAGE/MondayRush"
snippets=$STAGE
if command -v cygpath >/dev/null 2>&1; then snippets=$(cygpath -m "$STAGE"); fi
MSYS_NO_PATHCONV=1 compose exec -T -u root sco mkdir -p /tmp/whatsapp-snippets
compose cp "$snippets/Snippets.cls" sco:/tmp/whatsapp-snippets/Snippets.cls
MSYS_NO_PATHCONV=1 compose exec -T -u root sco chmod -R a+rX /tmp/whatsapp-snippets
"$PYTHON" -I - "$MOCK_URL" <<'PY'
import sys, urllib.request
urllib.request.urlopen(urllib.request.Request(sys.argv[1] + "/api/clear", data=b"{}", headers={"Content-Type": "application/json"}), timeout=30).read()
PY
iris_step "Load the snippets" "$NAMESPACE" 'set sc=$system.OBJ.LoadDir("/tmp/whatsapp-snippets","ck",.errors,1)' >/dev/null
iris_step "Run the snippets" "$NAMESPACE" 'set sc=##class(Sample.WhatsApp.Snippets).Run()' >/dev/null
sleep 3
"$PYTHON" -I "$ROOT/scripts/adapter-snippets.py" check "$MOCK_URL" || exit 1

echo "ADAPTER SAMPLE OK"
