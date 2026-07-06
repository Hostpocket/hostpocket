/**
 * Frame-read state for the /learn scene. Scroll handler writes plain
 * numbers; R3F reads them in useFrame. No React state in the hot path
 * (same pattern as lib/state.ts on the landing page).
 */

export interface LearnState {
  /** Continuous chapter position, 0 (top) → 7 (playground). */
  chapter: number
  /** Which actor is selected in the playground (null = none). */
  selected: 'phone' | 'laptop' | 'server' | 'tunnel' | null
}

export const learnState: LearnState = {
  chapter: 0,
  selected: null,
}

export function damp(current: number, target: number, lambda: number, delta: number): number {
  return current + (target - current) * (1 - Math.exp(-lambda * delta))
}

export function clamp01(v: number): number {
  return Math.min(1, Math.max(0, v))
}

/** 0..1 progress through chapter n (0-indexed). */
export function chProgress(chapter: number, n: number): number {
  return clamp01(chapter - n)
}

/** Smooth 0→1→0 pulse centred on chapter n. */
export function chWindow(chapter: number, from: number, to: number, fade = 0.5): number {
  const inEdge = clamp01((chapter - from) / fade)
  const outEdge = clamp01((to - chapter) / fade)
  return Math.min(inEdge, outEdge)
}
