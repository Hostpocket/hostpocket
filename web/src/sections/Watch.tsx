import { useReveal } from '../lib/useReveal'
import { Eyebrow } from '../components/ui'
import { track } from '../lib/track'

/** The 87-second story film, right under the hero. Plays only on tap
 *  (it has a voice-over), poster first so the page stays light. */
export function Watch({ reducedMotion }: { reducedMotion: boolean }) {
  const ref = useReveal<HTMLElement>(reducedMotion)

  return (
    <section ref={ref} id="watch" className="beat watch">
      <div className="container">
        <div className="beat__inner beat__inner--wide">
          <span data-reveal>
            <Eyebrow>WATCH · 87 SECONDS</Eyebrow>
          </span>
          <div className="watch__frame" data-reveal>
            <video
              className="watch__video"
              src="/media/hostpocket-story.mp4"
              poster="/media/hostpocket-story.jpg"
              controls
              playsInline
              preload="none"
              onPlay={(e) => track('cta_click', { cta: 'film_play', at_s: Math.round(e.currentTarget.currentTime) })}
              onEnded={() => track('cta_click', { cta: 'film_finished' })}
            />
          </div>
          <p className="microcopy" data-reveal style={{ marginTop: '0.9rem' }}>
            MUSIC: “DREAMS BECOME REAL” & “INSPIRED” BY KEVIN MACLEOD (INCOMPETECH.COM) · CC BY 4.0
          </p>
        </div>
      </div>
    </section>
  )
}
