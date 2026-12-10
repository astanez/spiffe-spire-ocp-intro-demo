#!/usr/bin/env bash
# Step 0 - Pre-flight checks. READ-ONLY: changes nothing on the cluster.
# Exits non-zero if a blocking problem is found; warnings are informational.
set -uo pipefail
source "$(dirname "$0")/lib.sh" "$@"
FAIL=0
fail() { printf '  %s✘%s %s\n' "$R" "$N" "$*"; FAIL=1; }

step "Local tools"
for t in oc curl; do command -v $t >/dev/null && ok "$t: $(command -v $t)" || fail "$t not found"; done
command -v python3 >/dev/null && ok "python3 (used to pretty-print JSON in the playbook)" || warn "python3 not found (optional)"

step "Login and permissions"
require_login
[[ "$(oc auth can-i '*' '*' --all-namespaces 2>/dev/null)" == "yes" ]] && ok "cluster-admin" || fail "cluster-admin required (operator, CRDs, CSI driver, DaemonSets)"

step "Cluster"
oc get clusterversion version -o jsonpath='  OpenShift {.status.desired.version}{"\n"}' 2>/dev/null || warn "cannot read ClusterVersion"
apps=$(oc get ingresses.config/cluster -o jsonpath='{.spec.domain}' 2>/dev/null)
[[ "$apps" == "$APPS_DOMAIN" ]] && ok "apps domain $apps matches config_for_ztwi/cluster.env" \
  || fail "apps domain is '$apps' but config was prepared for '$APPS_DOMAIN' - see README 'Retarget to another cluster'"
ready=$(oc get nodes --no-headers 2>/dev/null | awk '$2=="Ready"' | wc -l | tr -d ' ')
total=$(oc get nodes --no-headers 2>/dev/null | wc -l | tr -d ' ')
[[ "$ready" == "$total" && "$total" -gt 0 ]] && ok "nodes Ready: $ready/$total" || warn "nodes Ready: $ready/$total (SPIRE agent runs on every node)"
oc get co --no-headers 2>/dev/null | awk '$3!="True" || $5=="True" {print}' | grep -q . \
  && warn "some ClusterOperators are not Available or are Degraded: oc get co" || ok "all ClusterOperators healthy"

step "Operator catalog"
if exists packagemanifest openshift-zero-trust-workload-identity-manager -n openshift-marketplace; then
  oc get packagemanifest openshift-zero-trust-workload-identity-manager -n openshift-marketplace \
    -o jsonpath='{range .status.channels[*]}  channel {.name}: {.currentCSV}{"\n"}{end}'
  oc get packagemanifest openshift-zero-trust-workload-identity-manager -n openshift-marketplace \
    -o jsonpath='{.status.channels[*].name}' | grep -qw stable-v1 && ok "channel stable-v1 available" || fail "channel stable-v1 not in catalog"
else
  fail "package openshift-zero-trust-workload-identity-manager not found (is the redhat-operators CatalogSource healthy?)"
fi

step "Pull secret (registry.redhat.io for SPIRE images)"
oc -n openshift-config get secret pull-secret -o jsonpath='{.data.\.dockerconfigjson}' 2>/dev/null | base64 -d 2>/dev/null \
  | grep -q 'registry.redhat.io' && ok "global pull secret contains registry.redhat.io" || warn "cannot confirm registry.redhat.io in global pull secret"

step "Storage (SPIRE server PVC, 1Gi RWO)"
def=$(oc get sc -o jsonpath='{range .items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")]}{.metadata.name} ({.provisioner}){"\n"}{end}')
[[ -n "$def" ]] && ok "default StorageClass: $def" || fail "no default StorageClass - set spec.persistence.storageClass in config_for_ztwi/01-ztwim/02-spire-server.yaml"
grep -qi nfs <<<"$def" && warn "default StorageClass is NFS: fine for a demo, not for production SQLite"

step "Existing installation"
oc get csv -A 2>/dev/null | grep -qi zero-trust-workload-identity && warn "a ZTWIM CSV already exists (install will reuse/upgrade it)" || ok "no ZTWIM CSV yet"
exists ns "$OPERATOR_NS" && warn "namespace $OPERATOR_NS already exists" || ok "namespace $OPERATOR_NS free"
exists ns "$DEMO_NS" && warn "namespace $DEMO_NS already exists" || ok "namespace $DEMO_NS free"
if oc get route -A -o jsonpath='{.items[*].spec.host}' 2>/dev/null | tr ' ' '\n' | grep -qx "$OIDC_HOST"; then
  exists route spire-oidc-discovery-provider -n "$OPERATOR_NS" && warn "route $OIDC_HOST exists (previous ZTWIM install)" \
    || fail "route host $OIDC_HOST is already used by another Route"
else
  ok "route host $OIDC_HOST free"
fi

step "Demo images (pulled by the cluster; checked from this workstation)"
arch=$(oc get nodes -o jsonpath='{.items[0].status.nodeInfo.architecture}' 2>/dev/null); arch=${arch:-amd64}
for img in ghcr.io/spiffe/spiffe-helper:0.12.1 registry.access.redhat.com/ubi9/python-312:latest; do
  oc image info --filter-by-os="linux/$arch" "$img" >/dev/null 2>&1 && ok "$img (linux/$arch)" || warn "$img not reachable from here - make sure the cluster can pull it (egress/proxy/mirror)"
done

echo
[[ $FAIL == 0 ]] && ok "${B}pre-flight passed${N}" || die "pre-flight found blocking problems (see ✘ above)"
