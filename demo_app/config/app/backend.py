"""Backend API of the SPIRE demo.

- Speaks ONLY mutual TLS: the caller must present an X.509-SVID signed by the SPIRE trust bundle.
- GET /whoami  : tells any SPIRE-authenticated caller who the backend is (used by step 2 of the web app).
- GET /orders  : only for SPIFFE IDs in ALLOWED_SPIFFE_IDS, everybody else gets 403 (step 3).
- Re-reads its own SVID on every connection, so SPIRE's automatic rotation needs no restart.
"""
import json
import os
import socket
import ssl
from datetime import datetime, timezone

CERT_DIR = os.environ.get("CERT_DIR", "/certs")
PORT = int(os.environ.get("PORT", "8443"))
ALLOWED = {s.strip() for s in os.environ.get("ALLOWED_SPIFFE_IDS", "").split(",") if s.strip()}
ORDERS = [
    {"id": 1001, "item": "Espresso beans 1 kg", "qty": 2},
    {"id": 1002, "item": "Hiking boots size 43", "qty": 1},
    {"id": 1003, "item": "USB-C charger 65 W", "qty": 3},
]


def log(msg):
    print(f"{datetime.now(timezone.utc).strftime('%H:%M:%S')} {msg}", flush=True)


def spiffe_id(cert):
    for kind, value in (cert or {}).get("subjectAltName", ()):
        if kind == "URI" and value.startswith("spiffe://"):
            return value
    return None


def own_svid():
    c = ssl._ssl._test_decode_cert(f"{CERT_DIR}/svid.pem")
    return {"spiffeId": spiffe_id(c), "serial": c.get("serialNumber", ""),
            "notBefore": int(ssl.cert_time_to_seconds(c["notBefore"])),
            "notAfter": int(ssl.cert_time_to_seconds(c["notAfter"]))}


def whoami():
    return {"pod": os.environ.get("POD_NAME", ""), "podUid": os.environ.get("POD_UID", ""),
            "serviceAccount": os.environ.get("SERVICE_ACCOUNT", ""), "node": os.environ.get("NODE_NAME", ""),
            "svid": own_svid(), "allowList": sorted(ALLOWED)}


def tls_context():
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(f"{CERT_DIR}/svid.pem", f"{CERT_DIR}/svid_key.pem")  # my badge
    ctx.load_verify_locations(f"{CERT_DIR}/svid_bundle.pem")                  # whom I trust: the SPIRE CA
    ctx.verify_mode = ssl.CERT_REQUIRED                                       # no badge, no entry
    return ctx


def reply(conn, status, body):
    payload = json.dumps(body).encode()
    conn.sendall(f"HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {len(payload)}\r\n"
                 f"Connection: close\r\n\r\n".encode() + payload)


def handle(raw, addr):
    try:
        conn = tls_context().wrap_socket(raw, server_side=True)
    except (ssl.SSLError, OSError) as e:
        reason = "no badge" if "did not return a certificate" in str(e) else "badge not signed by the SPIRE CA"
        log(f"BLOCK {addr[0]:<15} TLS handshake refused ({reason})")
        raw.close()
        return
    with conn:
        try:
            request = conn.recv(4096).decode(errors="replace")
            path = request.split(" ")[1] if request.count(" ") >= 2 else "/"
            caller = spiffe_id(conn.getpeercert())
            seen = {"caller": caller, "backend": own_svid(), "tls": conn.version(), "cipher": conn.cipher()[0],
                    "allowList": sorted(ALLOWED)}
            if path == "/whoami":
                log(f"WHOAMI {addr[0]:<14} asked by {caller}")
                reply(conn, "200 OK", {**whoami(), "caller": caller})
            elif caller in ALLOWED:
                log(f"ALLOW {addr[0]:<15} {caller}")
                reply(conn, "200 OK", {**seen, "decision": "allowed", "orders": ORDERS})
            else:
                log(f"DENY  {addr[0]:<15} {caller} (valid badge, but not on the allow-list)")
                reply(conn, "403 Forbidden", {**seen, "decision": "denied"})
        except (ssl.SSLError, OSError) as e:
            log(f"BLOCK {addr[0]:<15} TLS error: {e}")


def main():
    log(f"backend listening on :{PORT} (mTLS only). Allowed callers: {sorted(ALLOWED)}")
    with socket.create_server(("0.0.0.0", PORT)) as srv:
        while True:
            raw, addr = srv.accept()
            raw.settimeout(5)
            handle(raw, addr)


if __name__ == "__main__":
    main()
