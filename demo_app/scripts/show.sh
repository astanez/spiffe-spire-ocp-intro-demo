#!/usr/bin/env bash
# Presenter helper: shows the terminal side of each demo step. READ-ONLY, changes nothing.
# Usage: scripts/show.sh 1|2|3|4
#   1  node attestation    2  frontend + backend: configuration and attestation    3  how mTLS is built    4  intruder
set -uo pipefail
NS=spire-demo
SPIRE_NS=zero-trust-workload-identity-manager
TD=epyc-ocp.laukaz.org
B=$'\033[1m'; D=$'\033[2m'; N=$'\033[0m'
title() { printf '\n%s━━ %s%s\n' "$B" "$*" "$N"; }
say()   { printf '%s▸ %s%s\n' "$B" "$*" "$N"; }
run()   { printf '%s$ %s%s\n' "$D" "$*" "$N"; eval "$@"; echo; }
spire() { oc -n $SPIRE_NS exec spire-server-0 -c spire-server -- /spire-server "$@" -socketPath /tmp/spire-server/private/api.sock; }
pod()   { oc -n $NS get pod -l app="$1" -o jsonpath='{.items[0].metadata.name}'; }

case "${1:-}" in
1)
  title "Step 1 · Node attestation"
  say "1.1  Kubernetes gives the SPIRE agent a signed ticket: only for spire-server, valid 2 hours"
  run "oc -n $SPIRE_NS get ds spire-agent -o jsonpath='{.spec.template.spec.volumes[?(@.name==\"spire-token\")].projected.sources[0].serviceAccountToken}'; echo"
  say "1.2–1.4  The server checks it with Kubernetes and accepts only the spire-agent service account"
  run "oc -n $SPIRE_NS get cm spire-server -o jsonpath='{.data.server\\.conf}' | python3 -c 'import sys,json; c=json.load(sys.stdin)[\"plugins\"][\"NodeAttestor\"][0][\"k8s_psat\"][\"plugin_data\"][\"clusters\"][0]; print(json.dumps(c, indent=1))'"
  say "1.5  Result: the agent has its own ID, and it ends with the node's UID"
  run "spire agent list"
  run "oc get nodes -o custom-columns=NODE:.metadata.name,UID:.metadata.uid"
  ;;
2)
  title "Step 2 · Frontend and backend: configuration and attestation"
  say "2.1  Configuration: same recipe, only the service account differs"
  run "oc -n $NS get deploy frontend backend -o custom-columns='APP:.metadata.name,SERVICE ACCOUNT:.spec.template.spec.serviceAccountName,LABEL:.spec.template.metadata.labels.spire-demo/identity,SOCKET VOLUME:.spec.template.spec.volumes[0].csi.driver,SIDECAR:.spec.template.spec.containers[0].name'"
  say "2.2  The rule: name = namespace + service account"
  run "oc get clusterspiffeid spire-demo -o jsonpath='{.spec.spiffeIDTemplate}{\"\\n\"}'"
  say "2.3–2.4  The pod asks, the agent checks the pod with the kubelet. SPIRE pinned one entry to each pod (pod UID) and node (parent = agent)"
  run "spire entry show -spiffeID spiffe://$TD/ns/$NS/sa/frontend | grep -E 'SPIFFE ID|Parent ID|Selector|X509-SVID TTL'"
  run "spire entry show -spiffeID spiffe://$TD/ns/$NS/sa/backend | grep -E 'SPIFFE ID|Parent ID|Selector'"
  run "oc -n $NS get pods -l 'app in (frontend,backend)' -o custom-columns=POD:.metadata.name,UID:.metadata.uid"
  say "2.5  Both received their badge over the socket, in memory, with no secret involved"
  run "oc -n $NS logs deploy/frontend -c spiffe-helper | grep -E 'Received update' | tail -1"
  run "oc -n $NS logs deploy/backend -c spiffe-helper | grep -E 'Received update' | tail -1"
  run "oc -n $NS get secrets -o custom-columns=NAME:.metadata.name,TYPE:.type"
  ;;
3)
  title "Step 3 · How mTLS is built"
  say "Each side holds: its badge (svid.pem), its key (svid_key.pem), and whom it trusts (svid_bundle.pem)"
  run "oc -n $NS exec deploy/frontend -c app -- ls -l /certs"
  say "The backend allows exactly one identity"
  run "oc -n $NS get deploy backend -o jsonpath='{.spec.template.spec.containers[?(@.name==\"app\")].env[0].value}{\"\\n\"}'"
  say "What the backend saw (press 'Connect frontend → backend' in the web app first)"
  run "oc -n $NS logs deploy/backend -c app --tail=4"
  ;;
4)
  title "Step 4 · The intruder is blocked"
  say "Same image and code as the frontend. Only the service account differs"
  run "oc -n $NS get deploy frontend intruder -o custom-columns='APP:.metadata.name,SERVICE ACCOUNT:.spec.template.spec.serviceAccountName,IMAGE:.spec.template.spec.containers[1].image,CODE:.spec.template.spec.containers[1].command[2]'"
  say "So SPIRE gives it a real badge, with its own name"
  run "spire entry show -spiffeID spiffe://$TD/ns/$NS/sa/intruder | grep -E 'SPIFFE ID|Selector'"
  say "The backend's verdicts (press the three buttons in card 4 first): DENY = valid badge, wrong name · BLOCK = no or forged badge"
  run "oc -n $NS logs deploy/backend -c app --tail=6"
  run "oc -n $NS get pod -l app=intruder -o custom-columns=INTRUDER_POD:.metadata.name,IP:.status.podIP"
  ;;
*)
  sed -n '2,4p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
