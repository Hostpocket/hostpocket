# Tether server — state & migration runbook

Everything that lives on the signaling server, why, and how to rebuild it
from scratch on a new box. Keep this current: it is the migration document.

## Current server

- **Box:** AWS EC2 `52.66.24.29` (ap-south-1, Amazon Linux 2023,
  hostname ip-172-31-0-32). Shared with client (Jungleworks) production
  vhosts — every change must be additive and `httpd -t`-gated.
- **SSH:** `aryaman.gupta@52.66.24.29` (needs owner VPN; sudo works).
- **Public ports:** only 80/443 (Apache). The relay itself is loopback-only.

## What runs where

| Piece | Location | Notes |
|---|---|---|
| Signaling relay binary | `/usr/local/bin/tether-signaling` | Rust (signaling/ crate), blind relay, SDP/ICE only |
| systemd unit | `/etc/systemd/system/tether-signaling.service` | `TETHER_BIND=127.0.0.1:8787`, DynamicUser, 64MB cap; copy in repo `deploy/tether-signaling.service` |
| HTTP vhost (ws://) | `/etc/httpd/conf.d/tether-ws.conf` | port 80, `ServerName 52.66.24.29` + `ServerAlias 52-66-24-29.sslip.io`; proxies `/tether/ws` + `/tether/healthz` to loopback; ACME webroot alias; 404 everything else; repo copy `deploy/tether-ws-apache.conf` (pre-TLS version — update after any server edit) |
| HTTPS vhost (wss://) | `/etc/httpd/conf.d/tether-ws-ssl.conf` | port 443, `ServerName 52-66-24-29.sslip.io` only (never a client domain); same proxies; created 2026-07-08 |
| TLS cert | `/etc/letsencrypt/live/52-66-24-29.sslip.io/` | Let's Encrypt, **RSA key type** (see gotcha below), auto-renew via certbot timer + webroot `/var/www/tether-acme` |
| LE account | email `aryamangupta71@gmail.com` | expiry warnings only; free |

## Public endpoints

- `wss://52-66-24-29.sslip.io/tether/ws` — primary (TLS, passes corporate
  middleboxes/endpoint agents that kill cleartext ws)
- `ws://52.66.24.29/tether/ws` — legacy fallback (old builds pre-0.3.1)
- `https://52-66-24-29.sslip.io/tether/healthz` and
  `http://52.66.24.29/tether/healthz` — health checks (return `ok`)

`52-66-24-29.sslip.io` is wildcard DNS (sslip.io echoes the IP encoded in
the name). Zero registration; changes automatically if the IP changes —
but then the cert must be reissued for the new name.

## Gotchas learned the hard way

- **RSA cert, not ECDSA.** certbot's default ECDSA cert made Apache
  (`SSLCipherSuite PROFILE=SYSTEM` on this box) reject TLS handshakes with
  alert 40 for our SNI. Reissued with `--key-type rsa` — works everywhere.
  Renewal keeps the key type; if a renewal ever flips it back, handshakes
  die again — recheck this first.
- **Cleartext ws:// gets murdered by endpoint security.** Field case: a
  MacBook with a corporate agent completed WS handshakes locally then
  killed the tunnel — app saw connect-then-instant-close on every attempt,
  on ANY network including phone hotspot. The relay never saw one packet.
  wss:// is the fix; keep it the app default forever.
- **`sec-websocket-accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=` proves nothing** —
  that's the answer to the RFC sample key every WS implementation returns.
  A middleware box answering handshakes looks identical to the real server.
  Only `journalctl -u tether-signaling` (peer joined/left lines) proves
  traffic reached the relay.
- **Hand-bundled tether_core.framework** must contain Resources/Info.plist
  or the next `flutter build macos` fails (scripted in
  `scripts/build-macos.sh`).
- Client vhost warnings (`AH00112`, expired beta-dashboard cert) are
  pre-existing and not ours. Never touch client conf files.

## Verify health (from anywhere)

```bash
curl https://52-66-24-29.sslip.io/tether/healthz   # -> ok
curl http://52.66.24.29/tether/healthz             # -> ok
# live relay traffic (on the box):
sudo journalctl -u tether-signaling -f
```

## Migration runbook — new server from zero

1. **Build relay:** `cargo build --release -p tether-signaling` (or reuse
   binary); copy to `/usr/local/bin/tether-signaling`.
2. **systemd:** copy `deploy/tether-signaling.service`, set
   `TETHER_BIND=127.0.0.1:8787`, `systemctl enable --now tether-signaling`.
3. **DNS name:** `<NEW-IP-with-dashes>.sslip.io` resolves automatically, or
   use a real domain (better long-term; sslip.io is a free shared service —
   fine for now, no SLA).
4. **Apache/nginx port 80 vhost:** proxy `/tether/ws` (websocket) +
   `/tether/healthz` to `127.0.0.1:8787`; ACME webroot for cert issuance.
   Template: `deploy/tether-ws-apache.conf` + this doc.
5. **Cert:** `certbot certonly --webroot -w <webroot> -d <name>
   --key-type rsa -m aryamangupta71@gmail.com --agree-tos`.
6. **Port 443 vhost:** SSLEngine + fullchain/privkey + same two proxies
   (copy `/etc/httpd/conf.d/tether-ws-ssl.conf` pattern).
7. **Test:** healthz over http+https; then a real WS join (see
   `/tmp`-style probe in PROGRESS 2026-07-08, or just run the app).
8. **Point the app:** update `kSignalingCandidates` in `app/lib/main.dart`
   + `TETHER_SIGNALING` in `.github/workflows/release.yml`, tag a release.
   Old installs keep working while the old server is up; the in-app
   update banner moves users to the new build.
9. **Update this document.**

## Change log

- 2026-07-05: relay + systemd + port-80 vhost deployed (see PROGRESS.md).
- 2026-07-08: sslip.io alias + ACME webroot added to port-80 vhost;
  LE cert issued (ECDSA, failed — reissued RSA); port-443 wss vhost;
  LE account email set to aryamangupta71@gmail.com.
