import { useState } from 'react'

/**
 * The zero-friction install path: one line in the terminal. Downloads the
 * prebuilt app from GitHub Releases, installs it, launches it — and the app
 * self-updates after that. Served from the landing page's own /install.sh.
 */
const LANDING = 'https://hostpocket.vercel.app'

interface Cmd {
  os: string
  cmd: string
}

const COMMANDS: Cmd[] = [
  { os: 'macOS · Linux', cmd: `curl -fsSL ${LANDING}/install.sh | bash` },
  { os: 'Windows · PowerShell', cmd: `irm ${LANDING}/install.ps1 | iex` },
]

export function InstallCommand() {
  const [copied, setCopied] = useState<string | null>(null)

  const copy = async (cmd: string) => {
    try {
      await navigator.clipboard.writeText(cmd)
      setCopied(cmd)
      window.setTimeout(() => setCopied((c) => (c === cmd ? null : c)), 1600)
    } catch {
      // Clipboard blocked (non-secure context) — the command is still selectable.
    }
  }

  return (
    <div className="install-cmd" data-reveal>
      <span className="install-cmd__label mono">FASTEST — ONE LINE IN THE TERMINAL</span>
      {COMMANDS.map((c) => (
        <div key={c.os} className="glass install-cmd__row">
          <span className="install-cmd__os mono">{c.os}</span>
          <div className="install-cmd__line">
            <code className="install-cmd__code mono">
              <span className="install-cmd__prompt">$</span> {c.cmd}
            </code>
            <button
              type="button"
              className="install-cmd__copy mono"
              onClick={() => copy(c.cmd)}
              data-track={`copy_install:${c.os.startsWith('Windows') ? 'windows' : 'mac_linux'}`}
              aria-label={`Copy the ${c.os} install command`}
            >
              {copied === c.cmd ? 'COPIED' : 'COPY'}
            </button>
          </div>
        </div>
      ))}
      <span className="install-cmd__foot">
        Installs the latest build and launches it. One time — Hostpocket keeps itself updated after.
      </span>
    </div>
  )
}
