/* How it works: the same phone and laptop, with the small server between them,
   following the chapter you are reading. */
import { BufferGeometry, CatmullRomCurve3, Float32BufferAttribute, Group, LineBasicMaterial, LineDashedMaterial, Line, Mesh, MeshBasicMaterial, MeshStandardMaterial, SphereGeometry, SRGBColorSpace, TextureLoader, TubeGeometry, Vector3 } from 'three'
import { drawDesk, H, W } from './desktop'
import { face, makeLaptop, makePhone, makeServer, slab, texture } from './models'
import { clamp, ease, makeStage, mix } from './stage'

const GREEN = 0x62e88b, INK = 0x0b0b0e, PAPER = 0xf4f2ee
/** 1 while chapter c is between [from] and [to], fading at both ends. */
const during = (c: number, from: number, to: number) => Math.min(ease((c - from) * 2.4 + 1), ease((to - c) * 2.4 + 1))

export async function startHow(host: HTMLElement, chapters: HTMLElement[]) {
  const stage = makeStage(host, { env: 0.55, shadow: 0.34 }), { scene, camera, size } = stage
  const app = await new TextureLoader().loadAsync('/media/app-terminal.webp')
  app.colorSpace = SRGBColorSpace
  const canvas = Object.assign(document.createElement('canvas'), { width: W, height: H })
  await document.fonts?.ready
  drawDesk(canvas.getContext('2d')!, { note: { x: 700, y: 220 }, finger: null, on: true })
  const desk = texture(canvas)

  const phone = makePhone(app, desk), laptop = makeLaptop(desk), server = makeServer()
  const A = new Vector3(-1.75, 0.86, 0.2), S = new Vector3(-0.2, 2.35, -0.6)
  phone.group.position.copy(A); phone.group.rotation.set(-0.04, 0.5, 0)
  laptop.group.position.set(1.5, 0, -0.2); laptop.group.rotation.y = -0.5; laptop.group.scale.setScalar(0.86)
  server.group.position.copy(S)
  scene.add(phone.group, laptop.group, server.group)
  const mirror = phone.landscape.material as MeshBasicMaterial, portrait = phone.portrait.material as MeshBasicMaterial

  // Each device's router, seen as a wall that only opens from inside.
  const wall = (x: number, turn: number) => {
    const g = new Group(), m = new MeshStandardMaterial({ color: 0x7a3b36, roughness: 0.9, transparent: true })
    for (let r = 0; r < 7; r++) for (let i = 0; i < 4; i++) {
      const b = new Mesh(slab(0.38, 0.19, 0.02, 0.1, 0.008), m)
      b.position.set((i - 1.5) * 0.4 + (r % 2) * 0.2 - 0.1, 0.06 + r * 0.205, 0)
      g.add(b)
    }
    g.position.set(x, 0, 0.35); g.rotation.y = turn
    scene.add(g)
    return { g, m }
  }
  const walls = [wall(-0.85, Math.PI / 2 - 0.15), wall(0.05, Math.PI / 2 + 0.15)]

  // The two calls to the server, with the notes it passes on.
  const up = new CatmullRomCurve3([A.clone().add(new Vector3(0.1, 0.85, 0)), new Vector3(-1.25, 2.25, -0.2), S.clone().add(new Vector3(-0.42, 0, 0.1))])
  const down = new CatmullRomCurve3([S.clone().add(new Vector3(0.42, 0, 0.1)), new Vector3(0.95, 2.35, -0.3), new Vector3(1.35, 1.72, -0.7)])
  const calls = [up, down].map((c) => {
    const l = new Line(new BufferGeometry().setFromPoints(c.getPoints(50)), new LineDashedMaterial({ color: INK, dashSize: 0.07, gapSize: 0.06, transparent: true }))
    l.computeLineDistances(); scene.add(l)
    return l
  })
  const note = () => { const m = new Mesh(face(0.2, 0.14, 0.015), new MeshBasicMaterial({ color: 0xfff6cf, transparent: true })); scene.add(m); return m }
  const notes = [note(), note(), note(), note()]

  // The check: each side works out an answer; the two meet and match.
  const direct = new CatmullRomCurve3([new Vector3(-1.4, 0.95, 0.45), new Vector3(-0.35, 1.02, 0.95), new Vector3(0.72, 0.95, 0.4)])
  const half = (left: boolean) => {
    const pts = Array.from({ length: 41 }, (_, i) => { const a = (left ? Math.PI / 2 : -Math.PI / 2) + (i / 40) * Math.PI; return [Math.cos(a) * 0.2, Math.sin(a) * 0.2, 0] })
    const g = new TubeGeometry(new CatmullRomCurve3(pts.map(([x, y, z]) => new Vector3(x, y, z))), 40, 0.028, 10)
    const m = new Mesh(g, new MeshBasicMaterial({ color: INK, transparent: true }))
    scene.add(m)
    return m
  }
  const halves = [half(true), half(false)]

  // The direct line, the picture one way and taps the other.
  const tube = new Mesh(new TubeGeometry(direct, 60, 0.055, 14), new MeshStandardMaterial({ color: INK, transparent: true, opacity: 0.9, roughness: 0.45 }))
  scene.add(tube)
  const core = new Line(new BufferGeometry().setAttribute('position', new Float32BufferAttribute(direct.getPoints(60).flatMap((v) => [v.x, v.y, v.z]), 3)), new LineBasicMaterial({ color: INK, transparent: true }))
  scene.add(core)
  const frames = Array.from({ length: 5 }, () => { const m = new Mesh(face(0.34, 0.2125, 0.02), new MeshBasicMaterial({ map: desk, transparent: true, toneMapped: false })); scene.add(m); return m })
  const taps = Array.from({ length: 4 }, () => { const m = new Mesh(new SphereGeometry(0.035, 14, 10), new MeshBasicMaterial({ color: PAPER, transparent: true })); scene.add(m); return m })

  const fade = (m: { visible: boolean; material: unknown }, v: number) => { m.visible = v > 0.01; (m.material as { opacity: number }).opacity = v }
  const chapter = () => {
    const mid = size.wide ? innerHeight * 0.5 : innerHeight * 0.95
    let best = 0
    chapters.forEach((c, i) => { const r = c.getBoundingClientRect(); if (r.top < mid) best = i + clamp((mid - r.top) / r.height) })
    return clamp(best - 0.5, 0, chapters.length - 1)
  }
  let c = chapter()
  stage.run((dt, now) => {
    c = mix(c, chapter(), 1 - Math.exp(-dt * 5))
    const apart = during(c, 0, 0.3), intro = during(c, 1, 1.35), check = during(c, 2, 2.3), line = ease((c - 2.55) * 2), talk = ease((c - 2.9) * 2), call = ease((c - 3.35) * 2)

    walls.forEach(({ g, m }, i) => {
      const gone = ease((c - 2.3) * 1.8)
      g.visible = gone < 0.99; m.opacity = (1 - gone) * mix(0.45, 1, apart); g.position.y = -gone * 0.9
      g.position.x = (i ? 0.05 : -0.85) + (i ? 1 : -1) * gone * 0.2
    })
    const there = ease((c - 0.35) * 2.5), leaves = ease((c - 2.6) * 1.6)
    server.group.visible = there * (1 - leaves) > 0.01
    server.group.scale.setScalar(Math.max(0.001, there * (1 - leaves)))
    server.group.position.y = S.y + leaves * 0.9 + Math.sin(now) * 0.02
    server.lamp.color.setHex(Math.sin(now * 5) > 0 ? GREEN : 0x1d5c34)
    calls.forEach((l) => fade(l, intro * 0.8))
    notes.forEach((m, i) => {
      const curve = i % 2 ? down : up, back = i > 1, t = (now * 0.3 + (i % 2) * 0.5) % 1
      m.position.copy(curve.getPoint(back ? 1 - t : t)); m.position.y += back ? -0.08 : 0.08
      m.quaternion.copy(camera.quaternion)
      fade(m, intro * Math.min(1, Math.sin(t * Math.PI) * 3))
    })
    const t = (now * 0.32) % 1, meet = ease(clamp(t * 2.2))
    halves.forEach((m, i) => {
      m.position.copy(direct.getPoint(i ? mix(1, 0.5, meet) : mix(0, 0.5, meet))); m.position.y += 0.42
      m.quaternion.copy(camera.quaternion)
      m.scale.setScalar(1 + (t > 0.46 ? Math.max(0, 0.35 - (t - 0.46) * 1.6) : 0))
      fade(m, check * (t > 0.85 ? (1 - t) / 0.15 : Math.min(1, t * 8)))
    })
    fade(tube, line * 0.92); fade(core, line)
    tube.geometry.setDrawRange(0, Math.floor(line * (tube.geometry.index?.count ?? 0) / 3) * 3)
    frames.forEach((m, i) => {
      const q = (now * mix(0.16, 0.3, call) + i / frames.length) % 1
      m.position.copy(direct.getPoint(1 - q)); m.position.y += 0.2; m.quaternion.copy(camera.quaternion)
      fade(m, talk * Math.min(1, Math.sin(q * Math.PI) * 2.5))
    })
    taps.forEach((m, i) => {
      const q = (now * 0.75 + i / taps.length) % 1
      m.position.copy(direct.getPoint(q)); m.position.y -= 0.14
      fade(m, call * Math.min(1, Math.sin(q * Math.PI) * 2.5))
    })
    // For the call the phone turns sideways and shows the computer.
    phone.group.rotation.z = -call * Math.PI / 2
    phone.group.position.x = A.x + call * 0.12
    phone.group.position.y = A.y + Math.sin(now * 0.9) * 0.015
    mirror.opacity = call; phone.landscape.visible = call > 0.01; portrait.opacity = 1 - call

    const far = size.wide ? mix(11.4, 9.6, clamp((size.w / size.h - 0.8) / 0.5)) : mix(15.5, 11, clamp((size.w / size.h - 0.8) / 0.8))
    camera.position.set(Math.sin(now * 0.12) * 0.25 + 0.3, 1.9 - line * 0.25, far + call * (size.wide ? 1.1 : 0.4))
    camera.lookAt(0.32, mix(1.2, 0.95, line), 0)
  })
  return { pause: (v: boolean) => stage.pause(v) }
}
