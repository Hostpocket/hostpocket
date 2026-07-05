import { useMemo, useRef } from 'react'
import { useFrame } from '@react-three/fiber'
import { AdditiveBlending, Points } from 'three'

const COUNT = 260

interface AmbientProps {
  reducedMotion?: boolean
}

/** Slow-drifting dust motes: depth cue + quiet life in the dark. */
export function Ambient({ reducedMotion = false }: AmbientProps) {
  const points = useRef<Points>(null)

  const positions = useMemo(() => {
    const arr = new Float32Array(COUNT * 3)
    for (let i = 0; i < COUNT; i++) {
      arr[i * 3] = (Math.random() - 0.5) * 16
      arr[i * 3 + 1] = Math.random() * 7 - 1.5
      arr[i * 3 + 2] = (Math.random() - 0.5) * 12
    }
    return arr
  }, [])

  useFrame(({ clock }) => {
    if (points.current && !reducedMotion) {
      points.current.rotation.y = clock.elapsedTime * 0.012
    }
  })

  return (
    <points ref={points}>
      <bufferGeometry>
        <bufferAttribute attach="attributes-position" args={[positions, 3]} />
      </bufferGeometry>
      <pointsMaterial
        color="#62e88b"
        size={0.015}
        transparent
        opacity={0.35}
        blending={AdditiveBlending}
        depthWrite={false}
        sizeAttenuation
      />
    </points>
  )
}
