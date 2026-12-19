import { useState } from 'react'
import type { FormEvent } from 'react'
import { useReveal } from '../lib/useReveal'
import { Eyebrow, Button } from '../components/ui'
import { InstallCommand } from '../components/InstallCommand'

// Downloads go through our tracker (logs anonymous source/country, then
// redirects to the GitHub Release file) so we can see real download numbers.
const DL = 'https://hostpocket-stats.vercel.app/dl'

const WEB_APP = 'https://hostpocket-app.vercel.app'

const PLATFORMS = [
  {
    role: 'HOST',
    os: 'macOS',
    note: 'Runs beside your agents',
    href: `${DL}/macos.zip?src=landing`,
  },
  {
    role: 'HOST',
    os: 'Windows',
    note: 'Runs beside your agents',
    href: `${DL}/windows-setup.exe?src=landing`,
  },
  {
    role: 'REMOTE',
    os: 'Web',
    note: 'No install — open in any browser',
    href: WEB_APP,
  },
  {
    role: 'REMOTE',
    os: 'iPhone',
    note: 'Use the web app — native coming soon',
    href: WEB_APP,
  },
  {
    role: 'REMOTE',
    os: 'Android',
    note: 'APK direct download',
    href: `${DL}/android.apk?src=landing`,
  },
]

export function GetTether({ reducedMotion }: { reducedMotion: boolean }) {
  const ref = useReveal<HTMLElement>(reducedMotion)
  const [joined, setJoined] = useState(false)

  const onSubmit = (e: FormEvent<HTMLFormElement>) => {
    e.preventDefault()
    // Static site: hand off to the project's early-access inbox.
    const email = new FormData(e.currentTarget).get('email')
    window.location.href = `mailto:early-access@tether.sh?subject=Early%20access&body=${encodeURIComponent(String(email ?? ''))}`
    setJoined(true)
  }

  return (
    <section ref={ref} id="download" className="beat beat--tall" data-beat="5">
      <div className="beat__sticky">
        <div className="container">
          <div className="beat__inner beat__inner--wide" style={{ textAlign: 'center', justifyItems: 'center' }}>
            <span className="beat__index" data-reveal>
              BEAT 05 / 05
            </span>
            <span data-reveal>
              <Eyebrow>GET BEAM</Eyebrow>
            </span>
            <h2 className="display-lg" data-reveal>
              Cut the desk.
              <br />
              Keep the <span className="display-accent">thread</span>.
            </h2>
            <p className="lede" data-reveal style={{ marginInline: 'auto' }}>
              Free and open source. No accounts, no cloud, nothing to sign up for — pair your
              devices and go.
            </p>

            <InstallCommand />

            <p className="microcopy" data-reveal style={{ marginTop: '1.6rem' }}>
              OR GRAB A BUILD DIRECTLY
            </p>

            <div className="dl-grid">
              {PLATFORMS.map((p) => (
                <a
                  key={p.os}
                  className="glass dl-card"
                  href={p.href}
                  target="_blank"
                  rel="noreferrer"
                  data-reveal
                  style={'soon' in p && p.soon ? { opacity: 0.55 } : undefined}
                >
                  <span className="dl-card__role">{p.role}</span>
                  <span className="dl-card__os">{p.os}</span>
                  <span className="dl-card__note">{p.note}</span>
                </a>
              ))}
            </div>

            {joined ? (
              <p className="access-ok" role="status">
                ✓ THREAD REQUESTED — CHECK YOUR MAIL CLIENT
              </p>
            ) : (
              <form className="access-form" onSubmit={onSubmit} data-reveal>
                <input
                  type="email"
                  name="email"
                  required
                  placeholder="you@machine.dev"
                  aria-label="Email for early access"
                />
                <Button>Join early access</Button>
              </form>
            )}

            <p className="microcopy" data-reveal>
              SELF-HOSTABLE · SIDELOAD-FRIENDLY · ANONYMOUS STATS, OPT-OUT
            </p>
          </div>
        </div>
      </div>
    </section>
  )
}
