import { Suspense, lazy, useEffect, useRef } from 'react'
import { Nav } from './components/Nav'

const Scene = lazy(() => import('./3d/Scene').then((m) => ({ default: m.Scene })))
import { Hero } from './sections/Hero'
import { Watch } from './sections/Watch'
import { AgentNeverSleeps } from './sections/AgentNeverSleeps'
import { HadToBeThere } from './sections/HadToBeThere'
import { StayTethered } from './sections/StayTethered'
import { Capabilities } from './sections/Capabilities'
import { PrivateByConstruction } from './sections/PrivateByConstruction'
import { GetTether } from './sections/GetTether'
import { InstallGuides } from './sections/InstallGuides'
import { Footer } from './sections/Footer'
import { initSmoothScroll, initNarrativeDriver, initPointerParallax, ScrollTrigger } from './lib/scroll'
import { usePrefersReducedMotion } from './lib/usePrefersReducedMotion'
import './sections/sections.css'

export default function App() {
  const pageRef = useRef<HTMLDivElement>(null)
  const reducedMotion = usePrefersReducedMotion()

  useEffect(() => {
    if (reducedMotion || !pageRef.current) return

    const cleanups = [
      initSmoothScroll(),
      initNarrativeDriver(pageRef.current),
      initPointerParallax(),
    ]
    // Layout settles after fonts/canvas mount.
    const t = window.setTimeout(() => ScrollTrigger.refresh(), 300)

    return () => {
      window.clearTimeout(t)
      cleanups.forEach((fn) => fn())
    }
  }, [reducedMotion])

  return (
    <>
      {/* Fixed 3D layer behind everything (code-split: three.js loads async) */}
      <Suspense fallback={null}>
        <Scene reducedMotion={reducedMotion} />
      </Suspense>

      <Nav />

      <div className="page" ref={pageRef}>
        <Hero reducedMotion={reducedMotion} />
        <Watch reducedMotion={reducedMotion} />
        <AgentNeverSleeps reducedMotion={reducedMotion} />
        <HadToBeThere reducedMotion={reducedMotion} />
        <StayTethered reducedMotion={reducedMotion} />
        <Capabilities reducedMotion={reducedMotion} />
        <PrivateByConstruction reducedMotion={reducedMotion} />
        <GetTether reducedMotion={reducedMotion} />
        <InstallGuides reducedMotion={reducedMotion} />
        <Footer />
      </div>
    </>
  )
}
