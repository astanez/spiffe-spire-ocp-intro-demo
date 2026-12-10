# SPIRE on OpenShift: Demo Playbook (3 steps, about 12 minutes)

**Audience:** no prior knowledge of SPIRE · **Namespace:** `spire-demo`

**The one idea to land:** every workload gets an **ID badge** automatically. Both sides of a connection show it and check
it, and nobody handles a password.

| Time | Step | Screen |
|---|---|---|
| 0:00 – 1:30 | Intro: the badge | Presentation, top |
| 1:30 – 4:30 | **1 · Node attestation** | Presentation step 1 → web app card 1 → `show.sh 1` |
| 4:30 – 8:30 | **2 · Frontend and backend: configuration and attestation** | Presentation step 2 → web app card 2 → `show.sh 2` |
| 8:30 – 11:30 | **3 · How mTLS is built** | Presentation step 3 → web app card 3 → `show.sh 3` |
| 11:30 – 13:30 | **4 · The intruder is blocked** | web app card 4 → `show.sh 4` |
| 13:30 – 14:00 | What to remember | Presentation, bottom |

**How to present:** in the presentation, press **→** to go through each step one sub-step at a time. The matching
part of the diagram lights up. **←** goes back and **Esc** shows everything.

---

## Before you start

**1. Deploy.** This ends with one smoke-test check per step and prints the URL:

```bash
cd /Users/yyeryomi/Downloads/claude_workspace/zero-trust-wl-ident-mgmt/demo && bash scripts/deploy.sh
```

**2. Open two browser tabs:**
- the presentation: https://claude.ai/artifact/3Peb2WmQHwjN5AezpXJGjr, or the local file `spire-demo-guide.html`
- the web app: `https://frontend-spire-demo.apps.epyc-ocp.laukaz.org`

**3. Open one terminal** in the `demo` folder, with a large font.

---

## Intro (1.5 min)

> "Apps talk to each other all day, and today they prove who they are with passwords stored in secrets. SPIRE gives
> every workload an ID badge instead. The platform checks who the workload is, signs a badge that's valid for a few
> minutes, and renews it by itself. In three steps I'll show how a node, then an app, get their badge, and how two
> apps use their badges to build a secure connection."

Point at the five names in the "Who is who" row: server = badge office, agent = desk on each node, CSI driver = socket into the pod, SPIFFE ID = name on the badge, SVID = the badge.

---

## Step 1 · Node attestation (3 min)

**Presentation, step 1.** Press → five times:

| Sub-step | Say |
|---|---|
| 1.1 | "Kubernetes gives the SPIRE agent a ticket. It's signed, only valid for the SPIRE server, and expires in 2 hours." |
| 1.2 | "The agent shows this ticket to the SPIRE server." |
| 1.3 | "The server doesn't believe it blindly. It asks Kubernetes: is this ticket real?" |
| 1.4 | "Kubernetes confirms: it's the spire-agent on node master-0. Only that service account may act as an agent." |
| 1.5 | "Now the agent has its own ID, tied to this node. From now on it may hand out badges, but only for pods on this node." |

**Web app, card 1:** node `master-0`, node UID, agent ID `…/k8s_psat/epyc-ocp/06fbaaad-…`.

**Terminal:**

```bash
bash scripts/show.sh 1
```

It shows the ticket (`audience spire-server`, `7200` s), the server's allow-list (only `spire-agent`), and
`agent list`. The agent ID ends with the same node UID as in the web app.

---

## Step 2 · Frontend and backend: configuration and attestation (4 min)

**Presentation, step 2.** Press → five times:

| Sub-step | Say |
|---|---|
| 2.1 | "Both apps are configured the same way: a service account, one label, a socket volume and a small helper sidecar. Only the service account differs, and it becomes the name on the badge." |
| 2.2 | "One rule names every pod: namespace plus service account. SPIRE turns it into an entry for each pod and gives it to the agent on that pod's node." |
| 2.3 | "When the pod starts, the helper asks the agent for a badge. It sends nothing: no password, no token." |
| 2.4 | "The agent checks who is asking. It asks the kubelet: who owns this process? Namespace, service account, pod UID. That matches the entry." |
| 2.5 | "Each app gets its own badge: the frontend is …/sa/frontend, the backend is …/sa/backend. In memory only, renewed every few minutes." |

**Web app, card 2 "Three pods: Frontend, Backend and Intruder":** three columns.
- The same four configuration chips in all three. Only the service account differs.
- *Matched by* `k8s:pod-uid:…`, each pod's own entry.
- The SPIFFE ID and a round clock: the arc is the badge's remaining lifetime, and when it passes the dot (about 50 %) SPIRE renews the badge.

**Terminal:**

```bash
bash scripts/show.sh 2
```

1. The configuration table: frontend and backend differ only in `SERVICE ACCOUNT`.
2. The rule `spiffe://{{ .TrustDomain }}/ns/{{ .PodMeta.Namespace }}/sa/{{ .PodSpec.ServiceAccountName }}`.
3. One entry per app, `Selector k8s:pod-uid:…` matching the pod UIDs listed below it, and `Parent ID` = the agent from step 1.
4. `Received update` in both helpers' logs. `oc get secrets` shows only the image-pull secrets OpenShift creates for every project, nothing for the badges.

---

## Step 3 · How mTLS is built (3 min)

**Presentation, step 3.** Press → six times:

| Sub-step | Say |
|---|---|
| 3.1 | "The frontend connects to the backend. Plain network, nothing secured yet." |
| 3.2 | "The backend shows its badge: …/sa/backend." |
| 3.3 | "The frontend checks it: signed by the SPIRE CA, and really the backend? If not, it stops right here." |
| 3.4 | "Now the frontend shows *its* badge. Normal HTTPS doesn't have this step. That's the 'm', mutual." |
| 3.5 | "The backend checks: signed by the SPIRE CA, and is the frontend on my allow-list? Without a badge it refuses." |
| 3.6 | "Both agree on a key and talk encrypted, TLS 1.3. The orders arrive." |

**Web app, card 3:** click **Connect frontend → backend**. The ladder lights up the same six rows, then the orders appear.

**Terminal:**

```bash
bash scripts/show.sh 3
```

It shows each side's three files in `/certs` (badge, key, trust bundle), the backend's single allowed ID, and the backend log line `ALLOW … spiffe://…/sa/frontend`.

---

## Step 4 · The intruder is blocked (2 min)

**Web app, card 4.** Click the three attempts. Each one really runs in the intruder pod: same image, same code, only `serviceAccountName: intruder`.

| Attempt | What the ladder shows | Say |
|---|---|---|
| **1 · With its valid badge** | Rows 1–4 green: the badge `…/sa/intruder` is real. Row 5 ✕ **HTTP 403**, not on the allow-list | "SPIRE gave it a genuine badge, but with its own name. The backend checks the name." |
| **2 · With a faked badge** | Row 4: a forged badge *claiming* `…/sa/frontend`. Row 5 ✕ refused in the handshake | "Writing the right name on a badge doesn't help. Only the SPIRE CA can sign one." |
| **3 · Without a badge** | Row 4: no badge. Row 5 ✕ refused in the handshake | "No badge, no connection. That's the 'm' in mTLS." |

**Terminal:**

```bash
bash scripts/show.sh 4
```

It shows the same image and code with a different service account, the intruder's own entry, and the backend log with
`DENY …/sa/intruder` and two `BLOCK` lines (no badge, badge not signed by the SPIRE CA). Their source IP is the intruder pod's IP.

---

## What to remember (30 s)

1. **The node is proven first:** Kubernetes vouches for the SPIRE agent.
2. **No secret in the app:** a pod gets its badge because of who it is.
3. **Both sides check:** mTLS means each side knows the other, every time.

---

## If something goes wrong

| Symptom | Fix |
|---|---|
| Card 1 shows "node lookup failed" | ClusterRole `spire-demo-node-reader` missing: run `oc apply -k config` |
| Card 2 frontend says "waiting for SPIRE…" | `oc -n spire-demo logs deploy/frontend -c spiffe-helper` |
| Card 2 backend says "not reachable" | `oc -n spire-demo get pods`: is the backend 2/2? |
| A new pod stays `Pending` with "Too many pods" | The node is at its 250-pod limit. Remove unused demos, for example `spire-showcase`. |

## Afterwards

```bash
bash scripts/cleanup.sh
```
