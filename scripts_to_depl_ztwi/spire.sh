#!/usr/bin/env bash
# Run the spire-server CLI inside the spire-server-0 pod (nothing is installed locally).
# Works from any shell, unlike the 'spire' shell function, which exists only in the terminal where it was defined.
# Examples:
#   scripts_to_depl_ztwi/spire.sh healthcheck
#   scripts_to_depl_ztwi/spire.sh agent list
#   scripts_to_depl_ztwi/spire.sh entry show
#   scripts_to_depl_ztwi/spire.sh bundle show
set -euo pipefail
NS=${NS:-zero-trust-workload-identity-manager}
[[ $# -gt 0 ]] || { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
exec oc -n "$NS" exec spire-server-0 -c spire-server -- \
  /spire-server "$@" -socketPath /tmp/spire-server/private/api.sock
