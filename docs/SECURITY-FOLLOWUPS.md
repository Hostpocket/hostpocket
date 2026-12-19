# Security follow-ups (from the 2026-12-19 pre-launch review)

Full review: `docs/REVIEW-2026-12-19.md`. The P1s are fixed except those below;
some P2/nit items (#15, #17, #21, #22, #23) are still open too.
These three were deferred on purpose: each touches connection or
storage behaviour that must be tested on real devices first, and the user's
top priority is "no connection drops".

## #2 — An unauthenticated join can evict an active session
**Today:** every `peer-joined` on the host runs `_serveSession()`, which tells
the current phone `replaced`, closes it and stops capture *before* the new
device proves the master password. Anyone who knows a computer's ID (shown only
on that computer, or in its QR) can keep kicking the current user off.

**Plan (safe order):**
1. Rate-limit takeovers per host: at most one replacement per 10 s; log churn.
2. Two-phase handover: negotiate + authenticate the newcomer on its own peer
   connection while the current session keeps running; only after the newcomer
   passes the password/HMAC check send `replaced` to the old one.
3. Signalling: route by peer id instead of broadcasting every SDP/ICE message
   to both sessions (the reason the old session is torn down first today).
4. Test matrix before shipping: phone network switch (Wi-Fi ↔ 5G), app
   background/resume, second device takeover, griefer flood (repeated joins
   with a wrong password) — the active session must never drop.

## #4 — Device secrets live in plain preferences
**Today:** the identity seed (`device_identity.dart`) and the master-password
verifier (`trust_store.dart`) are base64/JSON in `SharedPreferences`.

**Plan:** move them into `flutter_secure_storage` (already a dependency) on
native; read-old → write-secure → verify → delete-old, once. Test that macOS
does not show a keychain prompt on every launch with the re-signed builds, and
that an update keeps pairing intact. Web stays in browser storage (document the
boundary in README → Security).

## Installer publisher verification
**Today:** install.sh / install.ps1 download over HTTPS from GitHub and run the
app; macOS clears quarantine. Windows now stages + validates + swaps with
rollback (fixed), but neither verifies a signature.

**Plan:** publish a `SHA256SUMS` (+ minisign signature) with every release from
`scripts/publish-release.sh`; installers verify before installing. Longer term:
Apple notarization and a Windows code-signing certificate (removes the
SmartScreen "unknown publisher" warning) — both cost money.
