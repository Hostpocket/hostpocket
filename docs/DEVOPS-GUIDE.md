# Tether Servers — DevOps quick start

A desktop cockpit for your servers over SSH: dashboard, files, terminal, PM2,
one-click deploys, tunnels, and on-server VS Code. Everything runs over your
normal SSH — no agent to install on the box, secrets stay in your Mac keychain.

## 1. Install & open
One line in the terminal (macOS/Linux):
```
curl -fsSL https://tether-topaz-ten.vercel.app/install.sh | bash
```
(Windows: download `tether-windows.zip` from the releases page and unzip.)
It installs and launches Tether, and the app **keeps itself up to date
automatically** from then on — you won't reinstall for new features.

On the landing screen pick **Servers** (the other door, "Screen", is the
phone-remote feature).

## 2. Add / import a server
- **Import from SSH config** (top-right) pulls every `Host` from `~/.ssh/config`
  — one click to bring your Termius/OpenSSH hosts over.
- Or **Add Server**: label, host, user, and optionally:
  - **Work as** (e.g. `YELO`) — one-tap `sudo su -` in Terminal + PM2 context.
  - **Group** (e.g. `beta`, `prod`) — organizes the picker.
  - **code-server URL** — opens in the Code app.
- **Connect** → an animated boot, then the server desktop. A terminal opens
  automatically. First time, a short walkthrough highlights every app.

## 3. Everyday tasks
- **Terminal** — a real shell. Chips: `su - <user>`, `pm2 ls/logs`, `git …`,
  and a **container ▾** to drop into `docker exec -it <id> sh` in one tap.
- **Processes** — pick the context (Host / user / **container**) and manage PM2:
  restart, reload, stop, logs, show.
- **Deploy** (three tabs, all streamed live):
  - *Backend* — pick a container + project path (auto-discovered), then fetch /
    pull / cherry-pick and reload pm2.
  - *Frontend build* — run the server's own `deploy*.sh` with a branch.
  - *Frontend zip* — upload a local `dist.zip`, it backs up `dist-serve` and
    rolls the new build in.
- **Files** — full SFTP: browse, edit (Editor), upload/download, image preview.
- **Tunnels** — local (`-L`) / remote (`-R`) port forwards with live counts.
- **Code** — VS Code (code-server) running on the box, in a window.

## 4. Paste a build to the server
Copy a file in Finder (⌘C) → in the server desktop press **⌘⇧V** (or the
paste icon / ⌘K → "Paste clipboard files"). It uploads to `/tmp` and copies the
remote path (drop it into Deploy → Frontend zip).

## 5. Speed & safety
- **⌘K** command palette jumps to any app or action.
- Badges show what each app can do: **green = read-only**, **amber = changes the
  server**. Destructive steps always confirm first.
- Idle-friendly: animations and polling pause when the window isn't focused.
- Host keys are trusted on first use; a changed key is refused unless you
  re-approve. Passphrases/passwords live only in your OS keychain.
