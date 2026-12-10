#!/usr/bin/env bash
# Deploy the SPIRE demo (namespace spire-demo), wait until every pod has its badge, run a smoke test
# and print the two URLs. Prerequisite: Zero Trust Workload Identity Manager (SPIRE) is installed.
# Usage: scripts/deploy.sh [-y]        (-y = do not ask)
set -euo pipefail
cd "$(dirname "$0")/.."
NS=spire-demo
ok()   { printf '  \033[32m✔\033[0m %s\n' "$*"; }
die()  { printf '  \033[31m✘ %s\033[0m\n' "$*" >&2; exit 1; }
step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
waitfor() {  # waitfor <seconds> <description> <command...>
  local t=$1 d=$2; shift 2; local s=$SECONDS; printf '  … %s ' "$d"
  until "$@" >/dev/null 2>&1; do (( SECONDS - s >= t )) && { echo; die "timeout: $d"; }; printf '.'; sleep 3; done; echo; ok "$d"
}

step "Pre-checks"
oc whoami >/dev/null 2>&1 || die "not logged in - run 'oc login' first"
ok "logged in as $(oc whoami)"
[[ "$(oc get spireserver cluster -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" == "True" ]] \
  || die "SPIRE is not Ready (spireserver/cluster). Install Zero Trust Workload Identity Manager first."
ok "SPIRE is ready"
oc get csidriver csi.spiffe.io >/dev/null 2>&1 || die "SPIFFE CSI driver csi.spiffe.io not found"
ok "SPIFFE CSI driver present"

if [[ "${1:-}" != "-y" ]]; then
  read -rp "  Create namespace $NS, ClusterSPIFFEID spire-demo, ClusterRole spire-demo-node-reader, frontend + backend + intruder and 2 Routes? [y/N] " a
  [[ "$a" == y || "$a" == Y ]] || die "aborted"
fi

step "Apply config/"
oc apply -k config

step "Wait for the pods and their badges"
for d in backend frontend intruder; do oc -n $NS rollout status deploy/$d --timeout=300s; done
for d in backend frontend intruder; do
  waitfor 120 "$d holds its X.509-SVID" oc -n $NS exec deploy/$d -c app -- test -s /certs/svid.pem
done

step "Smoke test (one check per step, three for step 4)"
api() { oc -n $NS exec deploy/frontend -c app -- python -c "
import json, urllib.request as u
req = u.Request('http://127.0.0.1:8080$1', method='$2', data=b'' if '$2' == 'POST' else None)
d = json.load(u.urlopen(req, timeout=20)); print($3)"; }
agent=$(api /api/state GET "d['node'].get('agentId')")
[[ "$agent" == spiffe://* ]] && ok "step 1: agent ID $agent" || printf '  \033[33m!\033[0m step 1: web app cannot read the node UID (check ClusterRole spire-demo-node-reader)\n'
ids=$(api /api/backend GET "d['svid']['spiffeId'] if d.get('ok') else d.get('error')")
[[ "$ids" == */sa/backend ]] && ok "step 2: frontend and backend hold badges (backend = $ids)" || die "step 2: backend identity not readable: $ids"
res=$(api /api/call POST "d.get('status'), d['ok']")
[[ "$res" == "200 True" ]] && ok "step 3: mTLS frontend -> backend works (HTTP 200)" || die "step 3: mTLS call failed: $res"
try() { oc -n $NS exec deploy/frontend -c app -- python -c "
import json, urllib.request as u
r = u.Request('http://127.0.0.1:8080/api/intruder', method='POST', data=json.dumps({'mode': '$1'}).encode())
d = json.load(u.urlopen(r, timeout=40)); print(d.get('who'), d.get('status'), d['ok'])"; }
[[ "$(try valid)" == "Intruder 403 False" ]]  && ok "step 4: intruder with its valid badge -> HTTP 403"    || die "step 4: intruder (valid badge) was not blocked"
[[ "$(try fake)"  == "Intruder None False" ]] && ok "step 4: intruder with a faked badge  -> refused"     || die "step 4: intruder (faked badge) was not refused"
[[ "$(try none)"  == "Intruder None False" ]] && ok "step 4: intruder without a badge     -> refused"     || die "step 4: intruder (no badge) was not refused"

step "Open in the browser"
echo "  Frontend: https://$(oc -n $NS get route frontend -o jsonpath='{.spec.host}')"
echo "  Intruder: https://$(oc -n $NS get route intruder -o jsonpath='{.spec.host}')"
ok "ready - follow PLAYBOOK.md"
