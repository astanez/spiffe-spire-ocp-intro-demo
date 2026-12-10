"""Frontend of the SPIRE demo: a small web app that shows the three demo steps live.

Endpoints:
  GET  /             web interface (index.html)
  GET  /api/state    step 1 (node) and step 2 (this pod: config, attestation facts, badge)
  GET  /api/backend  step 2 (the backend's identity, asked over mTLS via GET /whoami)
  GET  /api/pod?name=frontend|intruder  step 2: identity of the frontend or intruder pod (own state, or asked from
                     the other app over FRONTEND_URL / INTRUDER_URL)
  POST /api/call     step 3: mTLS call to the backend, returned as a list of handshake steps.
                     Body {"mode": "valid" | "fake" | "none"}: with my real badge, a forged one, or none.
  POST /api/intruder step 4: let the INTRUDER try the three variants. In the frontend this is forwarded to the
                     intruder pod (INTRUDER_URL), so the attempt really comes from the intruder's pod and identity.
  GET  /healthz

Reads only public data from /certs (written by the spiffe-helper sidecar). The private key is used for
the mTLS calls and is never sent to the browser.
"""
import hashlib
import json
import os
import socket
import ssl
import tempfile
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

APP_DIR = os.path.dirname(os.path.abspath(__file__))
CERT_DIR = os.environ.get("CERT_DIR", "/certs")
PORT = int(os.environ.get("PORT", "8080"))
BACKEND_HOST = os.environ.get("BACKEND_HOST", "backend")
# Not "BACKEND_PORT": Kubernetes injects that name for Service "backend" (tcp://<ip>:8443).
BACKEND_PORT = int(os.environ.get("DEMO_BACKEND_PORT", "8443"))
EXPECTED_BACKEND_ID = os.environ.get("EXPECTED_BACKEND_ID", "")
CLUSTER_NAME = os.environ.get("CLUSTER_NAME", "")
DISPLAY_NAME = os.environ.get("DISPLAY_NAME", "Frontend")   # "Intruder" in 30-intruder.yaml
INTRUDER_URL = os.environ.get("INTRUDER_URL", "")          # frontend only: http://intruder:8080
FRONTEND_URL = os.environ.get("FRONTEND_URL", "")          # intruder only: http://frontend:8080
SA_DIR = "/var/run/secrets/kubernetes.io/serviceaccount"
NAMES = {"countryName": "C", "organizationName": "O", "commonName": "CN"}
_node_cache = {}


def read(path):
    try:
        with open(path) as f:
            return f.read()
    except OSError:
        return ""


def first_cert(pem_text):
    start = pem_text.find("-----BEGIN CERTIFICATE-----")
    end = pem_text.find("-----END CERTIFICATE-----", start)
    return pem_text[start:end + 25] + "\n" if start >= 0 and end > 0 else ""


def all_certs(pem_text):
    marker = "-----BEGIN CERTIFICATE-----"
    return [first_cert(marker + part) for part in pem_text.split(marker)[1:]]


def decode(pem):
    with tempfile.NamedTemporaryFile("w", suffix=".pem", delete=False) as f:
        f.write(pem)
        path = f.name
    try:
        return ssl._ssl._test_decode_cert(path)
    finally:
        os.unlink(path)


def spiffe_id(cert):
    for kind, value in (cert or {}).get("subjectAltName", ()):
        if kind == "URI" and value.startswith("spiffe://"):
            return value
    return None


def badge(pem):
    """Short, human view of an X.509-SVID."""
    c = decode(pem)
    return {"spiffeId": spiffe_id(c),
            "issuer": ", ".join(f"{NAMES[k]}={v}" for rdn in c.get("issuer", ()) for k, v in rdn if k in NAMES),
            "serial": c.get("serialNumber", ""),
            "notBefore": int(ssl.cert_time_to_seconds(c["notBefore"])),
            "notAfter": int(ssl.cert_time_to_seconds(c["notAfter"])),
            "fingerprint": hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem)).hexdigest()[:16]}


def node_info(name):
    """Step 1: read this node's UID from the Kubernetes API (ClusterRole spire-demo-node-reader, get nodes)."""
    if name in _node_cache:
        return dict(_node_cache[name])
    info = {"name": name, "uid": None, "error": None}
    try:
        host = os.environ["KUBERNETES_SERVICE_HOST"]
        port = os.environ.get("KUBERNETES_SERVICE_PORT", "443")
        ctx = ssl.create_default_context(cafile=f"{SA_DIR}/ca.crt")
        req = urllib.request.Request(f"https://{host}:{port}/api/v1/nodes/{name}",
                                     headers={"Authorization": "Bearer " + read(f"{SA_DIR}/token").strip()})
        with urllib.request.urlopen(req, context=ctx, timeout=4) as r:
            info["uid"] = json.load(r)["metadata"]["uid"]
        _node_cache[name] = info
    except Exception as e:  # noqa: BLE001 - shown in the UI as a hint
        info["error"] = f"node lookup failed: {e}"
    return dict(info)


def client_context():
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False            # SPIFFE checks the SPIFFE ID (URI SAN), not the DNS name
    ctx.verify_mode = ssl.CERT_REQUIRED   # the backend's badge must be signed by the SPIRE CA
    ctx.load_verify_locations(f"{CERT_DIR}/svid_bundle.pem")                  # whom I trust
    ctx.load_cert_chain(f"{CERT_DIR}/svid.pem", f"{CERT_DIR}/svid_key.pem")  # my badge
    return ctx


def http_get(conn, path):
    conn.sendall(f"GET {path} HTTP/1.1\r\nHost: {BACKEND_HOST}\r\nConnection: close\r\n\r\n".encode())
    data = b""
    while chunk := conn.recv(4096):
        data += chunk
    head, _, body = data.decode(errors="replace").partition("\r\n\r\n")
    status = int(head.split()[1]) if head.startswith("HTTP/") else None
    return status, (json.loads(body) if body.startswith("{") else None)


def state():
    pod = {k: os.environ.get(v, "") for k, v in
           (("name", "POD_NAME"), ("namespace", "POD_NAMESPACE"), ("uid", "POD_UID"),
            ("serviceAccount", "SERVICE_ACCOUNT"), ("node", "NODE_NAME"))}
    svid_pem = first_cert(read(f"{CERT_DIR}/svid.pem"))
    svid = badge(svid_pem) if svid_pem else None
    trust_domain = svid["spiffeId"].split("/")[2] if svid and svid["spiffeId"] else ""
    node = node_info(pod["node"]) if pod["node"] else {"name": "", "uid": None, "error": "NODE_NAME not set"}
    node["agentId"] = (f"spiffe://{trust_domain}/spire/agent/k8s_psat/{CLUSTER_NAME}/{node['uid']}"
                       if node.get("uid") and trust_domain else None)
    return {
        "now": int(time.time()),
        "me": DISPLAY_NAME,
        "node": node,
        "frontend": {**pod, "svid": svid, "entrySelector": f"k8s:pod-uid:{pod['uid']}"},
        "bundle": [badge(c)["issuer"] for c in all_certs(read(f"{CERT_DIR}/svid_bundle.pem"))],
        "backend": {"host": BACKEND_HOST, "port": BACKEND_PORT, "expectedId": EXPECTED_BACKEND_ID},
    }


def backend_identity():
    """Step 2, backend column: ask the backend who it is (over mTLS, GET /whoami)."""
    try:
        with socket.create_connection((BACKEND_HOST, BACKEND_PORT), timeout=4) as raw, \
                client_context().wrap_socket(raw, server_hostname=BACKEND_HOST) as conn:
            status, body = http_get(conn, "/whoami")
        return {"ok": status == 200, **(body or {})}
    except (OSError, ssl.SSLError, ValueError) as e:
        return {"ok": False, "error": str(e)}


def call(mode="valid"):
    """Steps 3 and 4: the mTLS handshake, step by step, as this pod experiences it.
    mode "valid": my real SPIRE badge · "fake": a self-made badge (fake-cert.pem) · "none": no badge at all."""
    t0 = time.time()
    steps = []

    def step(actor, title, status, detail=""):
        steps.append({"actor": actor, "title": title, "status": status, "detail": detail})

    def result(ok, **kw):
        return {"ok": ok, "mode": mode, "who": DISPLAY_NAME, "pod": os.environ.get("POD_NAME", ""),
                "steps": steps, "ms": int((time.time() - t0) * 1000), **kw}

    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_REQUIRED
    try:
        ctx.load_verify_locations(f"{CERT_DIR}/svid_bundle.pem")   # I always check the backend's badge
        if mode == "valid":
            ctx.load_cert_chain(f"{CERT_DIR}/svid.pem", f"{CERT_DIR}/svid_key.pem")
            shown = ("ok", badge(first_cert(read(f"{CERT_DIR}/svid.pem")))["spiffeId"] + " (real, issued by SPIRE)")
        elif mode == "fake":
            ctx.load_cert_chain(f"{APP_DIR}/fake-cert.pem", f"{APP_DIR}/fake-key.pem")
            shown = ("info", f"Forged badge claiming {badge(read(f'{APP_DIR}/fake-cert.pem'))['spiffeId']} (self-signed, not from SPIRE)")
        else:
            shown = ("info", "No badge at all")
    except (OSError, ssl.SSLError):
        step("frontend", "Load my badge", "fail", "No badge in /certs yet. Is the pod still waiting for SPIRE?")
        return result(False)

    try:
        raw = socket.create_connection((BACKEND_HOST, BACKEND_PORT), timeout=4)
    except OSError as e:
        step("frontend", f"Connect to {BACKEND_HOST}:{BACKEND_PORT}", "fail", str(e))
        return result(False)
    step("frontend", f"Connect to {BACKEND_HOST}:{BACKEND_PORT}", "ok", "Plain network connection, nothing secured yet")

    try:
        with ctx.wrap_socket(raw, server_hostname=BACKEND_HOST) as conn:
            peer = badge(ssl.DER_cert_to_PEM_cert(conn.getpeercert(binary_form=True)))
            tls = {"version": conn.version(), "cipher": conn.cipher()[0]}
            step("backend", "Backend shows its badge", "ok", peer["spiffeId"])
            if EXPECTED_BACKEND_ID and peer["spiffeId"] != EXPECTED_BACKEND_ID:
                step("frontend", f"{DISPLAY_NAME} checks the backend's badge", "fail",
                     f"Expected {EXPECTED_BACKEND_ID}, got {peer['spiffeId']}. Stopping.")
                return result(False, peer=peer)
            step("frontend", f"{DISPLAY_NAME} checks the backend's badge", "ok",
                 "Signed by the SPIRE CA? Yes. Is it really the backend? Yes.")
            step("frontend", f"{DISPLAY_NAME} shows its badge", shown[0], shown[1])
            status, seen = http_get(conn, "/orders")
        allowed = "Yes." if status == 200 else "No."
        caller = seen.get("caller") if seen else "?"
        step("backend", f"Backend checks the {DISPLAY_NAME.lower()}'s badge", "ok" if status == 200 else "fail",
             f"Signed by the SPIRE CA? Yes. Is {caller} on my allow-list? {allowed}")
        if status == 200:
            step("both", "Encrypted channel is open", "ok", f"{tls['version']} · {tls['cipher']} · orders delivered")
            return result(True, status=status, peer=peer, backendView=seen, tls=tls)
        return result(False, status=status, peer=peer, backendView=seen, tls=tls)
    except (ssl.SSLError, ConnectionError, OSError):
        # The backend ends the handshake with a TLS alert; depending on timing the client sees the alert
        # or just a reset connection. Explain by what was shown.
        if not any(x["title"].endswith("shows its badge") for x in steps):
            step("frontend", f"{DISPLAY_NAME} shows its badge", shown[0], shown[1])
        why = {"none": "No badge shown. mTLS requires one, so the backend ends the handshake.",
               "fake": "Not signed by the SPIRE CA. The name on it doesn't matter: the backend ends the handshake."}
        step("backend", f"Backend checks the {DISPLAY_NAME.lower()}'s badge", "fail",
             why.get(mode, "The backend refused the connection."))
        return result(False)


def pod_state(name):
    """Step 2: the frontend or intruder pod's identity. My own, or asked from the other app."""
    if name == DISPLAY_NAME.lower():
        return state()
    url = {"frontend": FRONTEND_URL, "intruder": INTRUDER_URL}.get(name, "")
    if not url:
        return {"error": f"no URL configured for {name}"}
    try:
        with urllib.request.urlopen(f"{url}/api/state", timeout=5) as r:
            return json.load(r)
    except Exception as e:  # noqa: BLE001 - shown in the UI
        return {"error": f"{url} not reachable: {e}"}


def intruder_attempt(mode):
    """Step 4: in the frontend, ask the intruder pod to try; in the intruder pod, try it myself."""
    if not INTRUDER_URL:
        return call(mode)
    try:
        req = urllib.request.Request(f"{INTRUDER_URL}/api/call", data=json.dumps({"mode": mode}).encode(),
                                     headers={"Content-Type": "application/json"}, method="POST")
        with urllib.request.urlopen(req, timeout=25) as r:
            return json.load(r)
    except Exception as e:  # noqa: BLE001 - shown in the UI
        return {"ok": False, "mode": mode, "who": "Intruder",
                "steps": [{"actor": "frontend", "title": "Reach the intruder pod", "status": "fail",
                           "detail": f"{INTRUDER_URL} not reachable: {e}"}]}


class Handler(BaseHTTPRequestHandler):
    def send(self, code, body, ctype="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path == "/":
            self.send(200, read(f"{APP_DIR}/index.html").encode(), "text/html; charset=utf-8")
        elif path == "/api/state":
            self.send(200, state())
        elif path == "/api/backend":
            self.send(200, backend_identity())
        elif path == "/api/pod":
            name = self.path.split("name=", 1)[1].split("&", 1)[0] if "name=" in self.path else ""
            self.send(200, pod_state(name))
        elif path == "/healthz":
            self.send(200, {"ok": True})
        else:
            self.send(404, {"error": "not found"})

    def do_POST(self):
        path = self.path.split("?", 1)[0]
        if path not in ("/api/call", "/api/intruder"):
            return self.send(404, {"error": "not found"})
        try:
            mode = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0) or 0)) or b"{}").get("mode", "valid")
        except ValueError:
            mode = "valid"
        if mode not in ("valid", "fake", "none"):
            return self.send(400, {"error": "mode must be valid, fake or none"})
        self.send(200, call(mode) if path == "/api/call" else intruder_attempt(mode))

    def log_message(self, fmt, *args):
        line = args[0] if args else ""
        if not any(p in line for p in ("/api/state", "/api/backend", "/api/pod")):
            print(f"{self.address_string()} {fmt % args}", flush=True)


if __name__ == "__main__":
    print(f"{DISPLAY_NAME} on :{PORT}, backend {BACKEND_HOST}:{BACKEND_PORT}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
