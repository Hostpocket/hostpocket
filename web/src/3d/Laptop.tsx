import { useMemo } from 'react'
import { CanvasTexture, SRGBColorSpace } from 'three'
import { RoundedBox } from '@react-three/drei'
import { AgentCore } from './AgentCore'

/** Draws a fake terminal / build log onto a canvas → screen texture. */
function makeTerminalTexture(): CanvasTexture {
  const c = document.createElement('canvas')
  c.width = 512
  c.height = 320
  const ctx = c.getContext('2d')!

  ctx.fillStyle = '#050507'
  ctx.fillRect(0, 0, c.width, c.height)

  // Window chrome
  ctx.fillStyle = 'rgba(244,242,238,0.06)'
  ctx.fillRect(0, 0, c.width, 26)
  ctx.fillStyle = '#62e88b'
  ctx.font = '600 11px monospace'
  ctx.fillText('● agent — claude code', 12, 17)

  const lines = [
    ['$ agent run refactor --scope api/', '#8a8a90'],
    ['✓ analyzed 214 files', '#62e88b'],
    ['✓ tests 412/412 passing', '#62e88b'],
    ['→ rewriting auth middleware…', '#f4f2ee'],
    ['→ optimizing query layer…', '#f4f2ee'],
    ['✓ build succeeded (34.2s)', '#62e88b'],
    ['→ running integration suite…', '#f4f2ee'],
    ['⣾ working — 2h 14m elapsed', '#62e88b'],
  ] as const

  ctx.font = '12px monospace'
  lines.forEach(([text, color], i) => {
    ctx.fillStyle = color
    ctx.globalAlpha = 0.45 + (i / lines.length) * 0.55
    ctx.fillText(text, 14, 52 + i * 22)
  })
  ctx.globalAlpha = 1

  // Blinking-cursor block (static on texture; core supplies the life)
  ctx.fillStyle = '#62e88b'
  ctx.fillRect(14, 236, 8, 14)

  const tex = new CanvasTexture(c)
  tex.colorSpace = SRGBColorSpace
  return tex
}

interface LaptopProps {
  position?: [number, number, number]
  reducedMotion?: boolean
}

/**
 * Laptop node: aluminum-dark base + tilted screen, terminal texture,
 * and the glowing AgentCore floating just in front of the display.
 */
export function Laptop({ position = [0, 0, 0], reducedMotion = false }: LaptopProps) {
  const screenTex = useMemo(makeTerminalTexture, [])

  return (
    <group position={position} rotation={[0, 0.35, 0]}>
      {/* Base */}
      <RoundedBox args={[1.7, 0.07, 1.15]} radius={0.025} smoothness={4} castShadow>
        <meshStandardMaterial color="#131318" roughness={0.45} metalness={0.85} />
      </RoundedBox>
      {/* Keyboard well */}
      <mesh position={[0, 0.037, 0.08]} rotation={[-Math.PI / 2, 0, 0]}>
        <planeGeometry args={[1.5, 0.85]} />
        <meshStandardMaterial color="#0b0b0f" roughness={0.7} metalness={0.4} />
      </mesh>

      {/* Screen assembly, hinged at back edge */}
      <group position={[0, 0.035, -0.56]} rotation={[-1.75, 0, 0]}>
        <RoundedBox args={[1.7, 0.05, 1.05]} radius={0.02} smoothness={4} position={[0, 0, -0.52]}>
          <meshStandardMaterial color="#131318" roughness={0.45} metalness={0.85} />
        </RoundedBox>
        {/* Display panel */}
        <mesh position={[0, 0.028, -0.52]} rotation={[-Math.PI / 2, 0, 0]}>
          <planeGeometry args={[1.56, 0.92]} />
          <meshStandardMaterial
            map={screenTex}
            emissiveMap={screenTex}
            emissive="#ffffff"
            emissiveIntensity={0.55}
            roughness={0.9}
            toneMapped={false}
          />
        </mesh>
      </group>

      {/* The agent core hovers in front of the display */}
      <AgentCore position={[0.15, 0.72, 0.05]} reducedMotion={reducedMotion} />
    </group>
  )
}
