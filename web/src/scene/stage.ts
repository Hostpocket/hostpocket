/* What both 3D pages share: renderer, light, size, and drawing only when
   someone is looking. */
import {
  ACESFilmicToneMapping, DirectionalLight, HemisphereLight, Mesh, PCFSoftShadowMap, PerspectiveCamera, PlaneGeometry, PMREMGenerator,
  Scene, ShadowMaterial, WebGLRenderer,
} from 'three'
import { RoomEnvironment } from 'three/addons/environments/RoomEnvironment.js'

export const mix = (a: number, b: number, t: number) => a + (b - a) * t
export const clamp = (v: number, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, v))
export const ease = (t: number) => { t = clamp(t); return t * t * (3 - 2 * t) }
export type V3 = readonly [number, number, number]
export const mix3 = (a: V3, b: V3, t: number): [number, number, number] => [mix(a[0], b[0], t), mix(a[1], b[1], t), mix(a[2], b[2], t)]

export interface Stage {
  scene: Scene; camera: PerspectiveCamera; renderer: WebGLRenderer
  size: { w: number; h: number; wide: boolean }
  /** Call once; [draw] gets seconds since the last frame. */
  run(draw: (dt: number, now: number) => void): void
  pause(v: boolean): void
}

export function makeStage(host: HTMLElement, opts: { env: number; shadow: number }): Stage {
  const renderer = new WebGLRenderer({ antialias: true, alpha: true, powerPreference: 'low-power' })
  renderer.toneMapping = ACESFilmicToneMapping
  renderer.toneMappingExposure = 1.05
  renderer.shadowMap.enabled = true
  renderer.shadowMap.type = PCFSoftShadowMap
  host.append(renderer.domElement)

  const scene = new Scene(), camera = new PerspectiveCamera(28, 1, 0.1, 60)
  const pm = new PMREMGenerator(renderer)
  scene.environment = pm.fromScene(new RoomEnvironment(), 0.04).texture
  scene.environmentIntensity = opts.env
  pm.dispose()
  const key = new DirectionalLight(0xffffff, 2.4)
  key.position.set(-3.2, 6, 4.2)
  key.castShadow = true
  key.shadow.mapSize.set(1024, 1024)
  key.shadow.radius = 9
  key.shadow.normalBias = 0.03
  Object.assign(key.shadow.camera, { left: -4, right: 4, top: 4, bottom: -4, near: 0.5, far: 16 })
  scene.add(key, new HemisphereLight(0xffffff, 0x62e88b, 0.5))
  const floor = new Mesh(new PlaneGeometry(30, 30), new ShadowMaterial({ opacity: opts.shadow }))
  floor.rotation.x = -Math.PI / 2
  floor.position.y = -0.042
  floor.receiveShadow = true
  scene.add(floor)

  const size = { w: 1, h: 1, wide: true }
  let dpr = Math.min(devicePixelRatio, innerWidth < 900 ? 1.5 : 1.75)
  const fit = () => {
    size.w = host.clientWidth || 1
    size.h = host.clientHeight || 1
    size.wide = innerWidth > 896
    renderer.setPixelRatio(dpr)
    renderer.setSize(size.w, size.h, false)
    camera.aspect = size.w / size.h
    camera.updateProjectionMatrix()
  }
  fit()
  new ResizeObserver(fit).observe(host)

  let seen = true, paused = false, raf = 0, last = 0, slow = 0, tick: (dt: number, now: number) => void = () => {}
  const loop = (t: number) => {
    raf = requestAnimationFrame(loop)
    const dt = Math.min(0.05, (t - last) / 1000)
    // A weak graphics chip gets fewer pixels, not a stuttering page.
    slow = t - last > 45 && last ? slow + 1 : Math.max(0, slow - 0.5)
    if (slow > 40 && dpr > 1) { dpr = 1; slow = 0; fit() }
    last = t
    tick(dt, t / 1000)
    renderer.render(scene, camera)
  }
  const sync = () => {
    const go = seen && !paused && !document.hidden
    if (go && !raf) { last = performance.now(); raf = requestAnimationFrame(loop) }
    if (!go && raf) { cancelAnimationFrame(raf); raf = 0 }
  }
  return {
    scene, camera, renderer, size,
    run(draw) {
      tick = draw
      new IntersectionObserver(([e]) => { seen = e.isIntersecting; sync() }).observe(host)
      document.addEventListener('visibilitychange', sync)
      sync()
    },
    pause(v) { paused = v; sync() },
  }
}
