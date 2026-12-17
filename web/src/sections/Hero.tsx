import { useReveal } from '../lib/useReveal'
import { Eyebrow, Button } from '../components/ui'

export function Hero({ reducedMotion }: { reducedMotion: boolean }) {
  const ref = useReveal<HTMLElement>(reducedMotion)

  return (
    <section ref={ref} id="top" className="hero">
      <div className="container">
        <div className="beat__inner">
          <span data-reveal>
            <Eyebrow>REMOTE DESKTOP · SSH · FROM ANYWHERE</Eyebrow>
          </span>
          <h1 className="display-xl hero__title" data-reveal>
            Hostpocket
          </h1>
          <p className="display-md hero__sub" data-reveal>
            Any computer. <span className="display-accent">Anywhere.</span> In your hand.
          </p>
          <p className="lede" data-reveal>
            See its screen, touch its controls, run its terminal, manage your servers over SSH —
            and steer your always-on AI agents. From your phone or any browser. Free,
            peer-to-peer, end-to-end encrypted. No account, no cloud in the middle.
          </p>
          <div className="hero__ctas" data-reveal>
            <Button href="https://web-gold-three-59.vercel.app">Open the web app</Button>
            <Button href="#download" variant="ghost">
              Get the apps
            </Button>
            <Button href="#watch" variant="ghost">
              ▶ Watch the film
            </Button>
          </div>
          <p className="microcopy" data-reveal style={{ marginTop: '0.9rem' }}>
            RUNS IN YOUR BROWSER · NO INSTALL · ADD TO HOME SCREEN FOR THE FULL-APP FEEL
          </p>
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
