import { useReveal } from '../lib/useReveal'
import { Eyebrow, GlassCard } from '../components/ui'

const FEATURES = [
  {
    tag: '01 · DASHBOARD',
    title: 'Every agent, live',
    body: 'RUNNING / NEEDS YOUR CALL / IDLE — the state of every session at a glance, streamed to your phone the second it changes.',
  },
  {
    tag: '02 · ONE TAP',
    title: 'Approve · interrupt · reply',
    body: 'Unblock a permission prompt, kill a runaway task, or type a follow-up instruction without leaving the couch.',
  },
  {
    tag: '03 · TERMINAL',
    title: 'Live terminal stream',
    body: "Watch the agent's terminal scroll in real time. What it sees, you see — latency measured in keystrokes, not refreshes.",
  },
  {
    tag: '04 · FULL CONTROL',
    title: 'Complete remote desktop',
    body: '60fps hardware-encoded video with sub-100ms touch input. Pinch to zoom, full keyboard, and three interaction modes.',
    modes: ['TOUCH', 'CURSOR', 'DRAG'],
  },
]

export function StayTethered({ reducedMotion }: { reducedMotion: boolean }) {
  const ref = useReveal<HTMLElement>(reducedMotion)

  return (
    <section ref={ref} id="dashboard" className="beat beat--tall" data-beat="3">
      <div className="beat__sticky">
        <div className="container">
          <div className="beat__inner beat__inner--wide">
            <span className="beat__index" data-reveal>
              BEAT 03 / 05
            </span>
            <span data-reveal>
              <Eyebrow>THE FIX</Eyebrow>
            </span>
            <h2 className="display-lg" data-reveal>
              Stay tethered
              <br />
              from <span className="display-accent">anywhere</span>
            </h2>
            <p className="lede" data-reveal>
              Your phone becomes the other end of the thread. Everything the agent needs from you,
              one tap away — and when one tap isn't enough, the whole machine is.
            </p>

            <div className="card-grid">
              {FEATURES.map((f) => (
                <div key={f.tag} data-reveal>
                  <GlassCard className="feature-card">
                    <span className="feature-card__tag">{f.tag}</span>
                    <h3>{f.title}</h3>
                    <p>{f.body}</p>
                    {f.modes && (
                      <div className="mode-pills">
                        {f.modes.map((m) => (
                          <span key={m}>{m}</span>
                        ))}
                      </div>
                    )}
                  </GlassCard>
                </div>
              ))}
            </div>

            <div data-reveal>
              <GlassCard className="term" aria-hidden="true">
                <div className="term__line--dim">tether › streaming api-refactor (p2p · e2ee)</div>
                <div className="term__line--ok">✓ tests 412/412 passing</div>
                <div>→ rewriting auth middleware…</div>
                <div>
                  → optimizing query layer… <span className="term__cursor" />
                </div>
              </GlassCard>
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}
