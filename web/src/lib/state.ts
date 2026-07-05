/**
 * Shared, frame-read scroll/pointer state.
 *
 * GSAP ScrollTrigger *writes* plain numbers here on scroll.
 * R3F components *read* them inside useFrame and lerp toward targets.
 * No React state in the hot path — zero re-renders while scrolling.
 */

export interface ScrollState {
  /** Continuous narrative position, 0 (top) → 5 (bottom). */
  beat: number
  /** 0..1 amount of "encryption braid" applied to the thread. */
  braid: number
  /** 0..1 packet stream intensity along the thread. */
  packetFlow: number
  /** 0..1 agent-core energy (1 = running hot, dips during beat 2). */
  coreEnergy: number
  /** Normalized pointer, -1..1 each axis (0,0 = center). */
  pointerX: number
  pointerY: number
}

export const scrollState: ScrollState = {
  beat: 0,
  braid: 0,
  packetFlow: 0.35,
  coreEnergy: 1,
  pointerX: 0,
  pointerY: 0,
}

/** Framerate-independent exponential lerp helper for useFrame. */
export function damp(current: number, target: number, lambda: number, delta: number): number {
  return current + (target - current) * (1 - Math.exp(-lambda * delta))
}

export function clamp01(v: number): number {
  return Math.min(1, Math.max(0, v))
}

/** Progress (0..1) of the scene through beat `n` (1-indexed). */
export function beatProgress(beat: number, n: number): number {
  return clamp01(beat - (n - 1))
}
