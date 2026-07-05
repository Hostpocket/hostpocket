import { useReveal } from '../lib/useReveal'
import { Eyebrow, GlassCard } from '../components/ui'

const SPECS = [
  {
    k: 'PURE P2P WEBRTC',
    v: 'Screen, keystrokes, and terminal travel directly between your phone and your computer. No relay reads your traffic.',
  },
  {
    k: 'DTLS-SRTP · E2EE',
    v: 'Every frame and every keypress is end-to-end encrypted on the wire, phone to computer.',
  },
  {
    k: 'ED25519 IDENTITIES',
    v: 'Each device holds its own cryptographic identity. You pair devices, not accounts.',
  },
  {
    k: 'DEVICE ALLOW-LISTING',
    v: 'New phones must be approved on the computer itself. Nothing connects that you did not physically allow.',
  },
  {
    k: 'ARGON2 MASTER PASSWORD',
    v: 'Checked phone-to-computer, never sent to any server. There is no server that could leak it.',
  },
  {
    k: 'OPEN SOURCE · SELF-HOST',
    v: 'Free, open source, self-hostable. No accounts, no cloud storage of anything, ever.',
  },
]

/** Two devices, a braided E2EE thread, and a blind signaling server off-path. */
function P2PDiagram() {
  return (
    <svg viewBox="0 0 640 180" role="img" aria-label="Diagram: phone and computer connected directly by an encrypted braided line; a blind signaling server sits outside the data path and cannot see the stream.">
      {/* Braided thread: two interleaved sine paths */}
      <path
        d="M 90 110 C 170 90, 210 130, 290 110 S 410 90, 470 110"
        fill="none"
        stroke="#62e88b"
        strokeWidth="2"
      />
      <path
        d="M 90 110 C 170 130, 210 90, 290 110 S 410 130, 470 110"
        fill="none"
        stroke="#62e88b"
        strokeWidth="2"
        opacity="0.55"
      />
      {/* Computer node */}
      <rect x="40" y="86" width="52" height="34" rx="4" fill="none" stroke="#f4f2ee" strokeOpacity="0.7" strokeWidth="1.5" />
      <line x1="30" y1="128" x2="102" y2="128" stroke="#f4f2ee" strokeOpacity="0.7" strokeWidth="1.5" />
      <text x="66" y="152" textAnchor="middle" fill="#f4f2ee" fillOpacity="0.5" fontSize="10" fontFamily="monospace" letterSpacing="2">COMPUTER</text>
      {/* Phone node */}
      <rect x="470" y="82" width="26" height="48" rx="5" fill="none" stroke="#f4f2ee" strokeOpacity="0.7" strokeWidth="1.5" />
      <text x="483" y="152" textAnchor="middle" fill="#f4f2ee" fillOpacity="0.5" fontSize="10" fontFamily="monospace" letterSpacing="2">PHONE</text>
      {/* E2EE label + lock */}
      <text x="283" y="88" textAnchor="middle" fill="#62e88b" fontSize="10" fontFamily="monospace" letterSpacing="2">DTLS-SRTP · E2EE</text>
      {/* Blind signaling server, off the path */}
      <g opacity="0.55">
        <rect x="560" y="28" width="40" height="26" rx="3" fill="none" stroke="#8a8a90" strokeWidth="1.2" />
        <line x1="497" y1="86" x2="558" y2="52" stroke="#8a8a90" strokeWidth="1" strokeDasharray="3 4" />
        <line x1="92" y1="86" x2="556" y2="34" stroke="#8a8a90" strokeWidth="1" strokeDasharray="3 4" />
        <text x="580" y="70" textAnchor="middle" fill="#8a8a90" fontSize="9" fontFamily="monospace">SIGNALING</text>
        <text x="580" y="82" textAnchor="middle" fill="#8a8a90" fontSize="9" fontFamily="monospace">(BLIND)</text>
      </g>
      <text x="320" y="172" textAnchor="middle" fill="#8a8a90" fontSize="9" fontFamily="monospace" letterSpacing="1">INTRODUCES THE DEVICES · THEN STEPS ASIDE · CANNOT SEE THE STREAM</text>
    </svg>
  )
}

export function PrivateByConstruction({ reducedMotion }: { reducedMotion: boolean }) {
  const ref = useReveal<HTMLElement>(reducedMotion)

  return (
    <section ref={ref} id="privacy" className="beat beat--tall" data-beat="4">
      <div className="beat__sticky">
        <div className="container">
          <div className="beat__inner beat__inner--wide">
            <span className="beat__index" data-reveal>
              BEAT 04 / 05
            </span>
            <span data-reveal>
              <Eyebrow>TRUST</Eyebrow>
            </span>
            <h2 className="display-lg" data-reveal>
              Private by
              <br />
              construction
            </h2>
            <p className="lede" data-reveal>
              Not private by policy — private by construction. The thread between your devices is
              braided shut, and there is no cloud in the middle to trust.
            </p>

            <div className="spec-grid">
              {SPECS.map((s) => (
                <div key={s.k} data-reveal>
                  <GlassCard className="spec-card">
                    <span className="spec-card__k">{s.k}</span>
                    <span className="spec-card__v">{s.v}</span>
                  </GlassCard>
                </div>
              ))}
            </div>

            <div data-reveal>
              <GlassCard className="p2p-diagram">
                <P2PDiagram />
              </GlassCard>
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}
