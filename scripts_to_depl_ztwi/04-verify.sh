#!/usr/bin/env bash
# Step 4 - Status report of operator, SPIRE and demo. READ-ONLY: changes nothing.
set -uo pipefail
source "$(dirname "$0")/lib.sh" "$@"
require_login

step "Operator";              oc -n "$OPERATOR_NS" get subscription,csv
step "Operand CRs (Ready)"
for k in zerotrustworkloadidentitymanager spireserver spireagent spiffecsidriver spireoidcdiscoveryprovider; do
  cr_ready "$k" && ok "$k/cluster" || warn "$k/cluster not Ready: oc get $k cluster -o yaml"
done
step "SPIRE workloads";       oc -n "$OPERATOR_NS" get sts,ds,deploy,pods,pvc,route
step "SPIRE server health";   spire_server healthcheck
step "Attested agents";       spire_server agent list | grep 'SPIFFE ID'
step "Trust bundle ConfigMap"; oc -n "$OPERATOR_NS" get configmap spire-bundle
step "CSI driver";            oc get csidriver csi.spiffe.io --show-labels
step "ClusterSPIFFEIDs";      oc get clusterspiffeids
step "OIDC discovery"
curl -sk "https://$OIDC_HOST/.well-known/openid-configuration"; echo
if exists ns "$DEMO_NS"; then
  step "Demo pods";           oc -n "$DEMO_NS" get pods
  step "Demo identities";     spire_server entry show | grep "ns/$DEMO_NS" | sort -u
fi
