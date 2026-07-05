import { useRef } from 'react'
import { useFrame } from '@react-three/fiber'
import { Color, Mesh, MeshStandardMaterial, PointLight } from 'three'
import { scrollState, damp } from '../lib/state'

const HOT = new Color('#62e88b')
const STARVED = new Color('#e8c162')
const tmpColor = new Color()

interface AgentCoreProps {
  position?: [number, number, number]
  reducedMotion?: boolean
}

/**
 * The pulsing "agent core" that lives inside the laptop screen.
 * Green + energetic while running; dims to amber while waiting
 * for human approval (beat 2).
 */
export function AgentCore({ position = [0, 0, 0], reducedMotion = false }: AgentCoreProps) {
  const core = useRef<Mesh>(null)
  const shell = useRef<Mesh>(null)
  const light = useRef<PointLight>(null)
  const energy = useRef(1)

  useFrame(({ clock }, delta) => {
    if (!core.current || !light.current || !shell.current) return

    energy.current = damp(energy.current, scrollState.coreEnergy, 4, delta)
    const e = energy.current
    const t = clock.elapsedTime

    // Pulse rate + amplitude scale with energy.
    const pulse = reducedMotion ? 1 : 1 + Math.sin(t * (1.5 + e * 4.5)) * 0.06 * (0.3 + e)
    const s = 0.16 * pulse * (0.75 + e * 0.35)
    core.current.scale.setScalar(s)
    shell.current.scale.setScalar(s * 1.7)

    if (!reducedMotion) {
      core.current.rotation.y = t * 0.6
      core.current.rotation.x = t * 0.35
      shell.current.rotation.y = -t * 0.25
      shell.current.rotation.z = t * 0.18
    }

    tmpColor.copy(STARVED).lerp(HOT, e)
    const coreMat = core.current.material as MeshStandardMaterial
    coreMat.emissive.copy(tmpColor)
    coreMat.emissiveIntensity = 1.2 + e * 2.6
    const shellMat = shell.current.material as MeshStandardMaterial
    shellMat.emissive.copy(tmpColor)
    shellMat.opacity = 0.18 + e * 0.14

    light.current.color.copy(tmpColor)
    light.current.intensity = 1.2 + e * 3.2 * pulse
  })

  return (
    <group position={position}>
      <mesh ref={core}>
        <icosahedronGeometry args={[1, 1]} />
        <meshStandardMaterial
          color="#0a0a0c"
          emissive="#62e88b"
          emissiveIntensity={3}
          roughness={0.2}
          metalness={0.1}
        />
      </mesh>
      {/* Wireframe halo shell */}
      <mesh ref={shell}>
        <icosahedronGeometry args={[1, 1]} />
        <meshStandardMaterial
          color="#070709"
          emissive="#62e88b"
          emissiveIntensity={0.9}
          wireframe
          transparent
          opacity={0.3}
        />
      </mesh>
      <pointLight ref={light} distance={4.5} decay={2} intensity={3} color="#62e88b" />
    </group>
  )
}
