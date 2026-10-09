# Termius → Tether migration (macOS · Linux · Windows)

A one-time, local, auditable extractor that pulls your hosts and SSH keys out of
the **local Termius desktop store** and writes files that Tether's built-in
importers consume. Termius removed its own export, so this reads the encrypted
IndexedDB and decrypts it **using Termius's own crypto modules** — we never
reimplement the cipher, and nothing is uploaded anywhere.

> Intended for account owners migrating **their own** Termius data on **their
> own** machine.

## What you get

```
~/termius-export/
  config            # OpenSSH config  → Tether: Servers ▸ Import servers
  keys/<label>      # private keys     → Tether: Keys ▸ Import (vault)
  hosts.json        # portable inventory
  hosts.csv         # for other SSH managers
  decrypted.json    # raw decrypted dump (SENSITIVE — contains private keys)
  encrypted-indexeddb.json
```

## Requirements

- macOS, Linux, or Windows
- Node.js 22+ (`node --version`)
- Termius desktop installed and **logged in**

Termius is auto-located per-OS (macOS `/Applications/Termius.app`, Linux
`/opt/Termius`, Windows `%LOCALAPPDATA%\Programs\Termius`). If your install is
elsewhere, point the tool at it:

```bash
export TERMIUS_EXECUTABLE=/path/to/Termius
export TERMIUS_RESOURCES=/path/to/Termius/resources   # dir containing app.asar.unpacked
```

## Steps

1. **Quit Termius completely** (⌘Q). The tool relaunches it with a local-only
   debug port so it can read IndexedDB through Termius's own browser context.

2. **Extract + decrypt:**
   ```bash
   node tools/termius-migrate/extract.mjs --out ~/termius-export
   ```
   This dumps the store, then decrypts it via
   `ELECTRON_RUN_AS_NODE=1 Termius decrypt-child.cjs` (macOS will prompt once for
   Keychain access — that's Termius's `localKey`). Prints a redacted summary.

3. **Format into importable files:**
   ```bash
   node tools/termius-migrate/format.mjs --out ~/termius-export
   ```

4. **Review**, then install the hosts for Tether:
   ```bash
   cp ~/termius-export/config ~/.ssh/config      # or merge into an existing one
   ```

5. **Import in Tether:**
   - **Servers ▸ Import servers** → reads `~/.ssh/config` (+ `known_hosts`),
     dedupes against what's already there, lets you fix the login user per row.
   - **Keys ▸ Import** → scans `~/.ssh`, `~/Downloads`, `~/.aws`. Point it at
     `~/termius-export/keys/` too, or copy those files into `~/.ssh/`.

That's it — hundreds of hosts in two clicks once `config` + keys are in place.

## Security

- `decrypted.json` and `keys/` contain **plaintext private keys**. The output dir
  is created `700` and files `600`. **Delete `~/termius-export` when done:**
  ```bash
  rm -rf ~/termius-export
  ```
- Do not commit any export output. Nothing leaves your machine; there is no
  network upload.
- The debug port is bound to `127.0.0.1` only. Quit Termius after exporting.

## How it works

- **Dump:** launches Termius with `--remote-debugging-port` and reads every
  IndexedDB object store through the Chrome DevTools Protocol (values still
  encrypted). See `extract.mjs`.
- **Decrypt:** runs `decrypt-child.cjs` under Termius's Electron runtime, which
  loads Termius's `@termius/keytar` (for the Keychain `localKey`) and
  `@termius/libtermius` crypto to decrypt the fields.
- **Format:** resolves Termius's relational model
  `host → ssh_config → ssh_identity (user) → keys (private key)` into OpenSSH
  `config` + key files. See `format.mjs`.

## If this doesn't work on your Termius version

Termius storage internals can change between versions. If `extract.mjs` fails
(e.g. a new DB layout or the Keychain lookup misses), fall back to the vetted
community exporter, which uses the same technique and is maintained against
newer builds, then run Tether's importers on its output:

```bash
# review the tool first; it reads your Keychain + secrets
npx termius-local-export --launch --include-secrets --out ~/termius-export
cp ~/termius-export/sshconfig ~/.ssh/config
```

Sources that document the local Termius format / decrypt approach:
- https://github.com/ZeroP27/termius-local-export
- https://github.com/mh03r932/termius-to-sshconfig

As a last resort, any host you've ever `ssh`'d to is in `~/.ssh/known_hosts`,
and Tether's **Import servers** reads that directly — so even with no export you
recover the host list (minus labels/groups), then assign keys from the vault.
