# SPIRE on OpenShift: Simple 3-Step Demo

A self-contained demo for an audience with no prior knowledge of SPIRE. A small web app (frontend + backend) shows
SPIRE live in three steps:

1. **Node attestation**: the SPIRE agent proves which node it runs on
2. **Frontend and backend: configuration and attestation**: same recipe, each gets its own badge
3. **How mTLS is built**: both show their badge, both check, then they talk encrypted

| File | Purpose |
|---|---|
| [spire-demo-guide.html](spire-demo-guide.html) | Click-through presentation. → walks each step sub-step by sub-step. Published at https://claude.ai/artifact/3Peb2WmQHwjN5AezpXJGjr |
| [PLAYBOOK.md](PLAYBOOK.md) | Presenter script: what to show, say and run per sub-step |
| `config/` | Everything that is deployed (`oc apply -k config`) |
| `scripts/deploy.sh` | Deploy, wait for badges, one smoke-test check per step, print the URL |
| `scripts/show.sh 1…3` | The terminal part of each step (read-only) |
| `scripts/cleanup.sh` | Remove the demo |

## What gets deployed (namespace `spire-demo`)

| Object | Role |
|---|---|
| `ClusterSPIFFEID spire-demo` | The rule: `spiffe://<trust domain>/ns/<namespace>/sa/<service account>`, badge lifetime 10 min |
| `Deployment backend` (sa `backend`) | mTLS-only API. `/orders` only for `…/sa/frontend`, `/whoami` tells any SPIRE-authenticated caller who it is |
| `Deployment frontend` (sa `frontend`) + Route | Web app with three cards, one per step |
| `Deployment intruder` (sa `intruder`) + Route | **Same image and code** as the frontend, only the service account differs. Card 4 of the frontend app lets it try three times: valid badge → 403, faked badge → refused, no badge → refused |
| `ClusterRole/-Binding spire-demo-node-reader` | Read-only `get nodes`, so card 1 can show the node UID and agent ID (frontend and intruder) |
| `ConfigMap spire-demo-app` | App code and the `spiffe-helper` config |

Every pod has two containers:
- `spiffe-helper` fetches the badge from the SPIRE agent socket (CSI driver `csi.spiffe.io`) into `/certs`, a memory-only volume.
- `app` is Python using only the standard library.

Images: `ghcr.io/spiffe/spiffe-helper:0.12.1` and `registry.access.redhat.com/ubi9/python-312`.

Both deployments use `strategy: Recreate` because the single node is at its 250-pod limit, and `enableServiceLinks: false`
so that Kubernetes doesn't inject `BACKEND_PORT=tcp://…` into the pods.

## Run

```bash
bash scripts/deploy.sh
```

It prints two URLs (frontend and intruder) and checks all three intruder attempts are blocked. Then follow
[PLAYBOOK.md](PLAYBOOK.md). Afterwards:

```bash
bash scripts/cleanup.sh
```

## Prerequisites

- Zero Trust Workload Identity Manager (SPIRE) installed and Ready. On this cluster: trust domain `epyc-ocp.laukaz.org`, cluster name `epyc-ocp`.
- `oc` logged in with rights to create a namespace and cluster-scoped objects.

## What was tested

- **The simplified app, locally against simulated SPIRE badges:**
  - card 2 reads the backend's identity over mTLS;
  - step 3 returns HTTP 200 over TLSv1.3;
  - it also works with the clashing `BACKEND_PORT` variable set the way Kubernetes sets it.
- **The config:** a server-side dry run against the cluster passed for every object.
- **`show.sh 1`, `2` and `3`, read-only against the running demo:** the live entries show `Selector k8s:pod-uid:…` matching the pod UIDs, `Parent ID` = the node's agent, and a TTL of 600 s.
- **The presentation:** checked in a browser, including the step-by-step highlighting.
- **Not yet run on the cluster:** the simplified version itself. `deploy.sh` checks it there.
