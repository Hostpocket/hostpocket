import { Suspense } from 'react'
import { Canvas } from '@react-three/fiber'
import { EffectComposer, Bloom, Vignette } from '@react-three/postprocessing'
import { Laptop } from './Laptop'
import { Phone } from './Phone'
import { Thread } from './Thread'
import { CameraRig } from './CameraRig'
import { Ambient } from './Ambient'
import { LAPTOP_POS } from './layout'

interface SceneProps {
  reducedMotion?: boolean
}

/**
 * The single fixed R3F canvas behind the whole page.
 * All narrative motion is driven by scrollState (see lib/state.ts).
 */
export function Scene({ reducedMotion = false }: SceneProps) {
  return (
    <div className="scene-root" aria-hidden="true">
      <Canvas
        dpr={[1, 1.75]}
        gl={{ antialias: true, powerPreference: 'high-performance' }}
        camera={{ position: [0.7, 0.95, 4.8], fov: 42, near: 0.1, far: 40 }}
      >
        <color attach="background" args={['#070709']} />
        <fog attach="fog" args={['#070709', 7, 16]} />

        {/* Lighting: dim key + cool rim so silhouettes read */}
        <ambientLight intensity={0.12} />
        <directionalLight position={[3, 5, 2]} intensity={0.35} color="#cfd4ff" />
        <directionalLight position={[-4, 2, -3]} intensity={0.5} color="#62e88b" />

        <Suspense fallback={null}>
          <Laptop position={LAPTOP_POS} reducedMotion={reducedMotion} />
          <Phone reducedMotion={reducedMotion} />
          <Thread reducedMotion={reducedMotion} />
          <Ambient reducedMotion={reducedMotion} />
        </Suspense>

        <CameraRig reducedMotion={reducedMotion} />

        <EffectComposer>
          <Bloom
            intensity={0.9}
            luminanceThreshold={0.25}
            luminanceSmoothing={0.65}
            mipmapBlur
          />
          <Vignette eskil={false} offset={0.18} darkness={0.85} />
        </EffectComposer>
      </Canvas>
    </div>
  )
}
