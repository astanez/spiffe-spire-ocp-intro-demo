#!/usr/bin/env bash
# Remove the SPIRE demo: namespace spire-demo, ClusterSPIFFEID spire-demo, ClusterRole/-Binding spire-demo-node-reader.
# SPIRE itself (Zero Trust Workload Identity Manager) is NOT touched.
set -euo pipefail
cd "$(dirname "$0")/.."
read -rp "Delete the SPIRE demo (namespace spire-demo and its cluster-scoped objects)? [y/N] " a
[[ "$a" == y || "$a" == Y ]] || exit 0
oc delete -k config --ignore-not-found --wait=true
echo "demo removed"
