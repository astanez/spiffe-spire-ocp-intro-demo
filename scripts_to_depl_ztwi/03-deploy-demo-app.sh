#!/usr/bin/env bash
# Step 3 - Deploy the demo workloads (namespace ztwim-demo) and run a smoke test:
#   frontend -> backend   expect 200   (allowed SPIFFE ID)
#   rogue    -> backend   expect 403   (valid identity, not authorized)
#   rogue    -> backend   expect TLS rejection without an SVID
# Usage: 03-deploy-demo-app.sh [-y] [--dry-run]    (--dry-run needs step 2 done, for the CRDs)
set -euo pipefail
source "$(dirname "$0")/lib.sh" "$@"

step "Step 3: deploy demo app into namespace $DEMO_NS"
require_login
[[ $DRY_RUN == 1 ]] || cr_ready spireserver || die "SPIRE not ready - run scripts_to_depl_ztwi/02-deploy-spire.sh first"
confirm "Create namespace $DEMO_NS, ClusterSPIFFEID ztwim-demo and the backend/frontend/rogue deployments?"

apply config_for_ztwi/02-demo-app
[[ $DRY_RUN == 1 ]] && { ok "dry-run complete - nothing changed"; exit 0; }

for d in backend frontend rogue; do rollout "$DEMO_NS" "deployment/$d"; done
for d in backend frontend rogue; do
  wait_for 120 "$d received its X.509-SVID" oc -n "$DEMO_NS" exec "deploy/$d" -c app -- test -s /certs/svid.pem
done
wait_for 60 "frontend received its JWT-SVID" oc -n "$DEMO_NS" exec deploy/frontend -c app -- test -s /certs/jwt_svid.token

step "Registration entries created by spire-controller-manager"
spire_server entry show | grep "ns/$DEMO_NS" | sort -u

step "Smoke test"
client() { oc -n "$DEMO_NS" exec "deploy/$1" -c app -- python /app/client.py "${@:2}" backend 8443 2>&1 || true; }
out=$(client frontend);          grep -q "200 OK"    <<<"$out" && ok "frontend -> backend: 200 OK"            || { echo "$out"; die "frontend call failed"; }
out=$(client rogue);             grep -q "403"       <<<"$out" && ok "rogue    -> backend: 403 Forbidden"     || { echo "$out"; die "rogue was not denied with 403"; }
out=$(client rogue --no-cert);   grep -q "REJECTED"  <<<"$out" && ok "no SVID  -> backend: TLS rejected"      || { echo "$out"; die "no-cert call was not rejected"; }

step "Result"
oc -n "$DEMO_NS" get pods
ok "demo ready - follow 02-demo-playbook.md"
