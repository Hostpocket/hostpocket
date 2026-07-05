export function Footer() {
  return (
    <footer className="footer">
      <div className="container footer__inner">
        <span className="mono" style={{ letterSpacing: '0.3em', fontSize: '0.8rem' }}>
          TETHER
        </span>
        <nav className="footer__links" aria-label="Footer">
          <a href="https://github.com/tether" target="_blank" rel="noreferrer">
            GitHub
          </a>
          <a href="https://github.com/tether#docs" target="_blank" rel="noreferrer">
            Docs
          </a>
          <a href="https://github.com/tether#self-hosting" target="_blank" rel="noreferrer">
            Self-hosting
          </a>
          <a href="https://github.com/tether#privacy" target="_blank" rel="noreferrer">
            Privacy
          </a>
        </nav>
        <span className="footer__note">
          P2P · E2EE · YOUR MACHINES, YOUR KEYS, NOBODY'S CLOUD
        </span>
      </div>
    </footer>
  )
}
