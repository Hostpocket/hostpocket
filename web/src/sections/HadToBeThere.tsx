import { useReveal } from '../lib/useReveal'
import { Eyebrow, GlassCard } from '../components/ui'

export function HadToBeThere({ reducedMotion }: { reducedMotion: boolean }) {
  const ref = useReveal<HTMLElement>(reducedMotion)

  return (
    <section ref={ref} className="beat beat--tall" data-beat="2">
      <div className="beat__sticky">
        <div className="container">
          <div className="beat__inner">
            <span className="beat__index" data-reveal>
              BEAT 02 / 05
            </span>
            <span data-reveal>
              <Eyebrow>THE PROBLEM</Eyebrow>
            </span>
            <h2 className="display-lg" data-reveal>
              But you had
              <br />
              to be there
            </h2>
            <p className="lede" data-reveal>
              Agents stop at exactly the moment they need human judgment. A permission prompt at
              11:43 PM. A migration approval while you're at lunch. The work waits — because you
              weren't at the desk.
            </p>

            <div data-reveal>
              <GlassCard className="perm-card">
                <span className="perm-card__wait">⏸ WAITING FOR YOU · 47 MIN</span>
                <p className="perm-card__q">
                  deploy-agent wants to run <strong>db:migrate</strong> against staging. Allow?
                </p>
                <div className="perm-card__actions" aria-hidden="true">
                  <span className="btn btn--primary">Approve</span>
                  <span className="btn btn--ghost">Deny</span>
                </div>
              </GlassCard>
            </div>

            <span className="away-note" data-reveal>
              YOU · AWAY FROM DESK
            </span>
          </div>
        </div>
      </div>
    </section>
  )
}
