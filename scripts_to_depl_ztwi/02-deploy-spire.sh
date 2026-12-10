#!/usr/bin/env bash
# Step 2 - Deploy SPIRE through the operator CRs, in dependency order, waiting for each to be Ready:
#   2.1 ZeroTrustWorkloadIdentityManager  (trust domain - required by all others)
#   2.2 SpireServer                       (StatefulSet spire-server)
#   2.3 SpireAgent                        (DaemonSet spire-agent)
#   2.4 SpiffeCSIDriver                   (DaemonSet spire-spiffe-csi-driver)
#   2.5 SpireOIDCDiscoveryProvider        (Deployment + Route)
# Then runs SPIRE health checks.
# Usage: 02-deploy-spire.sh [-y] [--dry-run]     (--dry-run needs step 1 done, for the CRDs)
set -euo pipefail
source "$(dirname "$0")/lib.sh" "$@"

step "Step 2: deploy SPIRE (trust domain $TRUST_DOMAIN)"
require_login
[[ $DRY_RUN == 1 ]] || csv_succeeded || die "operator not installed/ready - run scripts_to_depl_ztwi/01-install-operator.sh first"
confirm "Deploy SPIRE with trust domain '$TRUST_DOMAIN'? (cannot be changed later without re-issuing all identities)"

deploy() {   # deploy <file> <kind> [<workload-kind/name>]
  step "$1"
  apply "config_for_ztwi/01-ztwim/$1"
  [[ $DRY_RUN == 1 ]] && return
  if [[ "$2" == zerotrustworkloadidentitymanager ]]; then
    # Its Ready condition aggregates all operands, so it only turns True at the very end.
    wait_for 60 "$2/cluster to exist" exists "$2" cluster
    return 0
  fi
  wait_for "$TIMEOUT_OPERAND" "$2/cluster Ready=True" cr_ready "$2"
  [[ -n "${3:-}" ]] && rollout "$OPERATOR_NS" "$3"
  return 0
}

deploy 01-ztwim-manager.yaml                 zerotrustworkloadidentitymanager
deploy 02-spire-server.yaml                  spireserver                 statefulset/spire-server
deploy 03-spire-agent.yaml                   spireagent                  daemonset/spire-agent
deploy 04-spiffe-csi-driver.yaml             spiffecsidriver             daemonset/spire-spiffe-csi-driver
deploy 05-spire-oidc-discovery-provider.yaml spireoidcdiscoveryprovider  deployment/spire-spiffe-oidc-discovery-provider
[[ $DRY_RUN == 1 ]] && { ok "dry-run complete - nothing changed"; exit 0; }

step "Health checks"
spire_server healthcheck && ok "SPIRE server healthy"
desired=$(oc -n "$OPERATOR_NS" get ds spire-agent -o jsonpath='{.status.desiredNumberScheduled}')
wait_for 180 "$desired SPIRE agents attested" \
  bash -c "[[ \$(oc -n $OPERATOR_NS exec spire-server-0 -c spire-server -- /spire-server agent list -socketPath /tmp/spire-server/private/api.sock 2>/dev/null | grep -c 'SPIFFE ID') -ge $desired ]]"
oc get csidriver csi.spiffe.io -o jsonpath='{.metadata.labels.security\.openshift\.io/csi-ephemeral-volume-profile}' | grep -qx restricted \
  && ok "CSI driver csi.spiffe.io usable by restricted pods"
host=$(oc -n "$OPERATOR_NS" get route spire-oidc-discovery-provider -o jsonpath='{.spec.host}')
wait_for 120 "OIDC discovery https://$host" curl -skf "https://$host/.well-known/openid-configuration"
wait_for "$TIMEOUT_OPERAND" "zerotrustworkloadidentitymanager/cluster Ready=True (all operands)" cr_ready zerotrustworkloadidentitymanager
oc get zerotrustworkloadidentitymanager cluster -o jsonpath='{range .status.operands[*]}  {.kind}: ready={.ready}{"\n"}{end}' 2>/dev/null || true

step "Result"
oc -n "$OPERATOR_NS" get pods -o wide
ok "SPIRE deployed - next: scripts_to_depl_ztwi/03-deploy-demo-app.sh"
