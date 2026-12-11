import { useReveal } from '../lib/useReveal'
import { Eyebrow } from '../components/ui'

const WEB_APP = 'https://web-gold-three-59.vercel.app'

interface Guide {
  os: string
  role: string
  steps: string[]
  note?: string
  cta?: { label: string; href: string }
}

const GUIDES: Guide[] = [
  {
    os: 'macOS',
    role: 'HOST',
    steps: [
      'Download tether-macos.zip and double-click to unzip.',
      'Drag tether.app into your Applications folder.',
      'First launch: right-click tether.app → Open → Open. (macOS warns because the build isn’t notarized yet — one time only. If blocked, allow it under System Settings → Privacy & Security.)',
      'Grant Screen Recording and Accessibility when prompted — that’s what lets your phone see the screen and move the cursor. macOS restarts the app after granting.',
      'Set a master password in the app, then read the Computer ID off the window.',
      'Enter that Computer ID + password in Hostpocket on your phone. Done.',
    ],
  },
  {
    os: 'Windows',
    role: 'HOST',
    steps: [
      'Download tether-windows.zip.',
      'Right-click the zip → Extract All. Keep the extracted folder together — tether.exe needs the DLLs sitting next to it.',
      'Run tether.exe. SmartScreen may say "Windows protected your PC" → click More info → Run anyway (unsigned build, one time only).',
      'If the Windows Firewall prompt appears, click Allow — Hostpocket talks directly to your phone.',
      'Set a master password, read the Computer ID off the window.',
      'Enter the Computer ID + password in Hostpocket on your phone.',
    ],
  },
  {
    os: 'Android',
    role: 'REMOTE',
    steps: [
      'Download tether-android.apk on the phone.',
      'Open the downloaded file. Android will ask to allow installs from your browser → Settings → toggle "Allow from this source" → back.',
      'Tap Install. (Play Protect may ask to scan — let it.)',
      'Open Hostpocket, enter your computer’s ID and master password.',
      'First connect: approve the phone on the computer once. After that it’s trusted.',
    ],
  },
  {
    os: 'iPhone',
    role: 'REMOTE',
    steps: [
      'Open the web app in Safari — no App Store, no TestFlight, nothing to install.',
      'Tap the Share button, then "Add to Home Screen". Hostpocket becomes an app icon.',
      'Launch it from the Home Screen — it opens fullscreen, exactly like a native app.',
      'Enter your computer’s ID and master password (or scan the QR on the Mac).',
      'First connect: approve the phone on the computer once. After that it’s trusted.',
    ],
    note: 'The web app is the full remote — live screen, touch control, terminal, control center. Native app lands later; your pairing carries over.',
    cta: { label: 'OPEN THE WEB APP →', href: WEB_APP },
  },
  {
    os: 'Any browser',
    role: 'REMOTE',
    steps: [
      'Open the web app — works in Safari, Chrome, Edge or Firefox, on any laptop or phone.',
      'Enter the Computer ID + master password from the host app.',
      'Approve the browser on the computer the first time.',
      'That’s it — full screen control, terminal and monitoring, end-to-end encrypted, straight from a tab.',
    ],
  },
]

export function InstallGuides({ reducedMotion }: { reducedMotion: boolean }) {
  const ref = useReveal<HTMLElement>(reducedMotion)

  return (
    <section ref={ref} id="install" className="beat" data-beat="6">
      <div className="beat__sticky">
        <div className="container">
          <div className="beat__inner beat__inner--wide">
            <span data-reveal>
              <Eyebrow>AFTER THE DOWNLOAD</Eyebrow>
            </span>
            <h2 className="display-lg" data-reveal>
              Two minutes to <span className="display-accent">tethered</span>.
            </h2>
            <p className="lede" data-reveal>
              Prefer one command? The terminal one-liner above installs, launches, and keeps
              itself updated — no steps to follow. Otherwise, here’s the manual path per OS.
              Hosts run on the computer next to your agents; remotes run in your pocket.
              Unsigned builds mean one extra click the first time — here’s exactly where.
            </p>

            <div className="guide-grid">
              {GUIDES.map((g) => (
                <article key={g.os} className="glass guide-card" data-reveal>
                  <header className="guide-card__head">
                    <span className="dl-card__role">{g.role}</span>
                    <span className="dl-card__os">{g.os}</span>
                  </header>
                  <ol className="guide-card__steps">
                    {g.steps.map((s, i) => (
                      <li key={i}>{s}</li>
                    ))}
                  </ol>
                  {g.note && <p className="guide-card__note">{g.note}</p>}
                  {g.cta && (
                    <a
                      className="guide-card__cta mono"
                      href={g.cta.href}
                      target="_blank"
                      rel="noreferrer"
                    >
                      {g.cta.label}
                    </a>
                  )}
                </article>
              ))}
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}
