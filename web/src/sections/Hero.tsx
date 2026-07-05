import { useReveal } from '../lib/useReveal'
import { Eyebrow, Button } from '../components/ui'

export function Hero({ reducedMotion }: { reducedMotion: boolean }) {
  const ref = useReveal<HTMLElement>(reducedMotion)

  return (
    <section ref={ref} id="top" className="hero">
      <div className="container">
        <div className="beat__inner">
          <span data-reveal>
            <Eyebrow>ALWAYS-ON AI CONTROL</Eyebrow>
          </span>
          <h1 className="display-xl hero__title" data-reveal>
            Tether
          </h1>
          <p className="display-md hero__sub" data-reveal>
            Phone remote for your <span className="display-accent">always-on</span> AI coding
            agents.
          </p>
          <p className="lede" data-reveal>
            Your agents build, test, and refactor for hours — then stop cold the moment they need
            you. Tether puts approve, interrupt, reply, live terminal, and a full remote desktop in
            your pocket. Peer-to-peer, end-to-end encrypted, no cloud.
          </p>
          <div className="hero__ctas" data-reveal>
            <Button href="#download">Get Tether</Button>
            <Button href="#dashboard" variant="ghost">
              See agent dashboard
            </Button>
          </div>
        </div>
      </div>
      {!reducedMotion && (
        <div className="scroll-hint" aria-hidden="true">
          <span>SCROLL</span>
          <span className="scroll-hint__line" />
        </div>
      )}
    </section>
  )
}
