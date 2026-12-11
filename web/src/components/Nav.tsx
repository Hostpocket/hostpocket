import { scrollToTarget } from '../lib/scroll'
import './Nav.css'

const LINKS = [
  { href: '#dashboard', label: 'Dashboard' },
  { href: '#capabilities', label: 'Features' },
  { href: '#privacy', label: 'Privacy' },
  { href: '#download', label: 'Download' },
]

export function Nav() {
  return (
    <header className="nav">
      <a
        className="nav__brand mono"
        href="#top"
        onClick={(e) => {
          e.preventDefault()
          scrollToTarget('#top')
        }}
      >
        <span className="nav__dot" />
        BEAM
      </a>
      <nav className="nav__links" aria-label="Primary">
        {LINKS.map((l) => (
          <a
            key={l.href}
            href={l.href}
            onClick={(e) => {
              e.preventDefault()
              scrollToTarget(l.href)
            }}
          >
            {l.label}
          </a>
        ))}
        <a
          className="nav__cta"
          href="#download"
          onClick={(e) => {
            e.preventDefault()
            scrollToTarget('#download')
          }}
        >
          Get Hostpocket
        </a>
      </nav>
    </header>
  )
}
