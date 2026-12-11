# Security Policy

Hostpocket gives remote control of a computer, so security reports get top
priority.

## Reporting a vulnerability

Please **do not** open a public GitHub issue. Instead use GitHub's
[private vulnerability reporting](../../security/advisories/new) for this
repository.

Include what you found, how to reproduce it, and the impact. You'll get an
acknowledgement within 72 hours and a fix timeline after triage. Credit is
given in the release notes unless you prefer otherwise.

## Scope

In scope: the host app (macOS/Windows/Linux), the remote app (web/PWA,
Android), the signaling server, pairing/authentication, the installer.

## Security model (summary)

- Media, input and terminal data flow peer-to-peer over WebRTC
  (DTLS-SRTP). The signaling server relays only SDP/ICE.
- Pairing requires the device ID, the master password (Argon2id-derived
  key, HMAC proof over a fresh nonce; the password never leaves the
  phone) and per-device approval on the computer. Five failed proofs in
  10 minutes lock pairing for 10 minutes.
- Known limitation: there is no TURN relay yet; strict NATs can block
  P2P connections.
