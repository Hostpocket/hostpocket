import './page.css'
import { startTracking, track } from '../lib/track'

startTracking()

const $ = <T extends HTMLElement>(selector: string) => document.querySelector<T>(selector)
const motion = matchMedia('(prefers-reduced-motion: reduce)')
const easing = 'cubic-bezier(0.23, 1, 0.32, 1)'

/* Copy the existing install commands, with a selectable-text fallback. */
document.querySelectorAll<HTMLButtonElement>('[data-copy]').forEach((button) => {
  let timer: ReturnType<typeof setTimeout> | undefined
  button.addEventListener('click', async () => {
    const code = button.parentElement?.querySelector('code')
    if (!code) return
    clearTimeout(timer)
    const status = $('.copy-status')
    try {
      await navigator.clipboard.writeText(code.textContent ?? '')
      button.textContent = 'Copied'
      button.classList.add('done')
      if (status) status.textContent = 'Install command copied.'
    } catch {
      code.focus()
      getSelection()?.selectAllChildren(code)
      button.textContent = 'Select copy'
      if (status) status.textContent = 'Command selected. Use your device’s Copy action.'
    }
    timer = setTimeout(() => {
      button.textContent = 'Copy'
      button.classList.remove('done')
      if (status) status.textContent = ''
    }, 2000)
  })
})

/* The home page has no WebGL imports, canvas, or rendering loop. Video pauses
   off screen, in a background tab, or when reduced motion is requested. */
const demo = $<HTMLVideoElement>('#demo')
const pause = $<HTMLButtonElement>('#pause')
if (demo && pause) {
  let visible = false
  let wanted = !motion.matches
  const syncButton = () => {
    pause.textContent = demo.paused ? 'Play video' : 'Pause video'
    pause.setAttribute('aria-label', demo.paused ? 'Play launch video' : 'Pause launch video')
    pause.setAttribute('aria-pressed', String(demo.paused))
  }
  const applyPlayback = () => {
    if (wanted && visible && !document.hidden) {
      demo.play().catch(syncButton) // Low Power Mode can require a user tap.
    } else {
      demo.pause()
      syncButton()
    }
  }
  demo.autoplay = wanted
  demo.muted = true
  if (!wanted) demo.pause()
  demo.addEventListener('play', syncButton)
  demo.addEventListener('pause', syncButton)
  pause.addEventListener('click', () => {
    wanted = demo.paused
    applyPlayback()
  })
  new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting
    applyPlayback()
  }, { threshold: 0.05 }).observe(demo)
  motion.addEventListener('change', () => {
    wanted = !motion.matches
    demo.autoplay = wanted
    applyPlayback()
  })
  document.addEventListener('visibilitychange', applyPlayback)
  syncButton()
}

/* Native details and summary provide keyboard and assistive technology
   behavior. Animate only the panel being used, with immediate reduced motion. */
const panels = new Map<HTMLDetailsElement, { animation: Animation; open: boolean }>()
function settlePanel(details: HTMLDetailsElement, open: boolean) {
  const state = panels.get(details)
  panels.delete(details)
  if (state) {
    state.animation.onfinish = null
    state.animation.cancel()
  }
  details.open = open
  details.style.removeProperty('overflow')
  if (!open) details.querySelectorAll('video').forEach((video) => video.pause())
}
document.querySelectorAll<HTMLDetailsElement>('.faq-item').forEach((details) => {
  const summary = details.querySelector('summary')
  if (!summary) return
  summary.addEventListener('click', (event) => {
    if (motion.matches || !details.animate) return // Preserve native fallback.
    event.preventDefault()
    const previous = panels.get(details)
    const open = !(previous?.open ?? details.open)
    const start = details.getBoundingClientRect().height
    if (previous) {
      previous.animation.onfinish = null
      previous.animation.cancel()
    }
    details.open = true
    details.style.overflow = 'hidden'
    const border = parseFloat(getComputedStyle(details).borderTopWidth)
      + parseFloat(getComputedStyle(details).borderBottomWidth)
    const end = open ? details.getBoundingClientRect().height : summary.getBoundingClientRect().height + border
    const animation = details.animate(
      [{ height: `${start}px` }, { height: `${end}px` }],
      { duration: 350, easing },
    )
    panels.set(details, { animation, open })
    animation.onfinish = () => settlePanel(details, open)
  })
  details.addEventListener('toggle', () => {
    if (!details.open) details.querySelectorAll('video').forEach((video) => video.pause())
  })
})
function settlePanels() {
  for (const [details, state] of panels) settlePanel(details, state.open)
}
motion.addEventListener('change', () => { if (motion.matches) settlePanels() })
window.addEventListener('resize', settlePanels)

/* A native scroll strip: touch, keyboard, and optional 44px arrow buttons. */
const strip = $('#feature-strip')
const arrows = [...document.querySelectorAll<HTMLButtonElement>('[data-slide]')]
if (strip) {
  const updateArrows = () => {
    const end = strip.scrollWidth - strip.clientWidth
    arrows.forEach((button) => {
      button.disabled = Number(button.dataset.slide) < 0 ? strip.scrollLeft <= 1 : strip.scrollLeft >= end - 1
    })
  }
  arrows.forEach((button) => button.addEventListener('click', () => {
    const card = strip.querySelector<HTMLElement>('.feature-card')
    const gap = parseFloat(getComputedStyle(strip).columnGap) || 0
    strip.scrollBy({
      left: Number(button.dataset.slide) * ((card?.offsetWidth ?? strip.clientWidth) + gap),
      behavior: motion.matches ? 'instant' : 'smooth',
    })
  }))
  strip.addEventListener('scroll', updateArrows, { passive: true })
  new ResizeObserver(updateArrows).observe(strip)
  updateArrows()
}

/* Mobile navigation remains usable without JavaScript. */
const menu = $<HTMLDetailsElement>('.mobile-menu')
menu?.addEventListener('click', (event) => {
  if ((event.target as Element).closest('a')) menu.open = false
})
document.addEventListener('keydown', (event) => {
  if (event.key === 'Escape' && menu?.open) {
    menu.open = false
    menu.querySelector('summary')?.focus()
  }
})
document.addEventListener('pointerdown', (event) => {
  if (menu?.open && !menu.contains(event.target as Node)) menu.open = false
})

/* Preserve the platform filter and the count on the feature reference page. */
const shown = $<HTMLOutputElement>('#shown')
document.querySelectorAll<HTMLInputElement>('input[name=os]').forEach((radio) =>
  radio.addEventListener('change', () => {
    let count = 0
    document.querySelectorAll<HTMLElement>('[data-on]').forEach((row) => {
      row.hidden = !!radio.value && !row.dataset.on!.split(' ').includes(radio.value)
      if (!row.hidden) count++
    })
    document.querySelectorAll<HTMLElement>('.book section').forEach((section) => {
      section.hidden = !section.querySelector('[data-on]:not([hidden])')
      const link = $(`.toc a[href="#${section.id}"]`)
      if (link?.parentElement) link.parentElement.hidden = section.hidden
    })
    if (shown) shown.textContent = count === 1 ? '1 feature' : `${count} features`
    track('cta_click', { cta: `features_os:${radio.value || 'any'}` })
  }),
)
const spy = new IntersectionObserver((entries) => {
  entries.forEach((entry) => {
    if (!entry.isIntersecting) return
    document.querySelectorAll('.toc a').forEach((link) => {
      if (link.getAttribute('href') === `#${entry.target.id}`) link.setAttribute('aria-current', 'location')
      else link.removeAttribute('aria-current')
    })
  })
}, { rootMargin: '-20% 0px -70% 0px' })
document.querySelectorAll('.book section').forEach((section) => spy.observe(section))

const film = $<HTMLVideoElement>('.film')
film?.addEventListener('play', () => track('cta_click', { cta: 'film_play', at_s: Math.round(film.currentTime) }))
film?.addEventListener('ended', () => track('cta_click', { cta: 'film_finished' }))
document.addEventListener('visibilitychange', () => { if (document.hidden) film?.pause() })

// Real-device clips and words from real people: shown only once there are
// some (public/media/real/real.json). Never filled with made-up quotes.
type Real = { clips?: { src: string; poster?: string; label: string }[]; words?: { text: string; name: string; url?: string }[] }
const real = document.getElementById('real')
if (real) {
  fetch('/media/real/real.json').then((r) => (r.ok ? r.json() : {})).then((d: Real) => {
    const clips = (d.clips ?? []).filter((c) => c.src && c.label)
    const words = (d.words ?? []).filter((w) => w.text && w.name)
    if (!clips.length && !words.length) return
    const box = real.querySelector('.real-clips')!
    for (const c of clips) {
      const v = document.createElement('video')
      Object.assign(v, { src: c.src, muted: true, loop: true, autoplay: true, playsInline: true, preload: 'none' })
      if (c.poster) v.poster = c.poster
      v.setAttribute('aria-label', c.label)
      box.append(v)
    }
    const list = real.querySelector('.real-words')!
    for (const w of words) {
      const li = document.createElement('li')
      const q = document.createElement('blockquote'); q.textContent = w.text
      const by = document.createElement(w.url ? 'a' : 'span'); by.textContent = w.name
      if (w.url && by instanceof HTMLAnchorElement) by.href = w.url
      li.append(q, by); list.append(li)
    }
    real.hidden = false
  }).catch(() => {})
}
