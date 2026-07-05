import { useMemo, useRef } from 'react'
import { useFrame, useThree } from '@react-three/fiber'
import {
  AdditiveBlending,
  Color,
  InstancedMesh,
  Mesh,
  MeshBasicMaterial,
  Object3D,
  QuadraticBezierCurve3,
  Vector3,
} from 'three'
import { Line2 } from 'three/examples/jsm/lines/Line2.js'
import { LineGeometry } from 'three/examples/jsm/lines/LineGeometry.js'
import { LineMaterial } from 'three/examples/jsm/lines/LineMaterial.js'
import { scrollState, damp } from '../lib/state'
import { THREAD_START, PHONE_POS, evalKeyframes, phoneThreadAnchor } from './layout'

const SEGMENTS = 96
const STRANDS = 3
const PACKETS = 26

const start = new Vector3(...THREAD_START)
const phonePos = new Vector3()
const end = new Vector3()
const mid = new Vector3()
const curve = new QuadraticBezierCurve3(new Vector3(), new Vector3(), new Vector3())
const pt = new Vector3()
const tangent = new Vector3()
const normal = new Vector3()
const binormal = new Vector3()
const UP = new Vector3(0, 1, 0)
const dummy = new Object3D()
const packetColor = new Color('#baffd1')

interface ThreadProps {
  reducedMotion?: boolean
}

/**
 * The signature tether: a glowing green thread from laptop to phone.
 *
 * - 3 strands overlap into one line normally; scrollState.braid twists
 *   them apart into a braid when the story reaches encryption (beat 4).
 * - Packet particles stream along the curve, intensity = packetFlow.
 * - A lock ring fades in around the midpoint while braided.
 */
export function Thread({ reducedMotion = false }: ThreadProps) {
  const { size } = useThree()
  const packets = useRef<InstancedMesh>(null)
  const lockRing = useRef<Mesh>(null)
  const smoothBraid = useRef(0)
  const smoothFlow = useRef(0.3)

  const packetSeeds = useMemo(
    () =>
      Array.from({ length: PACKETS }, (_, i) => ({
        phase: (i / PACKETS + Math.random() * 0.03) % 1,
        speed: 0.22 + Math.random() * 0.3,
        dir: i % 4 === 3 ? -1 : 1, // mostly laptop→phone, some replies
        size: 0.7 + Math.random() * 0.6,
      })),
    [],
  )

  const strands = useMemo(() => {
    return Array.from({ length: STRANDS }, () => {
      const geometry = new LineGeometry()
      geometry.setPositions(new Array(SEGMENTS * 3).fill(0))
      const material = new LineMaterial({
        color: 0x62e88b,
        linewidth: 2.2,
        transparent: true,
        opacity: 0.9,
        blending: AdditiveBlending,
        depthWrite: false,
      })
      return { line: new Line2(geometry, material), geometry, material }
    })
  }, [])

  useFrame(({ clock }, delta) => {
    const t = clock.elapsedTime
    const beat = reducedMotion ? 3 : scrollState.beat

    smoothBraid.current = damp(smoothBraid.current, reducedMotion ? 0 : scrollState.braid, 4, delta)
    smoothFlow.current = damp(
      smoothFlow.current,
      reducedMotion ? 0.5 : scrollState.packetFlow,
      4,
      delta,
    )
    const braid = smoothBraid.current
    const flow = smoothFlow.current

    // --- Rebuild the base curve toward the phone's current keyframe pos ---
    evalKeyframes(PHONE_POS, beat, phonePos)
    end.copy(phoneThreadAnchor(phonePos))
    mid.copy(start).add(end).multiplyScalar(0.5)
    mid.y += 0.55 // sag upward: an energized arc, not a drooping cable
    mid.z += 0.35
    curve.v0.copy(start)
    curve.v1.copy(mid)
    curve.v2.copy(end)

    // --- Strand geometry ---
    const sep = 0.014 + braid * 0.085
    const twist = 2.5 + braid * 9
    for (let s = 0; s < STRANDS; s++) {
      const positions: number[] = []
      const phaseOffset = (s / STRANDS) * Math.PI * 2
      for (let i = 0; i < SEGMENTS; i++) {
        const u = i / (SEGMENTS - 1)
        curve.getPoint(u, pt)
        curve.getTangent(u, tangent)
        normal.crossVectors(tangent, UP).normalize()
        if (normal.lengthSq() < 0.001) normal.set(1, 0, 0)
        binormal.crossVectors(tangent, normal).normalize()

        const envelope = Math.sin(u * Math.PI) // strands converge at endpoints
        const theta = phaseOffset + u * twist + (reducedMotion ? 0 : t * 0.6)
        const r = sep * envelope
        pt.addScaledVector(normal, Math.cos(theta) * r)
        pt.addScaledVector(binormal, Math.sin(theta) * r)

        // Nervous energy: a subtle traveling ripple when packets are flowing
        if (!reducedMotion) {
          pt.y += Math.sin(u * 22 - t * 6) * 0.006 * flow * envelope
        }
        positions.push(pt.x, pt.y, pt.z)
      }
      strands[s].geometry.setPositions(positions)
      strands[s].material.resolution.set(size.width, size.height)
      strands[s].material.opacity = 0.35 + flow * 0.55
      strands[s].material.linewidth = 1.6 + flow * 1.2 + braid * 0.6
    }

    // --- Packets ---
    if (packets.current) {
      for (let i = 0; i < PACKETS; i++) {
        const seed = packetSeeds[i]
        const active = i / PACKETS < flow
        if (!active) {
          dummy.scale.setScalar(0)
        } else {
          const u =
            seed.dir === 1
              ? (seed.phase + t * seed.speed * (reducedMotion ? 0 : 1)) % 1
              : 1 - ((seed.phase + t * seed.speed * (reducedMotion ? 0 : 1)) % 1)
          curve.getPoint(u, pt)
          dummy.position.copy(pt)
          dummy.scale.setScalar(0.016 * seed.size * (0.6 + flow * 0.7))
        }
        dummy.updateMatrix()
        packets.current.setMatrixAt(i, dummy.matrix)
      }
      packets.current.instanceMatrix.needsUpdate = true
    }

    // --- Lock ring (encryption emblem, beat 4) ---
    if (lockRing.current) {
      curve.getPoint(0.5, pt)
      lockRing.current.position.copy(pt)
      lockRing.current.rotation.y = t * 0.5
      lockRing.current.rotation.x = Math.PI / 2 + Math.sin(t * 0.4) * 0.2
      const mat = lockRing.current.material as MeshBasicMaterial
      mat.opacity = braid * 0.75
      lockRing.current.scale.setScalar(0.5 + braid * 0.5)
    }
  })

  return (
    <group>
      {strands.map(({ line }, i) => (
        <primitive key={i} object={line} />
      ))}

      <instancedMesh ref={packets} args={[undefined, undefined, PACKETS]} frustumCulled={false}>
        <sphereGeometry args={[1, 8, 8]} />
        <meshBasicMaterial color={packetColor} toneMapped={false} />
      </instancedMesh>

      {/* Encryption lock ring */}
      <mesh ref={lockRing}>
        <torusGeometry args={[0.22, 0.006, 8, 48]} />
        <meshBasicMaterial
          color="#62e88b"
          transparent
          opacity={0}
          blending={AdditiveBlending}
          depthWrite={false}
          toneMapped={false}
        />
      </mesh>

      {/* Blind signaling server: present, distant, out of the data path */}
      <mesh position={[0.4, 2.3, -2.2]}>
        <octahedronGeometry args={[0.09, 0]} />
        <meshStandardMaterial color="#3a3a42" roughness={0.8} transparent opacity={0.5} />
      </mesh>
    </group>
  )
}
