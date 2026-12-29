/**
 * Anonymous landing-page analytics → hostpocket-stats (same pipeline as the
 * app). What it records: a page view (with where the visitor came from:
 * ?src= / utm_source / referrer host), which sections were seen, and which
 * buttons were clicked. No cookies, no IP stored, no fingerprinting — a
 * random id in localStorage so a return visit isn't a new person.
 * Respects Do Not Track.
 */
const ENDPOINT = 'https://hostpocket-stats.vercel.app/api/t'
const AID_KEY = 'hp.aid.v1'
const VERSION = 'landing'

const off = () => {
  try {
    return location.protocol === 'file:'
      || ['localhost', '127.0.0.1', '[::1]'].includes(location.hostname)
      || navigator.doNotTrack === '1'
      || new URLSearchParams(location.search).has('notrack')
  } catch {
    return false
  }
}

function aid(): string {
  try {
    let a = localStorage.getItem(AID_KEY)
    if (!a) {
      a = crypto.randomUUID()
      localStorage.setItem(AID_KEY, a)
    }
    return a
  } catch {
    return crypto.randomUUID()
  }
}

const team = (() => {
  try {
    const q = new URLSearchParams(location.search).get('team')
    if (q === '1') localStorage.setItem('hp.team', '1')
    if (q === '0') localStorage.removeItem('hp.team')
    return localStorage.getItem('hp.team') === '1'
  } catch {
    return false
  }
})()

function refSource(): string {
  const q = new URLSearchParams(location.search)
  const s = q.get('src') || q.get('utm_source')
  if (s) return s.toLowerCase().replace(/[^a-z0-9_-]/g, '').slice(0, 24)
  try {
    const h = new URL(document.referrer).hostname.replace(/^www\./, '')
    if (!h || h === location.hostname) return 'direct'
    if (h.includes('instagram')) return 'instagram'
    if (h.includes('linkedin') || h === 'lnkd.in') return 'linkedin'
    if (h.includes('reddit')) return 'reddit'
    if (h === 't.co' || h.includes('twitter') || h === 'x.com') return 'x'
    if (h.includes('github')) return 'github'
    if (h.includes('google')) return 'google'
    if (h.includes('youtube')) return 'youtube'
    if (h.includes('ycombinator')) return 'hn'
    return h.slice(0, 24)
  } catch {
    return 'direct'
  }
}

// Remember the first-touch source for this browser so a later click still
// knows the visitor originally came from e.g. Instagram.
const SRC = (() => {
  const now = refSource()
  try {
    const first = localStorage.getItem('hp.src')
    if (!first || (first === 'direct' && now !== 'direct')) localStorage.setItem('hp.src', now)
    return localStorage.getItem('hp.src') || now
  } catch {
    return now
  }
})()

export function track(event: string, props: Record<string, unknown> = {}) {
  if (off()) return
  const body = JSON.stringify({
    aid: aid(),
    event,
    platform: 'landing',
    app_version: VERSION,
    props: { ...props, src: SRC, ...(team ? { team: true } : {}) },
  })
  try {
    if (navigator.sendBeacon?.(ENDPOINT, body)) return
  } catch {
    /* fall through */
  }
  fetch(ENDPOINT, { method: 'POST', body, keepalive: true, mode: 'no-cors' }).catch(() => {})
}

function formFactor() {
  const s = Math.min(screen.width, screen.height)
  return s < 600 ? 'phone' : s < 1000 ? 'tablet' : 'desktop'
}

function osName() {
  const ua = navigator.userAgent
  if (/iphone|ipad/i.test(ua)) return 'ios'
  if (/android/i.test(ua)) return 'android'
  if (/windows/i.test(ua)) return 'windows'
  if (/mac os x|macintosh/i.test(ua)) return 'mac'
  if (/linux/i.test(ua)) return 'linux'
  return 'other'
}

/** What a click on this link means, or null if it isn't worth counting. */
function ctaOf(a: HTMLAnchorElement): string | null {
  const h = a.href
  const dl = h.match(/\/dl\/([a-z0-9.-]+)/i)
  if (dl) return `download:${dl[1]}`
  if (/hostpocket-app\.vercel\.app|web-gold-three-59/.test(h)) return 'open_webapp'
  if (/github\.com/.test(h)) return 'github'
  if (a.hash && a.origin === location.origin) return `nav:${a.hash.slice(1, 20)}`
  return null
}

let started = false
export function startTracking() {
  if (started || off()) return
  started = true
  const t0 = Date.now()
  track('page_view', {
    path: location.pathname.slice(0, 32),
    ff: formFactor(),
    os: osName(),
    landing_domain: location.hostname.startsWith('hostpocket') ? 'new' : 'legacy',
  })

  // Clicks: downloads, web app, GitHub, in-page nav, and anything marked
  // data-track="name" (e.g. the COPY install-command buttons).
  document.addEventListener(
    'click',
    (ev) => {
      const el = ev.target as HTMLElement | null
      const marked = el?.closest<HTMLElement>('[data-track]')
      if (marked) {
        track('cta_click', { cta: marked.dataset.track!.slice(0, 40), os: osName() })
        return
      }
      const a = el?.closest('a')
      if (!a) return
      const cta = ctaOf(a)
      if (!cta) return
      // Carry the original source onto the download / web-app link so the
      // download row says "landing via instagram", not just "landing".
      try {
        const u = new URL(a.href)
        if (/\/dl\/|hostpocket-app|web-gold-three-59/.test(a.href)) {
          if (!u.searchParams.has('src')) u.searchParams.set('src', 'landing')
          u.searchParams.set('via', SRC)
          a.href = u.toString()
        }
      } catch {
        /* keep the original link */
      }
      track('cta_click', { cta: cta.slice(0, 40), os: osName() })
    },
    { capture: true },
  )

  // Which sections people actually reach (scroll depth, by meaning).
  const seen = new Set<string>()
  const io = new IntersectionObserver(
    (entries) => {
      for (const e of entries) {
        const id = (e.target as HTMLElement).id
        if (!e.isIntersecting || !id || seen.has(id)) continue
        seen.add(id)
        track('section_view', { section: id.slice(0, 24), at_s: Math.round((Date.now() - t0) / 1000) })
      }
    },
    // Counts once its top is well on screen. A share of the section itself
    // would never be reached by one taller than the phone.
    { rootMargin: '0px 0px -35% 0px' },
  )
  const watch = () => document.querySelectorAll('section[id], [data-section]').forEach((n) => io.observe(n))
  watch()
  window.setTimeout(watch, 1500) // lazily rendered sections
}
