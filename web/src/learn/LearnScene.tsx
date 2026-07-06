import { useMemo, useRef, useState, useEffect } from 'react'
import { Canvas, useFrame, useThree } from '@react-three/fiber'
import { RoundedBox, OrbitControls, Line } from '@react-three/drei'
import { EffectComposer, Bloom, Vignette } from '@react-three/postprocessing'
import { Group, Mesh, MeshStandardMaterial, Vector3, CatmullRomCurve3, AdditiveBlending } from 'three'
import { learnState, damp, chWindow, chProgress, clamp01 } from './state'

const SIGNAL = '#62e88b'
const AMBER = '#e8c162'
const DANGER = '#e86262'
const INKDIM = '#8a8a90'

const PHONE_POS = new Vector3(-1.7, -0.1, 0)
const LAPTOP_POS = new Vector3(1.7, -0.1, 0)
const SERVER_POS = new Vector3(0, 1.35, -0.4)

/* ---------- actors ---------- */

function PhoneActor({ onPick }: { onPick: (a: 'phone') => void }) {
  const g = useRef<Group>(null)
  useFrame(({ clock }, dt) => {
    if (!g.current) return
    const c = learnState.chapter
    const appear = clamp01(c * 2) // pops in immediately in ch 0
    g.current.position.x = damp(g.current.position.x, PHONE_POS.x, 3, dt)
    g.current.position.y = PHONE_POS.y + Math.sin(clock.elapsedTime * 0.8) * 0.05
    g.current.scale.setScalar(damp(g.current.scale.x, appear, 4, dt))
    g.current.rotation.y = damp(g.current.rotation.y, 0.35, 3, dt)
  })
  return (
    <group ref={g} position={[-4, PHONE_POS.y, 0]} scale={0}
      onClick={(e) => { e.stopPropagation(); onPick('phone') }}>
      <RoundedBox args={[0.55, 1.1, 0.06]} radius={0.05}>
        <meshStandardMaterial color="#101014" roughness={0.4} metalness={0.6} />
      </RoundedBox>
      <mesh position={[0, 0, 0.033]}>
        <planeGeometry args={[0.48, 1.0]} />
        <meshStandardMaterial color="#0a0f0b" emissive={SIGNAL} emissiveIntensity={0.25} />
      </mesh>
    </group>
  )
}

function LaptopActor({ onPick }: { onPick: (a: 'laptop') => void }) {
  const g = useRef<Group>(null)
  useFrame(({ clock }, dt) => {
    if (!g.current) return
    const appear = clamp01(learnState.chapter * 2)
    g.current.position.x = damp(g.current.position.x, LAPTOP_POS.x, 3, dt)
    g.current.position.y = LAPTOP_POS.y + Math.sin(clock.elapsedTime * 0.7 + 2) * 0.05
    g.current.scale.setScalar(damp(g.current.scale.x, appear, 4, dt))
    g.current.rotation.y = damp(g.current.rotation.y, -0.4, 3, dt)
  })
  return (
    <group ref={g} position={[4, LAPTOP_POS.y, 0]} scale={0}
      onClick={(e) => { e.stopPropagation(); onPick('laptop') }}>
      {/* base */}
      <RoundedBox args={[1.3, 0.06, 0.85]} radius={0.02} position={[0, -0.45, 0.2]}>
        <meshStandardMaterial color="#15151a" roughness={0.35} metalness={0.7} />
      </RoundedBox>
      {/* lid + screen */}
      <group position={[0, -0.44, -0.2]} rotation={[-0.28, 0, 0]}>
        <RoundedBox args={[1.3, 0.85, 0.05]} radius={0.02} position={[0, 0.42, 0]}>
          <meshStandardMaterial color="#15151a" roughness={0.35} metalness={0.7} />
        </RoundedBox>
        <mesh position={[0, 0.42, 0.028]}>
          <planeGeometry args={[1.2, 0.75]} />
          <meshStandardMaterial color="#0a0f0b" emissive={SIGNAL} emissiveIntensity={0.3} />
        </mesh>
      </group>
    </group>
  )
}

function ServerActor({ onPick }: { onPick: (a: 'server') => void }) {
  const g = useRef<Group>(null)
  const led = useRef<Mesh>(null)
  useFrame(({ clock }, dt) => {
    if (!g.current) return
    const c = learnState.chapter
    // Appears in ch 2 (matchmaker), fades once tunnel is direct (ch 4.4+)
    const vis = chWindow(c, 1.6, 4.4, 0.6)
    g.current.scale.setScalar(damp(g.current.scale.x, vis, 4, dt))
    g.current.position.y = SERVER_POS.y + Math.sin(clock.elapsedTime) * 0.04
    if (led.current) {
      const m = led.current.material as MeshStandardMaterial
      m.emissiveIntensity = 1.5 + Math.sin(clock.elapsedTime * 6) * 0.8
    }
  })
  return (
    <group ref={g} position={SERVER_POS} scale={0}
      onClick={(e) => { e.stopPropagation(); onPick('server') }}>
      <RoundedBox args={[0.7, 0.42, 0.5]} radius={0.04}>
        <meshStandardMaterial color="#101014" roughness={0.5} metalness={0.5} />
      </RoundedBox>
      {[0, 1].map((i) => (
        <mesh key={i} position={[-0.18 + i * 0.14, 0.08, 0.26]}>
          <boxGeometry args={[0.06, 0.02, 0.01]} />
          <meshStandardMaterial color={INKDIM} emissive={INKDIM} emissiveIntensity={0.6} />
        </mesh>
      ))}
      <mesh ref={led} position={[0.22, 0.08, 0.26]}>
        <boxGeometry args={[0.05, 0.02, 0.01]} />
        <meshStandardMaterial color={AMBER} emissive={AMBER} emissiveIntensity={1.5} />
      </mesh>
    </group>
  )
}

/* NAT maze wall between the two devices (chapter 1). */
function NatWall() {
  const g = useRef<Group>(null)
  useFrame((_, dt) => {
    if (!g.current) return
    const vis = chWindow(learnState.chapter, 0.7, 2.1, 0.45)
    g.current.scale.setScalar(damp(g.current.scale.x, vis, 5, dt))
    g.current.visible = g.current.scale.x > 0.01
  })
  const bricks = useMemo(() => {
    const out: [number, number][] = []
    for (let r = 0; r < 6; r++)
      for (let col = 0; col < 3; col++) out.push([(col - 1) * 0.34 + (r % 2) * 0.17, -0.85 + r * 0.34])
    return out
  }, [])
  return (
    <group ref={g} scale={0}>
      {bricks.map(([x, y], i) => (
        <mesh key={i} position={[x * 0.5, y, 0]}>
          <boxGeometry args={[0.15, 0.3, 0.06]} />
          <meshStandardMaterial color="#1a1013" emissive={DANGER} emissiveIntensity={0.22}
            transparent opacity={0.9} />
        </mesh>
      ))}
    </group>
  )
}

/* Notes travelling phone → server → laptop (chapter 2: the matchmaker). */
function SignalNotes() {
  const notes = useRef<Group>(null)
  const up = useMemo(() => new CatmullRomCurve3([
    PHONE_POS.clone().add(new Vector3(0.1, 0.2, 0)),
    new Vector3(-0.8, 1.0, -0.2),
    SERVER_POS.clone().add(new Vector3(-0.2, -0.1, 0)),
  ]), [])
  const down = useMemo(() => new CatmullRomCurve3([
    SERVER_POS.clone().add(new Vector3(0.2, -0.1, 0)),
    new Vector3(0.8, 1.0, -0.2),
    LAPTOP_POS.clone().add(new Vector3(-0.1, 0.3, 0)),
  ]), [])
  useFrame(({ clock }) => {
    if (!notes.current) return
    const vis = chWindow(learnState.chapter, 1.9, 3.4, 0.4)
    notes.current.visible = vis > 0.02
    const t = (clock.elapsedTime * 0.35) % 1
    const kids = notes.current.children
    kids[0]?.position.copy(up.getPoint(t))
    kids[1]?.position.copy(down.getPoint((t + 0.5) % 1))
    kids.forEach((k) => k.scale.setScalar(vis))
  })
  return (
    <group ref={notes}>
      {[0, 1].map((i) => (
        <mesh key={i}>
          <planeGeometry args={[0.12, 0.09]} />
          <meshStandardMaterial color="#fff" emissive={AMBER} emissiveIntensity={1.6}
            transparent opacity={0.95} blending={AdditiveBlending} depthWrite={false} />
        </mesh>
      ))}
    </group>
  )
}

/* Handshake rings meeting in the middle (chapter 3). */
function Handshake() {
  const l = useRef<Mesh>(null)
  const r = useRef<Mesh>(null)
  const flash = useRef<Mesh>(null)
  useFrame(({ clock }, dt) => {
    const vis = chWindow(learnState.chapter, 2.9, 4.15, 0.4)
    const t = (clock.elapsedTime * 0.5) % 1
    for (const [m, from] of [[l, PHONE_POS], [r, LAPTOP_POS]] as const) {
      if (!m.current) return
      m.current.visible = vis > 0.02
      const p = from.clone().lerp(new Vector3(0, 0.15, 0), t)
      m.current.position.copy(p)
      m.current.scale.setScalar(vis * (0.4 + t * 0.6))
      ;(m.current.material as MeshStandardMaterial).opacity = vis * (1 - t * 0.4)
    }
    if (flash.current) {
      const hit = t > 0.92 ? 1 : 0
      flash.current.visible = vis > 0.02
      const cur = flash.current.scale.x
      flash.current.scale.setScalar(damp(cur, hit * vis, hit ? 20 : 6, dt))
    }
  })
  return (
    <>
      {[l, r].map((ref, i) => (
        <mesh key={i} ref={ref} rotation={[0, 0, 0]}>
          <ringGeometry args={[0.16, 0.19, 40]} />
          <meshStandardMaterial color={SIGNAL} emissive={SIGNAL} emissiveIntensity={1.4}
            transparent opacity={0.9} depthWrite={false} />
        </mesh>
      ))}
      <mesh ref={flash} position={[0, 0.15, 0]} scale={0}>
        <sphereGeometry args={[0.14, 24, 24]} />
        <meshStandardMaterial color={SIGNAL} emissive={SIGNAL} emissiveIntensity={2.4}
          transparent opacity={0.85} depthWrite={false} blending={AdditiveBlending} />
      </mesh>
    </>
  )
}

/* Direct tunnel + packets (chapters 4-6, stays for playground). */
function Tunnel({ onPick }: { onPick: (a: 'tunnel') => void }) {
  const tube = useRef<Mesh>(null)
  const packets = useRef<Group>(null)
  const curve = useMemo(() => new CatmullRomCurve3([
    PHONE_POS.clone().add(new Vector3(0.25, 0.05, 0)),
    new Vector3(0, -0.05, 0.35),
    LAPTOP_POS.clone().add(new Vector3(-0.45, 0.05, 0)),
  ]), [])
  const COUNT = 14
  useFrame(({ clock }, dt) => {
    const c = learnState.chapter
    const vis = clamp01(chProgress(c, 3.6) * 2.2)
    if (tube.current) {
      tube.current.visible = vis > 0.02
      const m = tube.current.material as MeshStandardMaterial
      m.opacity = 0.32 * vis
      m.emissiveIntensity = 0.7 + Math.sin(clock.elapsedTime * 2) * 0.25
      tube.current.scale.setScalar(damp(tube.current.scale.x, vis, 5, dt))
    }
    if (packets.current) {
      packets.current.visible = vis > 0.05
      const stream = clamp01(chProgress(c, 4.2) * 2 + 0.25) // denser in "stream" chapter
      packets.current.children.forEach((p, i) => {
        const back = i % 4 === 3 // every 4th packet = input going back
        let t = ((clock.elapsedTime * (back ? 0.5 : 0.3)) + i / COUNT) % 1
        if (back) t = 1 - t
        p.position.copy(curve.getPoint(t))
        p.position.y += Math.sin(i * 9.1) * 0.045
        p.scale.setScalar(vis * stream * (back ? 0.5 : 0.8 + Math.sin(i * 3.7) * 0.25))
      })
    }
  })
  return (
    <>
      <mesh ref={tube} onClick={(e) => { e.stopPropagation(); onPick('tunnel') }}>
        <tubeGeometry args={[curve, 40, 0.09, 12, false]} />
        <meshStandardMaterial color={SIGNAL} emissive={SIGNAL} emissiveIntensity={0.7}
          transparent opacity={0.3} depthWrite={false} />
      </mesh>
      <group ref={packets}>
        {Array.from({ length: COUNT }, (_, i) => (
          <mesh key={i}>
            <sphereGeometry args={[0.028, 10, 10]} />
            <meshStandardMaterial
              color={i % 4 === 3 ? AMBER : SIGNAL}
              emissive={i % 4 === 3 ? AMBER : SIGNAL}
              emissiveIntensity={2}
              transparent opacity={0.95} depthWrite={false} blending={AdditiveBlending} />
          </mesh>
        ))}
      </group>
      {/* faded relay path phone→server→laptop, crossed out once direct */}
      <FadedRelayPath />
    </>
  )
}

function FadedRelayPath() {
  const g = useRef<Group>(null)
  useFrame((_, dt) => {
    if (!g.current) return
    const vis = chWindow(learnState.chapter, 3.9, 4.9, 0.4) * 0.5
    g.current.visible = vis > 0.02
    g.current.children.forEach((k) => {
      const mat = (k as Mesh).material as MeshStandardMaterial | undefined
      if (mat) mat.opacity = damp(mat.opacity, vis * 0.5, 5, dt)
    })
  })
  return (
    <group ref={g} visible={false}>
      <Line points={[PHONE_POS.toArray(), SERVER_POS.toArray(), LAPTOP_POS.toArray()]}
        color={INKDIM} lineWidth={1} dashed dashSize={0.08} gapSize={0.06} transparent opacity={0.3} />
    </group>
  )
}

/* ---------- camera ---------- */

function CameraDirector({ playground }: { playground: boolean }) {
  const { camera } = useThree()
  useFrame((_, dt) => {
    if (playground) return // OrbitControls owns the camera
    const c = learnState.chapter
    const target = new Vector3(0, 0.15, 0)
    let pos: Vector3
    if (c < 1) pos = new Vector3(0, 0.3, 5.2)
    else if (c < 2) pos = new Vector3(0, 0.2, 4.4)
    else if (c < 3) pos = new Vector3(-0.4, 0.9, 4.6) // look up toward server
    else if (c < 4) pos = new Vector3(0, 0.1, 3.6) // close on handshake
    else if (c < 5) pos = new Vector3(0.3, 0.3, 4.2)
    else if (c < 6) pos = new Vector3(0.8, 0.15, 3.4) // near laptop, stream
    else pos = new Vector3(0, 0.6, 5.6) // pull back
    camera.position.x = damp(camera.position.x, pos.x, 2.2, dt)
    camera.position.y = damp(camera.position.y, pos.y, 2.2, dt)
    camera.position.z = damp(camera.position.z, pos.z, 2.2, dt)
    camera.lookAt(target)
  })
  return null
}

/* ---------- scene root ---------- */

export function LearnScene({ playground, onSelect }: {
  playground: boolean
  onSelect: (a: 'phone' | 'laptop' | 'server' | 'tunnel' | null) => void
}) {
  const [dpr, setDpr] = useState<[number, number]>([1, 1.75])
  useEffect(() => {
    if (window.innerWidth < 600) setDpr([1, 1.4])
  }, [])
  return (
    <div className={`learn-scene ${playground ? 'learn-scene--live' : ''}`} aria-hidden={!playground}>
      <Canvas dpr={dpr} gl={{ antialias: true, powerPreference: 'high-performance' }}
        camera={{ position: [0, 0.3, 5.2], fov: 42, near: 0.1, far: 40 }}
        onPointerMissed={() => onSelect(null)}>
        <color attach="background" args={['#070709']} />
        <fog attach="fog" args={['#070709', 8, 18]} />
        <ambientLight intensity={0.14} />
        <directionalLight position={[3, 5, 2]} intensity={0.4} color="#cfd4ff" />
        <directionalLight position={[-4, 2, -3]} intensity={0.5} color={SIGNAL} />

        <PhoneActor onPick={onSelect} />
        <LaptopActor onPick={onSelect} />
        <ServerActor onPick={onSelect} />
        <NatWall />
        <SignalNotes />
        <Handshake />
        <Tunnel onPick={onSelect} />

        <CameraDirector playground={playground} />
        {playground && <OrbitControls enablePan={false} minDistance={2.5} maxDistance={9} />}

        <EffectComposer>
          <Bloom intensity={0.9} luminanceThreshold={0.25} luminanceSmoothing={0.65} mipmapBlur />
          <Vignette eskil={false} offset={0.18} darkness={0.85} />
        </EffectComposer>
      </Canvas>
    </div>
  )
}
