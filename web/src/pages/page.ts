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

/* Motion. The 3D scene loads after the page is readable, and only where it
   will run well. Everywhere else the app video (or its still) stands in.
   Either way one button stops it. */
const pause = $<HTMLButtonElement>('#pause')
const scene = $('.scene')
let wanted = !matchMedia('(prefers-reduced-motion: reduce)').matches
let apply = () => {}
const sync = () => {
  if (!pause) return
  pause.textContent = wanted ? 'Pause' : 'Play'
  pause.setAttribute('aria-pressed', String(!wanted))
  apply()
}
pause?.addEventListener('click', () => {
  wanted = !wanted
  sync()
})

const demo = $<HTMLVideoElement>('#demo')
function playVideo() {
  if (!demo) return
  let visible = false
  apply = () => {
    if (wanted && visible) demo.play().catch(() => {})
    else demo.pause()
  }
  new IntersectionObserver(([e]) => {
    visible = e.isIntersecting
    apply()
  }).observe(demo)
  sync()
}

async function play3d(host: HTMLElement) {
  const parts = [...document.querySelectorAll<HTMLElement>('.act, .chapter')]
  const s = parts[0].matches('.act')
    ? await (await import('../scene/home')).startHome(host, parts)
    : await (await import('../scene/how')).startHow(host, parts)
  document.documentElement.classList.add('in3d')
  apply = () => s.pause(!wanted)
  sync()
}

if (scene) {
  const go = async () => {
    const { canDo3d } = await import('../scene/can')
    if (!canDo3d()) return demo ? playVideo() : pause?.remove()
    play3d(scene).catch(() => (demo ? playVideo() : pause?.remove()))
  }
  if (document.readyState === 'complete') go()
  else addEventListener('load', go)
}

/* Features: show only what works on the chosen computer. */
const shown = $<HTMLOutputElement>('#shown')
document.querySelectorAll<HTMLInputElement>('input[name=os]').forEach((r) =>
  r.addEventListener('change', () => {
    let n = 0
    document.querySelectorAll<HTMLElement>('[data-on]').forEach((li) => {
      li.hidden = !!r.value && !li.dataset.on!.split(' ').includes(r.value)
      if (!li.hidden) n++
    })
    document.querySelectorAll<HTMLElement>('.book section').forEach((s) => {
      s.hidden = !s.querySelector('[data-on]:not([hidden])')
      const link = $(`.toc a[href="#${s.id}"]`)
      if (link) link.parentElement!.hidden = s.hidden
    })
    shown!.textContent = n === 1 ? '1 feature' : `${n} features`
    track('cta_click', { cta: `features_os:${r.value || 'any'}` })
  }),
)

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

/* Where am I in the list */
const spy = new IntersectionObserver(
  (es) => es.forEach((e) => {
    if (!e.isIntersecting) return
    document.querySelectorAll('.toc a').forEach((a) => a.toggleAttribute('aria-current', a.getAttribute('href') === `#${e.target.id}`))
  }),
  { rootMargin: '-20% 0px -70% 0px' },
)
document.querySelectorAll('.book section').forEach((s) => spy.observe(s))

const film = $<HTMLVideoElement>('.film')
film?.addEventListener('play', () => track('cta_click', { cta: 'film_play', at_s: Math.round(film.currentTime) }))
film?.addEventListener('ended', () => track('cta_click', { cta: 'film_finished' }))
