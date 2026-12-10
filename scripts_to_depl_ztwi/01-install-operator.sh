#!/usr/bin/env bash
# Step 1 - Install the Zero Trust Workload Identity Manager operator via OLM.
# Creates: Namespace, OperatorGroup, Subscription (channel stable-v1).
# Waits until the CSV is Succeeded and the operator CRDs are Established.
# Usage: 01-install-operator.sh [-y] [--dry-run]
set -euo pipefail
source "$(dirname "$0")/lib.sh" "$@"

step "Step 1: install operator into namespace $OPERATOR_NS"
require_login
confirm "Install the ZTWIM operator (Subscription $OPERATOR_SUB, channel stable-v1)?"

apply config_for_ztwi/00-operator
[[ $DRY_RUN == 1 ]] && { ok "dry-run complete - nothing changed"; exit 0; }

wait_for "$TIMEOUT_CSV" "InstallPlan / CSV to be created" \
  bash -c "[[ -n \"\$(oc -n $OPERATOR_NS get subscription $OPERATOR_SUB -o jsonpath='{.status.installedCSV}')\" ]]"
wait_for "$TIMEOUT_CSV" "CSV phase Succeeded" csv_succeeded

for crd in zerotrustworkloadidentitymanagers.operator.openshift.io spireservers.operator.openshift.io \
           spireagents.operator.openshift.io spiffecsidrivers.operator.openshift.io \
           spireoidcdiscoveryproviders.operator.openshift.io clusterspiffeids.spire.spiffe.io; do
  oc wait --for=condition=Established "crd/$crd" --timeout=120s >/dev/null && ok "CRD $crd"
done

step "Result"
oc -n "$OPERATOR_NS" get csv
oc -n "$OPERATOR_NS" get pods
ok "operator installed - next: scripts_to_depl_ztwi/02-deploy-spire.sh"
