#!/usr/bin/env bash
# Uninstall, in reverse order. DESTRUCTIVE - asks before each stage (use -y to skip prompts).
#   99-uninstall.sh            remove the demo app and the showcase only
#   99-uninstall.sh --all      also remove SPIRE operands and the operator (CRDs kept)
#   99-uninstall.sh --all --crds   also remove the CRDs
set -euo pipefail
source "$(dirname "$0")/lib.sh" "$@"
require_login

if exists ns spiffe-db || exists clusterspiffeid spiffe-db; then
  step "Remove database demo (spiffe-db, ClusterSPIFFEID spiffe-db)"
  confirm "Delete namespace spiffe-db and ClusterSPIFFEID spiffe-db?"
  oc delete -k "$ROOT/config_for_ztwi/04-spiffe-db" --ignore-not-found --wait=true
fi

if exists ns spire-showcase || exists clusterspiffeid spire-showcase; then
  step "Remove showcase (spire-showcase, ClusterSPIFFEID spire-showcase)"
  confirm "Delete namespace spire-showcase and ClusterSPIFFEID spire-showcase?"
  oc delete -k "$ROOT/config_for_ztwi/03-spire-showcase" --ignore-not-found --wait=true
fi

step "Remove demo app ($DEMO_NS, ClusterSPIFFEID ztwim-demo)"
confirm "Delete namespace $DEMO_NS and ClusterSPIFFEID ztwim-demo?"
oc delete -k "$ROOT/config_for_ztwi/02-demo-app" --ignore-not-found --wait=true

[[ " $* " == *" --all "* ]] || { ok "demo removed (SPIRE and operator kept)"; exit 0; }

step "Remove SPIRE operands (every workload identity on the cluster stops renewing!)"
confirm "Delete SPIRE (SpireOIDCDiscoveryProvider, SpiffeCSIDriver, SpireAgent, SpireServer, ZTWIM)?"
for f in 05-spire-oidc-discovery-provider 04-spiffe-csi-driver 03-spire-agent 02-spire-server 01-ztwim-manager; do
  oc delete -f "$ROOT/config_for_ztwi/01-ztwim/$f.yaml" --ignore-not-found --wait=true
done
oc -n "$OPERATOR_NS" delete pvc --all --ignore-not-found

step "Remove operator"
confirm "Delete Subscription, CSV and namespace $OPERATOR_NS?"
csv=$(oc -n "$OPERATOR_NS" get subscription "$OPERATOR_SUB" -o jsonpath='{.status.installedCSV}' 2>/dev/null || true)
oc -n "$OPERATOR_NS" delete subscription "$OPERATOR_SUB" --ignore-not-found
[[ -n "$csv" ]] && oc -n "$OPERATOR_NS" delete csv "$csv" --ignore-not-found
oc delete -k "$ROOT/config_for_ztwi/00-operator" --ignore-not-found

if [[ " $* " == *" --crds "* ]]; then
  step "Remove CRDs"
  crds=$(oc get crd -o name | grep -E 'spire\.spiffe\.io|(zerotrustworkloadidentitymanagers|spireservers|spireagents|spiffecsidrivers|spireoidcdiscoveryproviders)\.operator\.openshift\.io' || true)
  echo "$crds"
  confirm "Delete the CRDs listed above?"
  [[ -n "$crds" ]] && oc delete $crds
fi
ok "uninstall complete"
