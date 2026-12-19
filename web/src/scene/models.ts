/* The phone, the laptop and the small server: plain geometry, no model files. */
import {
  BoxGeometry, CanvasTexture, ExtrudeGeometry, Group, InstancedMesh, LinearFilter, Matrix4, Mesh, MeshBasicMaterial,
  MeshPhysicalMaterial, MeshStandardMaterial, Shape, ShapeGeometry, SRGBColorSpace, type Texture,
} from 'three'

const slabShape = (w: number, h: number, r: number) => {
  const s = new Shape(), x = -w / 2, y = -h / 2
  s.moveTo(x + r, y)
  s.lineTo(x + w - r, y).absarc(x + w - r, y + r, r, -Math.PI / 2, 0, false)
  s.lineTo(x + w, y + h - r).absarc(x + w - r, y + h - r, r, 0, Math.PI / 2, false)
  s.lineTo(x + r, y + h).absarc(x + r, y + h - r, r, Math.PI / 2, Math.PI, false)
  s.lineTo(x, y + r).absarc(x + r, y + r, r, Math.PI, Math.PI * 1.5, false)
  return s
}

/** A rounded plate, centred, its faces looking along z. */
export const slab = (w: number, h: number, r: number, depth: number, bevel = 0.012) => {
  const g = new ExtrudeGeometry(slabShape(w - bevel * 2, h - bevel * 2, r - bevel), {
    depth: depth - bevel * 2, bevelEnabled: true, bevelSize: bevel, bevelThickness: bevel, bevelSegments: 4, curveSegments: 18,
  })
  g.translate(0, 0, -(depth - bevel * 2) / 2)
  return g
}

/** A flat rounded face whose texture covers it exactly. */
export const face = (w: number, h: number, r: number) => {
  const g = new ShapeGeometry(slabShape(w, h, r), 18), p = g.attributes.position, uv = g.attributes.uv
  for (let i = 0; i < p.count; i++) uv.setXY(i, p.getX(i) / w + 0.5, p.getY(i) / h + 0.5)
  return g
}

const metal = (color: number, rough = 0.38) => new MeshPhysicalMaterial({ color, metalness: 0.85, roughness: rough, clearcoat: 0.3 })
export const picture = (map: Texture | null) => new MeshBasicMaterial({ map, toneMapped: false, transparent: true })

export const texture = (c: HTMLCanvasElement) => {
  const t = new CanvasTexture(c)
  t.colorSpace = SRGBColorSpace
  t.minFilter = LinearFilter
  t.generateMipmaps = false
  return t
}

export const PHONE = { w: 0.8, h: 1.64, d: 0.085 }

export function makePhone(app: Texture, mirror: Texture) {
  const g = new Group()
  const body = new Mesh(slab(PHONE.w, PHONE.h, 0.13, PHONE.d, 0.02), metal(0x1b1c20))
  const glass = new Mesh(face(PHONE.w - 0.035, PHONE.h - 0.035, 0.115), new MeshStandardMaterial({ color: 0x060607, roughness: 0.55, metalness: 0, envMapIntensity: 0.35 }))
  glass.position.z = PHONE.d / 2 + 0.001
  const portrait = new Mesh(face(PHONE.w - 0.07, PHONE.h - 0.07, 0.1), picture(app))
  portrait.position.z = PHONE.d / 2 + 0.003
  // Sideways the phone shows the computer's screen, like the real app.
  const mw = PHONE.h - 0.2, mh = mw / 1.6 > PHONE.w - 0.08 ? PHONE.w - 0.08 : mw / 1.6
  const landscape = new Mesh(face(mh * 1.6, mh, 0.02), picture(mirror))
  landscape.rotation.z = Math.PI / 2
  landscape.position.z = PHONE.d / 2 + 0.004
  for (const [y, h] of [[0.36, 0.2], [0.1, 0.12]] as const) {
    const b = new Mesh(new BoxGeometry(0.012, h, 0.03), metal(0x2a2b30))
    b.position.set(PHONE.w / 2 + 0.004, y, 0)
    g.add(b)
  }
  g.add(body, glass, portrait, landscape)
  body.castShadow = true
  return { group: g, portrait, landscape }
}

export const LAPTOP = { w: 2.7, d: 1.82, h: 0.075 }

export function makeLaptop(screen: Texture) {
  const g = new Group(), shell = metal(0xb9bcc2, 0.42), dark = new MeshStandardMaterial({ color: 0x17181b, roughness: 0.7 })
  const base = new Mesh(slab(LAPTOP.w, LAPTOP.d, 0.12, LAPTOP.h, 0.016), shell)
  base.rotation.x = -Math.PI / 2
  base.castShadow = base.receiveShadow = true
  g.add(base)
  const top = LAPTOP.h / 2
  const well = new Mesh(face(2.34, 0.92, 0.03), new MeshStandardMaterial({ color: 0x85888e, roughness: 0.8, metalness: 0.4 }))
  well.rotation.x = -Math.PI / 2
  well.position.set(0, top + 0.001, -0.3)
  const pad = new Mesh(face(0.98, 0.56, 0.04), metal(0xa9acb2, 0.3))
  pad.rotation.x = -Math.PI / 2
  pad.position.set(0, top + 0.001, 0.5)
  g.add(well, pad)

  const rows = [14, 14, 13, 12], keys: [number, number, number][] = []
  rows.forEach((n, r) => { for (let i = 0; i < n; i++) keys.push([(i - (n - 1) / 2) * (2.26 / n), -0.67 + r * 0.175, 2.26 / n - 0.03]) })
  const space: [number, number, number][] = [[-0.88, 0.03, 0.4], [-0.5, 0.03, 0.24], [0, 0.03, 0.68], [0.5, 0.03, 0.24], [0.88, 0.03, 0.4]]
  const all = [...keys, ...space], km = new InstancedMesh(new BoxGeometry(1, 0.02, 0.145), dark, all.length), m = new Matrix4()
  all.forEach(([x, z, w], i) => km.setMatrixAt(i, m.makeScale(w, 1, 1).setPosition(x, top + 0.008, z)))
  g.add(km)

  const lid = new Group()
  lid.position.set(0, top, -LAPTOP.d / 2 + 0.02)
  const back = new Mesh(slab(LAPTOP.w, 1.74, 0.11, 0.045, 0.014), shell)
  back.position.y = 0.87
  back.castShadow = true
  const bezel = new Mesh(face(LAPTOP.w - 0.05, 1.69, 0.09), new MeshPhysicalMaterial({ color: 0x060607, roughness: 0.2, clearcoat: 1 }))
  bezel.position.set(0, 0.87, 0.0235)
  const display = new Mesh(face(2.52, 1.575, 0.035), picture(screen))
  display.position.set(0, 0.885, 0.0255)
  lid.add(back, bezel, display)
  g.add(lid)
  /** 0 = shut, 1 = open for work. */
  const open = (v: number) => { lid.rotation.x = Math.PI / 2 - v * (Math.PI / 2 + 0.3) }
  open(1)
  return { group: g, display, open }
}

export function makeServer() {
  const g = new Group()
  const box = new Mesh(slab(0.82, 0.5, 0.09, 0.5, 0.02), metal(0x2a2b30, 0.5))
  g.add(box)
  for (let i = 0; i < 5; i++) {
    const slot = new Mesh(new BoxGeometry(0.05, 0.22, 0.01), new MeshStandardMaterial({ color: 0x0b0b0d }))
    slot.position.set(-0.27 + i * 0.09, 0, 0.25)
    g.add(slot)
  }
  const lamp = new Mesh(face(0.06, 0.06, 0.03), new MeshBasicMaterial({ color: 0x62e88b }))
  lamp.position.set(0.28, 0, 0.253)
  g.add(lamp)
  return { group: g, lamp: lamp.material as MeshBasicMaterial }
}
