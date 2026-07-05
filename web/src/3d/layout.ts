import { Vector3 } from 'three'

/**
 * Beat-indexed keyframes for everything that moves with the story.
 * Index i = state at beat boundary i (0 = page top … 5 = page bottom).
 * evalKeyframes() smoothsteps between adjacent frames.
 */

export type Vec3 = [number, number, number]

export const LAPTOP_POS: Vec3 = [-1.6, 0, 0]

/** Where the thread leaves the laptop (near the screen's core). */
export const THREAD_START: Vec3 = [-1.45, 0.72, 0.05]

export const CAMERA_POS: Vec3[] = [
  [0.7, 0.95, 4.8], // beat 0 — hero establishing shot
  [-0.9, 1.05, 3.4], // beat 1 — close on the agent core
  [-0.2, 1.7, 5.6], // beat 2 — pulled back, laptop alone
  [1.7, 1.0, 4.3], // beat 3 — orbit right, phone joins frame
  [0.5, 0.75, 3.1], // beat 4 — tight on the braided thread
  [0.0, 1.5, 6.4], // beat 5 — wide two-node emblem
]

export const CAMERA_LOOK: Vec3[] = [
  [0, 0.45, 0],
  [-1.4, 0.5, 0],
  [-1.4, 0.4, 0],
  [0.1, 0.55, 0],
  [0.25, 0.6, 0],
  [0.0, 0.5, 0],
]

export const PHONE_POS: Vec3[] = [
  [3.1, 1.5, -2.6], // distant, out of reach
  [3.1, 1.5, -2.6],
  [2.7, 1.15, -1.4], // drifting closer as friction builds
  [1.95, 0.78, 0.75], // tethered — front of stage
  [1.9, 0.72, 0.45],
  [1.6, 0.62, 0.05],
]

export const PHONE_ROT_Y: number[] = [-0.9, -0.9, -0.65, -0.32, -0.3, -0.22]

/** Thread endpoint rides with the phone (its top edge). */
export function phoneThreadAnchor(phonePos: Vector3): Vector3 {
  return new Vector3(phonePos.x - 0.05, phonePos.y + 0.42, phonePos.z)
}

const tmpA = new Vector3()
const tmpB = new Vector3()

function smoothstep(t: number): number {
  return t * t * (3 - 2 * t)
}

/** Sample a keyframe track at a fractional beat, writing into `out`. */
export function evalKeyframes(frames: Vec3[], beat: number, out: Vector3): Vector3 {
  const clamped = Math.min(Math.max(beat, 0), frames.length - 1)
  const i = Math.min(Math.floor(clamped), frames.length - 2)
  const t = smoothstep(clamped - i)
  tmpA.set(...frames[i])
  tmpB.set(...frames[i + 1])
  return out.copy(tmpA).lerp(tmpB, t)
}

export function evalScalarKeyframes(frames: number[], beat: number): number {
  const clamped = Math.min(Math.max(beat, 0), frames.length - 1)
  const i = Math.min(Math.floor(clamped), frames.length - 2)
  const t = smoothstep(clamped - i)
  return frames[i] + (frames[i + 1] - frames[i]) * t
}
