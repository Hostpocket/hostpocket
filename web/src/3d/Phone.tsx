import { useMemo, useRef } from 'react'
import { useFrame } from '@react-three/fiber'
import { CanvasTexture, Group, SRGBColorSpace } from 'three'
import { RoundedBox } from '@react-three/drei'
import { scrollState, damp } from '../lib/state'
import { PHONE_POS, PHONE_ROT_Y, evalKeyframes, evalScalarKeyframes } from './layout'

/** Simplified Hostpocket agent-dashboard UI, drawn once to a texture. */
function makeDashboardTexture(): CanvasTexture {
  const c = document.createElement('canvas')
  c.width = 256
  c.height = 512
  const ctx = c.getContext('2d')!

  ctx.fillStyle = '#08080b'
  ctx.fillRect(0, 0, c.width, c.height)

  // Status bar + wordmark
  ctx.fillStyle = '#62e88b'
  ctx.font = '700 15px monospace'
  ctx.fillText('BEAM', 18, 40)
  ctx.fillStyle = 'rgba(244,242,238,0.4)'
  ctx.font = '9px monospace'
  ctx.fillText('3 AGENTS · P2P · E2EE', 18, 58)

  const rows = [
    { name: 'api-refactor', state: 'RUNNING', color: '#62e88b', detail: 'tests 412/412 · 2h14m' },
    { name: 'deploy-agent', state: 'NEEDS YOUR CALL', color: '#e8c162', detail: 'run db migration?' },
    { name: 'docs-writer', state: 'IDLE', color: 'rgba(244,242,238,0.35)', detail: 'finished 11 files' },
  ]

  rows.forEach((row, i) => {
    const y = 84 + i * 108
    // Card
    ctx.fillStyle = 'rgba(244,242,238,0.045)'
    ctx.strokeStyle = i === 1 ? 'rgba(232,193,98,0.5)' : 'rgba(244,242,238,0.1)'
    ctx.lineWidth = 1
    ctx.beginPath()
    ctx.roundRect(14, y, 228, 92, 10)
    ctx.fill()
    ctx.stroke()

    // Status dot + name
    ctx.fillStyle = row.color
    ctx.beginPath()
    ctx.arc(30, y + 24, 4, 0, Math.PI * 2)
    ctx.fill()
    ctx.fillStyle = '#f4f2ee'
    ctx.font = '600 13px monospace'
    ctx.fillText(row.name, 42, y + 28)

    ctx.fillStyle = row.color
    ctx.font = '700 9px monospace'
    ctx.fillText(row.state, 30, y + 48)

    ctx.fillStyle = 'rgba(244,242,238,0.5)'
    ctx.font = '10px monospace'
    ctx.fillText(row.detail, 30, y + 64)

    // Action buttons on the card that needs a decision
    if (i === 1) {
      ctx.fillStyle = '#62e88b'
      ctx.beginPath()
      ctx.roundRect(30, y + 70, 62, 16, 4)
      ctx.fill()
      ctx.fillStyle = '#070709'
      ctx.font = '700 9px monospace'
      ctx.fillText('APPROVE', 39, y + 81)

      ctx.strokeStyle = 'rgba(244,242,238,0.35)'
      ctx.beginPath()
      ctx.roundRect(100, y + 70, 48, 16, 4)
      ctx.stroke()
      ctx.fillStyle = 'rgba(244,242,238,0.75)'
      ctx.fillText('DENY', 112, y + 81)
    }
  })

  // Bottom bar
  ctx.fillStyle = 'rgba(244,242,238,0.35)'
  ctx.font = '9px monospace'
  ctx.fillText('DASHBOARD · TERMINAL · DESKTOP', 30, 478)

  const tex = new CanvasTexture(c)
  tex.colorSpace = SRGBColorSpace
  return tex
}

interface PhoneProps {
  reducedMotion?: boolean
}

/**
 * Phone node. Rides the beat keyframes: distant during beats 1–2,
 * sweeps to the front of stage when the tether connects (beat 3).
 */
export function Phone({ reducedMotion = false }: PhoneProps) {
  const group = useRef<Group>(null)
  const screenTex = useMemo(makeDashboardTexture, [])

  useFrame(({ clock }, delta) => {
    if (!group.current) return
    const g = group.current
    const beat = reducedMotion ? 3 : scrollState.beat

    evalKeyframes(PHONE_POS, beat, g.position)
    const targetRot = evalScalarKeyframes(PHONE_ROT_Y, beat)
    g.rotation.y = damp(g.rotation.y, targetRot, 5, delta)

    if (!reducedMotion) {
      // Gentle float
      const t = clock.elapsedTime
      g.position.y += Math.sin(t * 1.1) * 0.03
      g.rotation.z = Math.sin(t * 0.7) * 0.02
    }
  })

  return (
    <group ref={group}>
      {/* Body */}
      <RoundedBox args={[0.42, 0.88, 0.045]} radius={0.045} smoothness={4}>
        <meshStandardMaterial color="#16161b" roughness={0.4} metalness={0.8} />
      </RoundedBox>
      {/* Screen */}
      <mesh position={[0, 0, 0.024]}>
        <planeGeometry args={[0.38, 0.82]} />
        <meshStandardMaterial
          map={screenTex}
          emissiveMap={screenTex}
          emissive="#ffffff"
          emissiveIntensity={0.6}
          roughness={0.9}
          toneMapped={false}
        />
      </mesh>
      {/* Edge glow strip facing the laptop */}
      <mesh position={[-0.215, 0, 0]} rotation={[0, -Math.PI / 2, 0]}>
        <planeGeometry args={[0.045, 0.88]} />
        <meshStandardMaterial
          color="#070709"
          emissive="#62e88b"
          emissiveIntensity={0.8}
          transparent
          opacity={0.6}
        />
      </mesh>
    </group>
  )
}
