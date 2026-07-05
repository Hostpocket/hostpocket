# Deploying the signaling relay to a plain Linux server

The relay is a single static binary. It never sees screen/terminal/input —
only the tiny SDP/ICE introduction messages during connection setup.

Footprint: ~5 MB disk, <10 MB RAM (hard-capped 64 MB), ~0% idle CPU.

## Build (from a Mac, cross-compile)

```sh
brew install zig && cargo install cargo-zigbuild
rustup target add x86_64-unknown-linux-musl
cargo zigbuild --release -p tether-signaling --target x86_64-unknown-linux-musl
# -> target/x86_64-unknown-linux-musl/release/tether-signaling (static)
```

## Install (on the server)

```sh
scp target/x86_64-unknown-linux-musl/release/tether-signaling  user@server:/tmp/
scp deploy/tether-signaling.service                            user@server:/tmp/
ssh user@server '
  sudo install -m 755 /tmp/tether-signaling /usr/local/bin/tether-signaling &&
  sudo install -m 644 /tmp/tether-signaling.service /etc/systemd/system/ &&
  sudo systemctl daemon-reload &&
  sudo systemctl enable --now tether-signaling &&
  rm /tmp/tether-signaling /tmp/tether-signaling.service &&
  curl -s http://127.0.0.1:8787/healthz && echo " up"
'
```

The unit runs as a DynamicUser (no login, no home), read-only OS view,
64 MB memory hard cap, 20% CPU quota — it cannot disturb anything else
on the box.

Reachability: port 8787 must be allowed inbound in the cloud firewall /
security group. Test from a phone on cellular:
`http://<server-ip>:8787/healthz` in a browser → `ok`.

Apps: set the server in the phone app (Connect → SERVER SETTINGS →
`ws://<server-ip>:8787`) and build the host with
`--dart-define=TETHER_SIGNALING=ws://<server-ip>:8787`.

## Uninstall

```sh
sudo systemctl disable --now tether-signaling
sudo rm /etc/systemd/system/tether-signaling.service /usr/local/bin/tether-signaling
sudo systemctl daemon-reload
```
