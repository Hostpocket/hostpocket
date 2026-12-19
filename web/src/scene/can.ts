/* Separate from the scene, so a browser that can't run it never downloads it. */
export const canDo3d = () => {
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return false
  const c = (navigator as { connection?: { saveData?: boolean } }).connection
  if (c?.saveData) return false
  try { return !!document.createElement('canvas').getContext('webgl2') } catch { return false }
}
