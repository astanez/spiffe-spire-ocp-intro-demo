# Shared helpers for the install scripts. Source it, don't run it.
# Flags understood by every step script:
#   -y         do not ask for confirmation
#   --dry-run  oc apply --dry-run=server (validates against the API, changes nothing)

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config_for_ztwi/cluster.env
source "$ROOT/config_for_ztwi/cluster.env"

ASSUME_YES=0
DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    -y|--yes) ASSUME_YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,/^set /p' "$0" | sed 's/^# \{0,1\}//; /^set /d'; exit 0 ;;
  esac
done

if [[ -t 1 ]]; then G=$'\e[32m' Y=$'\e[33m' R=$'\e[31m' B=$'\e[1m' N=$'\e[0m'; else G= Y= R= B= N=; fi
step() { printf '\n%s==> %s%s\n' "$B" "$*" "$N"; }
ok()   { printf '  %s✔%s %s\n' "$G" "$N" "$*"; }
warn() { printf '  %s!%s %s\n' "$Y" "$N" "$*"; }
die()  { printf '  %s✘ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

confirm() {
  [[ $ASSUME_YES == 1 || $DRY_RUN == 1 ]] && return 0
  read -rp "  $* [y/N] " a
  [[ "$a" == "y" || "$a" == "Y" ]] || die "aborted by user"
}

apply() {   # apply <file|dir>
  local src="$ROOT/$1" mode=(-f)
  [[ -d "$src" ]] && mode=(-k)
  if [[ $DRY_RUN == 1 ]]; then
    # Server dry-run fails for objects in a namespace that does not exist yet; fall back to client-side.
    oc apply "${mode[@]}" "$src" --dry-run=server \
      || { warn "server dry-run failed (namespace not created yet?) - falling back to client-side validation"
           oc apply "${mode[@]}" "$src" --dry-run=client; }
  else
    oc apply "${mode[@]}" "$src"
  fi
}

require_login() {
  oc whoami >/dev/null 2>&1 || die "not logged in - run 'oc login' first"
  ok "logged in as $(oc whoami) on $(oc whoami --show-server)"
}

wait_for() {   # wait_for <timeout> <description> <command...>   - polls every 5s until command succeeds
  local timeout=$1 desc=$2; shift 2
  local start=$SECONDS
  printf '  … waiting for %s ' "$desc"
  until "$@" >/dev/null 2>&1; do
    (( SECONDS - start >= timeout )) && { echo; die "timeout after ${timeout}s waiting for $desc"; }
    printf '.'; sleep 5
  done
  echo; ok "$desc ($((SECONDS - start))s)"
}

exists() { oc get "$@" >/dev/null 2>&1; }

csv_succeeded() {
  local csv
  csv=$(oc -n "$OPERATOR_NS" get subscription "$OPERATOR_SUB" -o jsonpath='{.status.installedCSV}' 2>/dev/null)
  [[ -n "$csv" ]] && [[ "$(oc -n "$OPERATOR_NS" get csv "$csv" -o jsonpath='{.status.phase}' 2>/dev/null)" == "Succeeded" ]]
}

cr_ready() {   # cr_ready <kind>  - operand CR "cluster" has condition Ready=True
  [[ "$(oc get "$1" cluster -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" == "True" ]]
}

rollout() {   # rollout <namespace> <kind/name>
  wait_for "$TIMEOUT_ROLLOUT" "$2 to exist" exists -n "$1" "$2"
  oc -n "$1" rollout status "$2" --timeout="${TIMEOUT_ROLLOUT}s" || die "$2 did not become ready"
}

spire_server() {
  oc -n "$OPERATOR_NS" exec spire-server-0 -c spire-server -- \
    /spire-server "$@" -socketPath /tmp/spire-server/private/api.sock
}
