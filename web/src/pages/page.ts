import './page.css'
import { startTracking, track } from '../lib/track'

startTracking()

const $ = <T extends HTMLElement>(q: string) => document.querySelector<T>(q)

/* Copy buttons */
document.querySelectorAll<HTMLButtonElement>('[data-copy]').forEach((b) => {
  b.addEventListener('click', async () => {
    const code = b.parentElement!.querySelector('code')!
    try {
      await navigator.clipboard.writeText(code.textContent!)
      b.textContent = 'Copied'
      b.classList.add('done')
    } catch {
      getSelection()?.selectAllChildren(code)
      b.textContent = 'Press copy'
    }
    setTimeout(() => {
      b.textContent = 'Copy'
      b.classList.remove('done')
    }, 1800)
  })
})

/* The app demo: plays only while visible, never for reduced motion, and can
   always be paused. */
const demo = $<HTMLVideoElement>('#demo')
const pause = $<HTMLButtonElement>('#pause')
if (demo && pause) {
  let wanted = !matchMedia('(prefers-reduced-motion: reduce)').matches
  const sync = () => {
    pause.textContent = wanted ? 'Pause' : 'Play'
    pause.setAttribute('aria-pressed', String(!wanted))
  }
  const run = (visible: boolean) => {
    if (wanted && visible) demo.play().catch(() => {})
    else demo.pause()
  }
  let visible = true
  new IntersectionObserver(([e]) => run((visible = e.isIntersecting))).observe(demo)
  pause.addEventListener('click', () => {
    wanted = !wanted
    sync()
    run(visible)
  })
  sync()
}

/* Setup starts on a computer. Someone reading this on a phone needs the link
   over there, not a download they can't use here. */
const primary = $<HTMLAnchorElement>('#primary')
if (primary && matchMedia('(pointer: coarse) and (max-width: 56rem)').matches && 'share' in navigator) {
  primary.textContent = 'Send it to my computer'
  primary.dataset.track = 'send_to_self'
  primary.addEventListener('click', (e) => {
    e.preventDefault()
    navigator
      .share({ title: 'Hostpocket', text: 'Set up Hostpocket on this computer', url: 'https://hostpocket.vercel.app/?src=self#download' })
      .catch(() => {})
  })
}

const film = $<HTMLVideoElement>('.film')
film?.addEventListener('play', () => track('cta_click', { cta: 'film_play', at_s: Math.round(film.currentTime) }))
film?.addEventListener('ended', () => track('cta_click', { cta: 'film_finished' }))
