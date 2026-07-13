const RELEASES = 'https://github.com/ggaryaman12/tether-releases'
const WEB_APP = 'https://web-gold-three-59.vercel.app'

export function Footer() {
  return (
    <footer className="footer">
      <div className="container footer__inner">
        <span className="mono" style={{ letterSpacing: '0.3em', fontSize: '0.8rem' }}>
          TETHER
        </span>
        <nav className="footer__links" aria-label="Footer">
          <a href={WEB_APP} target="_blank" rel="noreferrer">
            Web app
          </a>
          <a href={RELEASES} target="_blank" rel="noreferrer">
            Downloads
          </a>
          <a href={`${RELEASES}#install`} target="_blank" rel="noreferrer">
            Install guides
          </a>
          <a href="/learn" rel="noreferrer">
            How it works
          </a>
        </nav>
        <span className="footer__note">
          P2P · E2EE · YOUR MACHINES, YOUR KEYS, NOBODY'S CLOUD
        </span>
      </div>
    </footer>
  )
}
