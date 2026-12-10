# OpenShift Zero Trust Workload Identity: Demo Kit

## 1. What this is

Every workload on OpenShift gets an **ID badge** (a SPIFFE ID in a short-lived X.509 certificate) instead of a password.
This kit installs the Red Hat **Zero Trust Workload Identity Manager** (SPIFFE/SPIRE) and a small demo app:
a frontend and a backend that talk over mTLS, plus an intruder that gets blocked.

- Basics, read first: [SPIRE concepts](https://spiffe.io/docs/latest/spire-about/spire-concepts/)
- Architecture map: https://claude.ai/artifact/HXEvMHSQiZPodjja1Znpzo
- Presentation for the audience: [SPIRE in 15 Minutes](https://claude.ai/artifact/3Peb2WmQHwjN5AezpXJGjr) (also `demo/spire-demo-guide.html`)

| Folder | Content |
|---|---|
| `scripts_to_depl_ztwi/` | Install scripts for the operator and SPIRE (section 2) |
| `config_for_ztwi/` | Their configuration: `cluster.env` and `00-operator/`, `01-ztwim/` (plus older demo variants `02-…` to `04-…`) |
| `demo/` | The demo app, its install script and the presenter material (sections 3 and 4) |
| `OLD/` | Earlier guides and playbooks, for reference only |

All commands below run from the kit folder:

```bash
cd /Users/yyeryomi/Downloads/claude_workspace/zero-trust-wl-ident-mgmt
```

---

## 2. Install Zero Trust Workload Identity Manager and the SPIFFE/SPIRE infrastructure

**Prerequisites:**
- `oc` logged in as **cluster-admin**.
- The values in `config_for_ztwi/cluster.env` match the cluster. Today they are set for `apps.epyc-ocp.laukaz.org`, trust domain `epyc-ocp.laukaz.org` and cluster name `epyc-ocp`.

Every script asks before it changes anything. `-y` skips the questions, `--dry-run` only validates, and `--help` explains the script.

**Step 2.1 · Pre-flight (read-only).** Checks permissions, the apps domain, the operator catalog, the pull secret, storage and the images.

```bash
bash scripts_to_depl_ztwi/00-preflight.sh
```

**Step 2.2 · Install the operator.** Creates the namespace, OperatorGroup and Subscription (`stable-v1`), then waits until the operator is ready.

```bash
bash scripts_to_depl_ztwi/01-install-operator.sh
```

**Step 2.3 · Deploy SPIRE.** Applies the five operator resources in order and waits for each one:

| Resource | Deploys |
|---|---|
| `ZeroTrustWorkloadIdentityManager` | trust domain and cluster name |
| `SpireServer` | the SPIRE server, i.e. the CA that signs every badge |
| `SpireAgent` | one SPIRE agent per node |
| `SpiffeCSIDriver` | the CSI driver that mounts the agent socket into pods |
| `SpireOIDCDiscoveryProvider` | the public keys for JWT tokens |

```bash
bash scripts_to_depl_ztwi/02-deploy-spire.sh
```

**Step 2.4 · Verify (read-only).**

```bash
bash scripts_to_depl_ztwi/04-verify.sh
```

```bash
bash scripts_to_depl_ztwi/spire.sh healthcheck
```

Expected: all operator resources Ready, `Server is healthy.`, and one attested agent per node.

> `install-all.sh` also runs `03-deploy-demo-app.sh`, which deploys an **older** demo (`config_for_ztwi/02-demo-app`).
> For this demo, use steps 2.1–2.4 and then section 3.
>
> Remove everything, including SPIRE and the operator: `bash scripts_to_depl_ztwi/99-uninstall.sh --all`

---

## 3. Install the demo app (frontend, backend and intruder)

**Prerequisite:** section 2 is done (SPIRE is Ready).

```bash
bash demo/scripts/deploy.sh
```

The script creates namespace `spire-demo`, waits until every pod has its badge, runs a smoke test and prints two URLs.

| Pod | Service account → SPIFFE ID | Role |
|---|---|---|
| `frontend` + Route | `…/ns/spire-demo/sa/frontend` | Web app with the four demo cards. Calls the backend over mTLS. |
| `backend` | `…/ns/spire-demo/sa/backend` | mTLS-only API. Its allow-list contains only `…/sa/frontend`. |
| `intruder` + Route | `…/ns/spire-demo/sa/intruder` | Same image and code as the frontend, only another service account. Gets blocked. |

The smoke test checks:
- step 1: the agent ID is readable;
- step 2: frontend and backend hold their badges;
- step 3: frontend → backend returns HTTP 200;
- step 4: the intruder with its valid badge gets 403, and with a faked badge or no badge it is refused.

The two URLs it prints:
- Frontend: `https://frontend-spire-demo.apps.epyc-ocp.laukaz.org`
- Intruder: `https://intruder-spire-demo.apps.epyc-ocp.laukaz.org`

Details on the deployed objects are in [demo/README.md](demo/README.md). To remove the demo (SPIRE stays):

```bash
bash demo/scripts/cleanup.sh
```

---

## 4. Demo time

The full presenter script, with what to show, run and say per sub-step, is in [demo/PLAYBOOK.md](demo/PLAYBOOK.md). Here is the short version.

**Open beforehand:**
1. the frontend app. Find the link in the spire-demo/networking/routes. Take a look at the SPIFFE/SPIFE Intro and then at steps on the main app page.  
2. a terminal in the kit folder, with a large font

### 4.1 The SPIFFE/SPIRE infrastructure (about 3 min)

Show that SPIRE is running, and what the SPIRE agent on the node knows about itself.

| Show | Command | What the audience sees |
|---|---|---|
| The SPIRE parts | `oc -n zero-trust-workload-identity-manager get pods` | server, one agent per node, CSI driver, OIDC provider |
| The attested agent | `bash scripts_to_depl_ztwi/spire.sh agent list` | the agent ID `…/spire/agent/k8s_psat/epyc-ocp/<node UID>` |
| What Kubernetes confirmed about it | `bash scripts_to_depl_ztwi/spire.sh agent show -spiffeID "$(bash scripts_to_depl_ztwi/spire.sh agent list \| awk '/SPIFFE ID/{print $4; exit}')"` | selectors: node name and UID, service account `spire-agent`, cluster |
| The agent re-proves itself | `oc -n zero-trust-workload-identity-manager logs ds/spire-agent --since=2h \| grep "reattested node"` | about every 30 min, with a fresh Kubernetes token |
| The badges it renews for the demo | `oc -n zero-trust-workload-identity-manager logs ds/spire-agent --since=30m \| grep spire-demo` | `Renewing X509-SVID … sa/frontend`, about every 5 min per pod |

### 4.2 The app: frontend, backend and intruder (about 10 min)

Work through the four cards of the frontend app. After each card, `demo/scripts/show.sh <n>` shows the same thing in the terminal (read-only).

| Card | What the audience sees | Terminal |
|---|---|---|
| **1 · Node attestation** | Node, node UID and agent ID. The node proved itself with a Kubernetes-signed token before any pod got a badge. | `bash demo/scripts/show.sh 1` |
| **2 · Three pods: Frontend, Backend and Intruder** | The same recipe for all three: service account, label, CSI socket, sidecar. Each pod has its own entry (`k8s:pod-uid:…`), its SPIFFE ID and a round clock. The badge lasts 10 min and is renewed at the dot (about 50 %). | `bash demo/scripts/show.sh 2` |
| **3 · Build mTLS between Frontend and Backend** | Click **Connect**. The ladder lights up: the backend shows its badge, the frontend checks it, the frontend shows its badge, the backend checks it and its allow-list, then TLS 1.3 and HTTP 200 | `bash demo/scripts/show.sh 3` |
| **4 · Build mTLS between Intruder and Backend** | Three attempts, each made by the intruder pod: **valid badge** → HTTP 403 (wrong name) · **faked badge** → refused (not signed by SPIRE) · **no badge** → refused | `bash demo/scripts/show.sh 4` |

**Three messages to end with:**
1. The node is proven first: Kubernetes vouches for the SPIRE agent.
2. No secret in the app: a pod gets its badge because of who it is (namespace + service account).
3. Both sides check every time: mTLS with SPIFFE IDs. Same network and same code still don't get the intruder in.
