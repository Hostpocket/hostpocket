# Tether — Onboarding & Free Update Channels

Status: partially SHIPPED (host onboarding v2), rest is the agreed plan.
Prepared: 2026-07-14.

## 1. Host onboarding (macOS) — SHIPPED v0.14.9

Perplexity-style guided permission journey, no hunting through Settings:

1. **FINISH SETUP card** on the host home — gradient/translucent, one row per
   permission (Screen Recording, Accessibility), live 2s polling: rows flip to
   green ticks by themselves the instant macOS reports the grant.
2. **Open Settings** does three things at once:
   - calls the real request API first (`CGRequestScreenCaptureAccess` /
     `AXIsProcessTrustedWithOptions(prompt)`) so tether is REGISTERED in the
     list, toggled off — the fallback: user just flips the toggle;
   - deep-links to the exact pane (`x-apple.systempreferences:…Privacy_ScreenCapture`
     / `…Privacy_Accessibility`);
   - **overlay mode**: the window shrinks to a 390×560 always-on-top
     translucent card pinned to the right edge (window_manager), showing a
     pulsing app icon + "find tether in the list and toggle it ON" — floating
     OVER Settings instead of buried behind it. Restores itself when all
     permissions are granted.
3. Screen Recording granted mid-session → amber **Relaunch Tether** row
   (macOS only applies that grant to a restarted process); one click restarts.

Still open (next iteration):
- True drag-the-icon-into-the-list (needs `super_drag_and_drop` native file
  drag; Settings accepts dropped .app bundles). The register-API makes this
  cosmetic, so it's polish, not function.
- Same journey style for first-run pairing (QR front and center).

## 2. Gatekeeper / "damaged or can't be opened" — plan

We sign with a personal Apple Development cert but can't notarize (needs the
$99 program). Free fixes, in order of quality:

1. **Terminal installer (primary):** `curl -fsSL https://<site>/install.sh | sh`
   — curl doesn't set the quarantine attribute, so Gatekeeper never fires
   ([lapcatsoftware.com](https://lapcatsoftware.com/articles/without-notarization.html)).
   The script downloads the latest release zip, verifies checksum, moves to
   /Applications, opens. One paste, zero scary dialogs. (scripts/install.sh)
2. **Website fallback instructions** with screenshots for zip downloads:
   right-click → Open, or Privacy & Security → "Open Anyway".
3. When revenue justifies it: $99 → notarization removes all of this.

## 3. In-app updates without stores, $0

| Platform | Channel | How |
|---|---|---|
| macOS | **Sparkle via [auto_updater](https://pub.dev/packages/auto_updater)** | appcast.xml hosted on the site/GitHub releases; in-app "install update" downloads, swaps the bundle, relaunches. Industry standard, free. |
| Windows | same plugin (WinSparkle) | same appcast. |
| Android | **in-app APK install** ([ota_update](https://pub.dev/packages/ota_update) or android_package_installer) | app downloads the new APK from releases and invokes PackageInstaller — one confirm tap, no browser/delete/reinstall dance. Needs REQUEST_INSTALL_PACKAGES permission. |
| iOS (sideloaded) | **AltStore/SideStore source feed** | publish a source JSON pointing at .ipa releases; AltStore then shows/updates Tether like a store app. Cannot self-update otherwise — OS restriction. |
| Web/PWA | already automatic | service worker picks up each deploy. |

Appcast + source JSON generation should be a step in the release script so
every release automatically feeds all channels.

## 4. Order of work

1. scripts/install.sh + website "Install via Terminal" section.
2. auto_updater (macOS first), appcast generation in release script.
3. Android ota_update flow behind the existing "update available" card.
4. AltStore source JSON.
5. Onboarding polish: drag-icon, pairing step, Windows variants.
