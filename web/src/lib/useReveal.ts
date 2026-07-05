import { useLayoutEffect, useRef } from 'react'
import { gsap } from './scroll'

/**
 * Scroll-reveal for a section: children marked [data-reveal] rise + fade in
 * as they enter the viewport. Skipped entirely under reduced motion.
 */
export function useReveal<T extends HTMLElement>(reducedMotion: boolean) {
  const ref = useRef<T>(null)

  useLayoutEffect(() => {
    const root = ref.current
    if (reducedMotion || !root) return

    const q = gsap.utils.selector(root)
    const tweens = q('[data-reveal]').map((el, i) =>
      gsap.fromTo(
        el,
        { opacity: 0, y: 46 },
        {
          opacity: 1,
          y: 0,
          duration: 1.1,
          ease: 'power3.out',
          delay: (i % 4) * 0.08,
          scrollTrigger: { trigger: el as Element, start: 'top 88%' },
        },
      ),
    )

    return () => {
      tweens.forEach((tw) => {
        tw.scrollTrigger?.kill()
        tw.kill()
      })
    }
  }, [reducedMotion])

  return ref
}
