import { useReveal } from '../lib/useReveal'
import { Eyebrow, GlassCard, StateChip } from '../components/ui'

const AGENTS = [
  {
    name: 'api-refactor',
    state: 'running' as const,
    task: 'Rewriting the auth middleware and query layer across 214 files.',
    meta: '2H 14M · TESTS 412/412',
  },
  {
    name: 'ci-hardener',
    state: 'running' as const,
    task: 'Running the full integration suite against three environments.',
    meta: '48M · BUILD 34.2S',
  },
  {
    name: 'docs-writer',
    state: 'idle' as const,
    task: 'Regenerated API docs for 11 modules. Waiting for the next diff.',
    meta: 'FINISHED 22M AGO',
  },
]

export function AgentNeverSleeps({ reducedMotion }: { reducedMotion: boolean }) {
  const ref = useReveal<HTMLElement>(reducedMotion)

  return (
    <section ref={ref} className="beat beat--tall" data-beat="1">
      <div className="beat__sticky">
        <div className="container">
          <div className="beat__inner beat__inner--wide">
            <span className="beat__index" data-reveal>
              BEAT 01 / 05
            </span>
            <span data-reveal>
              <Eyebrow>THE AGENT</Eyebrow>
            </span>
            <h2 className="display-lg" data-reveal>
              Your agent
              <br />
              never sleeps
            </h2>
            <p className="lede" data-reveal>
              AI coding agents run for hours on your machine — orchestrating builds, sweeping test
              suites, refactoring whole subsystems. A humming core of computation that doesn't
              need coffee breaks.
            </p>
            <div className="card-grid">
              {AGENTS.map((a) => (
                <div key={a.name} data-reveal>
                  <GlassCard className="agent-card">
                    <StateChip state={a.state} />
                    <div className="agent-card__name">{a.name}</div>
                    <p className="agent-card__task">{a.task}</p>
                    <div className="agent-card__meta">{a.meta}</div>
                  </GlassCard>
                </div>
              ))}
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}
