/* Home: three scroll positions, one continuous move.
   0 the phone and the computer, 1 hold the phone sideways and drag on it,
   2 leave the computer behind and answer your agent. */
import { LinearFilter, Raycaster, SRGBColorSpace, TextureLoader, Vector2, VideoTexture, type MeshBasicMaterial, type Object3D, type Texture } from 'three'
import { drawDesk, H, keepInside, overNote, W, type Desk } from './desktop'
import { makeLaptop, makePhone, texture } from './models'
import { clamp, ease, makeStage, mix, mix3, type V3 } from './stage'

interface Pose { lap: V3; turn: number; open: number; ph: V3; rot: V3; cam: V3; look: V3; mirror: number }
const WIDE: Pose[] = [
  { lap: [0.15, 0, 0], turn: -0.42, open: 1, ph: [-1.16, 0.86, 1.2], rot: [-0.06, 0.34, 0.03], cam: [0, 2.15, 8.6], look: [0, 0.72, 0], mirror: 0 },
  { lap: [0.35, 0, -0.5], turn: -0.16, open: 1, ph: [-0.2, 0.42, 2.35], rot: [-0.5, 0.06, -Math.PI / 2], cam: [0, 2.55, 7.3], look: [0.05, 0.7, 0.4], mirror: 1 },
  { lap: [1.5, 0, -2.2], turn: -0.6, open: 0.05, ph: [0, 0.98, 1.9], rot: [-0.03, -0.24, 0], cam: [0, 1.5, 6.6], look: [0.1, 0.86, 0], mirror: 0 },
]
const TALL: Pose[] = [
  { lap: [0.3, 0, -0.6], turn: -0.36, open: 1, ph: [-0.72, 0.8, 1], rot: [-0.06, 0.34, 0.03], cam: [0, 2.3, 14.2], look: [0, 0.7, 0], mirror: 0 },
  { lap: [0, 0, -0.9], turn: -0.1, open: 1, ph: [0, 0.3, 2.2], rot: [-0.45, 0, -Math.PI / 2], cam: [0, 3, 11.2], look: [0, 0.66, 0.4], mirror: 1 },
  { lap: [0.9, 0, -2.6], turn: -0.6, open: 0.05, ph: [0, 0.92, 1.4], rot: [-0.03, -0.2, 0], cam: [0, 1.5, 10.8], look: [0, 0.86, 0], mirror: 0 },
]

export async function startHome(host: HTMLElement, acts: HTMLElement[]) {
  const stage = makeStage(host, { env: 0.55, shadow: 0.34 }), { scene, camera, size } = stage

  const poster: Texture = await new TextureLoader().loadAsync('/media/app-answer.webp')
  poster.colorSpace = SRGBColorSpace
  const canvas = Object.assign(document.createElement('canvas'), { width: W, height: H }), ctx = canvas.getContext('2d')!
  const desk: Desk = { note: { x: 700, y: 220 }, finger: null, on: true }
  await document.fonts?.ready
  drawDesk(ctx, desk)
  const desktop = texture(canvas)
  const phone = makePhone(poster, desktop), laptop = makeLaptop(desktop)
  scene.add(phone.group, laptop.group)
  const portrait = phone.portrait.material as MeshBasicMaterial, landscape = phone.landscape.material as MeshBasicMaterial

  const video = Object.assign(document.createElement('video'), { src: '/media/app-answer.mp4', muted: true, loop: true, playsInline: true, preload: 'auto' })
  video.addEventListener('playing', () => {
    const t = new VideoTexture(video)
    t.colorSpace = SRGBColorSpace
    t.minFilter = LinearFilter
    portrait.map = t
  }, { once: true })

  // --- dragging the note -----------------------------------------------------
  const ray = new Raycaster(), at = new Vector2(), el = stage.renderer.domElement
  let held: { mesh: Object3D; dx: number; dy: number } | null = null, touched = false, mirror = 0
  const hit = (e: PointerEvent, mesh: Object3D[]) => {
    const r = el.getBoundingClientRect()
    at.set(((e.clientX - r.left) / r.width) * 2 - 1, -((e.clientY - r.top) / r.height) * 2 + 1)
    ray.setFromCamera(at, camera)
    const h = ray.intersectObjects(mesh, false)[0]
    return h?.uv ? { mesh: h.object, x: h.uv.x * W, y: (1 - h.uv.y) * H } : null
  }
  const targets = () => mirror > 0.6 ? [phone.landscape, laptop.display] : []
  el.addEventListener('pointerdown', (e) => {
    const p = hit(e, targets())
    if (!p || !overNote(desk, p.x, p.y)) return
    touched = true
    held = { mesh: p.mesh, dx: p.x - desk.note.x, dy: p.y - desk.note.y }
    desk.finger = { x: p.x, y: p.y, down: true }
    el.setPointerCapture(e.pointerId)
    e.preventDefault()
  })
  el.addEventListener('pointermove', (e) => {
    const p = hit(e, held ? [held.mesh] : targets())
    el.style.cursor = held ? 'grabbing' : p && overNote(desk, p.x, p.y) ? 'grab' : ''
    if (!held || !p) return
    desk.note = { x: p.x - held.dx, y: p.y - held.dy }
    desk.finger = { x: p.x, y: p.y, down: true }
    keepInside(desk)
    dirty = true
  })
  const drop = () => { held = null; desk.finger = null; dirty = true }
  el.addEventListener('pointerup', drop)
  el.addEventListener('pointercancel', drop)
  // While the note is held the finger moves the note, not the page.
  el.addEventListener('touchmove', (e) => { if (held) e.preventDefault() }, { passive: false })
  let dirty = true

  // --- frames ----------------------------------------------------------------
  let p = 0, sway = 0, tilt = 0, wantSway = 0, wantTilt = 0, clock = 0
  addEventListener('pointermove', (e) => { wantSway = e.clientX / innerWidth - 0.5; wantTilt = e.clientY / innerHeight - 0.5 }, { passive: true })
  const progress = () => {
    const mid = innerHeight / 2
    let v = 0
    acts.forEach((a, i) => { if (i) { const r = a.getBoundingClientRect(); v += clamp(1.2 * (1 - (r.top + r.height / 2 - mid) / r.height) - 0.1) } })
    return clamp(v, 0, acts.length - 1)
  }
  p = progress()

  stage.run((dt, now) => {
    clock += dt
    p = mix(p, progress(), 1 - Math.exp(-dt * 9))
    sway = mix(sway, wantSway, 1 - Math.exp(-dt * 4))
    tilt = mix(tilt, wantTilt, 1 - Math.exp(-dt * 4))
    const set = size.wide ? WIDE : TALL, i = clamp(Math.floor(p), 0, set.length - 2), t = ease(p - i), a = set[i], b = set[i + 1]
    const v = (k: 'lap' | 'ph' | 'rot' | 'cam' | 'look') => mix3(a[k], b[k], t), n = (k: 'turn' | 'open' | 'mirror') => mix(a[k], b[k], t)

    laptop.group.position.set(...v('lap'))
    laptop.group.rotation.y = n('turn')
    laptop.open(n('open'))
    const [px, py, pz] = v('ph'), [rx, ry, rz] = v('rot')
    phone.group.position.set(px, py + Math.sin(now * 0.9) * 0.018 * (1 - n('mirror')), pz)
    phone.group.rotation.set(rx + tilt * 0.1, ry + sway * 0.22, rz)
    mirror = n('mirror')
    // One picture goes dark before the other lights up, as a screen does.
    landscape.opacity = ease((mirror - 0.55) * 3)
    portrait.opacity = 1 - ease((mirror - 0.08) * 3)
    phone.landscape.visible = landscape.opacity > 0.01
    camera.position.set(...v('cam'))
    camera.lookAt(...v('look'))
    const s = size.wide ? [-0.215 * size.w, 0] : [0, -(p < 1 ? mix(0.27, 0.17, clamp(p)) : mix(0.17, 0.24, clamp(p - 1))) * size.h]
    camera.setViewOffset(size.w, size.h, s[0], s[1], size.w, size.h)

    // Until someone tries it, a finger shows how.
    if (!touched && mirror > 0.5) {
      const w = clock * 0.75
      desk.note = { x: 560 + Math.cos(w) * 230, y: 235 + Math.sin(w * 2) * 80 }
      keepInside(desk)
      desk.finger = { x: desk.note.x + 210, y: desk.note.y + 26, down: true }
      dirty = true
    } else if (!touched && desk.finger) { desk.finger = null; dirty = true }
    if (dirty) { drawDesk(ctx, desk); desktop.needsUpdate = true; dirty = !!held }

    const play = portrait.opacity > 0.05
    if (play && video.paused) video.play().catch(() => {})
    if (!play && !video.paused) video.pause()
  })
  return { pause(v: boolean) { stage.pause(v); if (v) video.pause() } }
}
