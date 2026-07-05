import Lenis from 'lenis'
import gsap from 'gsap'
import { ScrollTrigger } from 'gsap/ScrollTrigger'
import { scrollState } from './state'

gsap.registerPlugin(ScrollTrigger)

export { gsap, ScrollTrigger }

let lenis: Lenis | null = null

/**
 * Boot Lenis and bridge it into GSAP ScrollTrigger.
 * Returns a cleanup function.
 */
export function initSmoothScroll(): () => void {
  lenis = new Lenis({
    duration: 1.15,
    smoothWheel: true,
  })

  lenis.on('scroll', ScrollTrigger.update)

  const raf = (time: number) => {
    lenis?.raf(time * 1000)
  }
  gsap.ticker.add(raf)
  gsap.ticker.lagSmoothing(0)

  return () => {
    gsap.ticker.remove(raf)
    lenis?.destroy()
    lenis = null
  }
}

export function scrollToTarget(target: string): void {
  if (lenis) {
    lenis.scrollTo(target, { offset: 0 })
  } else {
    document.querySelector(target)?.scrollIntoView({ behavior: 'smooth' })
  }
}

/**
 * Master narrative driver: maps whole-page scroll onto scrollState.beat (0→5)
 * plus the derived thread/core parameters the 3D scene consumes.
 *
 * DOM sections mark themselves with [data-beat="n"]; we linearly blend
 * `beat` across each section's span so the 3D scene stays in lockstep
 * with whatever section is on screen.
 */
export function initNarrativeDriver(root: HTMLElement): () => void {
  const sections = Array.from(root.querySelectorAll<HTMLElement>('[data-beat]'))

  const triggers = sections.map((el) => {
    const n = Number(el.dataset.beat)
    return ScrollTrigger.create({
      trigger: el,
      start: 'top bottom',
      end: 'top top',
      onUpdate: (self) => {
        // Entering section n moves beat from (n-1) → n.
        scrollState.beat = n - 1 + self.progress
      },
    })
  })

  // Derived params, updated on every ScrollTrigger tick.
  const derive = () => {
    const b = scrollState.beat
    // Core energy: hot in beat 1, starved in beat 2, restored from beat 3 on.
    const starve = gsap.utils.clamp(0, 1, b - 1) * gsap.utils.clamp(0, 1, 3 - b)
    scrollState.coreEnergy = 1 - 0.72 * starve
    // Packets: quiet until the tether connects in beat 3, calmer again at CTA.
    const connect = gsap.utils.clamp(0, 1, b - 2)
    const settle = gsap.utils.clamp(0, 1, b - 4)
    scrollState.packetFlow = 0.15 + 0.85 * connect - 0.45 * settle
    // Braid ramps through beat 4 and holds.
    scrollState.braid = gsap.utils.clamp(0, 1, b - 3)
  }

  ScrollTrigger.addEventListener('refresh', derive)
  const tick = ScrollTrigger.create({ onUpdate: derive, start: 0, end: 'max' })

  return () => {
    triggers.forEach((t) => t.kill())
    tick.kill()
    ScrollTrigger.removeEventListener('refresh', derive)
  }
}

/** Pointer parallax → scrollState (read by CameraRig). */
export function initPointerParallax(): () => void {
  const onMove = (e: PointerEvent) => {
    scrollState.pointerX = (e.clientX / window.innerWidth) * 2 - 1
    scrollState.pointerY = (e.clientY / window.innerHeight) * 2 - 1
  }
  window.addEventListener('pointermove', onMove, { passive: true })
  return () => window.removeEventListener('pointermove', onMove)
}
