/* A small made-up desktop, drawn on a canvas. The laptop and the phone show the
   same canvas, so moving the note on one moves it on the other. */
export const W = 1280, H = 800

export interface Desk { note: { x: number; y: number }; finger: { x: number; y: number; down: boolean } | null; on: boolean }
const NOTE = { w: 420, h: 330 }

export const overNote = (d: Desk, x: number, y: number) =>
  x > d.note.x && x < d.note.x + NOTE.w && y > d.note.y && y < d.note.y + NOTE.h

export const keepInside = (d: Desk) => {
  d.note.x = Math.min(W - NOTE.w - 20, Math.max(20, d.note.x))
  d.note.y = Math.min(H - NOTE.h - 110, Math.max(56, d.note.y))
}

export function drawDesk(c: CanvasRenderingContext2D, d: Desk) {
  const round = (x: number, y: number, w: number, h: number, r: number | number[]) => { c.beginPath(); c.roundRect(x, y, w, h, r) }
  const shadow = (blur: number, y: number, a: number) => { c.shadowColor = `rgba(0,0,0,${a})`; c.shadowBlur = blur; c.shadowOffsetY = y }
  const font = (px: number, weight = 500) => { c.font = `${weight} ${px}px Inter, system-ui, sans-serif` }

  // Wallpaper: evening hills.
  const sky = c.createLinearGradient(0, 0, 0, H)
  sky.addColorStop(0, '#173a44'); sky.addColorStop(0.55, '#e7a36f'); sky.addColorStop(1, '#f3cf9b')
  c.fillStyle = sky; c.fillRect(0, 0, W, H)
  c.fillStyle = '#f9e6c0'; c.beginPath(); c.arc(930, 400, 62, 0, 7); c.fill()
  for (const [col, base, amp, f, o] of [['#b5694f', 470, 60, 0.0052, 1], ['#6d3f45', 560, 70, 0.0041, 3.2], ['#2d2733', 660, 60, 0.0058, 5]] as const) {
    c.fillStyle = col; c.beginPath(); c.moveTo(0, H)
    for (let x = 0; x <= W; x += 16) c.lineTo(x, base + Math.sin(x * f + o) * amp + Math.sin(x * f * 2.7 + o) * amp * 0.25)
    c.lineTo(W, H); c.fill()
  }

  // Menu bar
  c.fillStyle = 'rgba(12,16,20,0.55)'; c.fillRect(0, 0, W, 36)
  c.fillStyle = '#fff'; font(17, 600); c.textBaseline = 'middle'; c.textAlign = 'left'; c.fillText('Notes', 28, 19)
  font(17); c.fillText('File    Edit    View', 104, 19); c.textAlign = 'right'; c.fillText('9:41', W - 26, 19); c.textAlign = 'left'

  // Terminal window behind
  shadow(46, 22, 0.45); c.fillStyle = '#101216'; round(86, 104, 620, 400, 16); c.fill(); shadow(0, 0, 0)
  ;['#ff5f57', '#febc2e', '#28c840'].forEach((x, i) => { c.fillStyle = x; c.beginPath(); c.arc(114 + i * 24, 130, 7, 0, 7); c.fill() })
  c.font = "500 21px 'JetBrains Mono', ui-monospace, monospace"
  ;[['$ npm test', '#f4f2ee'], ['  login            ok', '#62e88b'], ['  checkout         ok', '#62e88b'], ['  search           ok', '#62e88b'], ['', ''], ['128 passed', '#f4f2ee'], ['$', '#f4f2ee']].forEach(([t, col], i) => { c.fillStyle = col; c.fillText(t, 116, 184 + i * 38) })

  // Dock
  c.fillStyle = 'rgba(255,255,255,0.26)'; round(W / 2 - 250, H - 92, 500, 78, 22); c.fill()
  ;['#4b8df8', '#f4f2ee', '#62e88b', '#f2b03d', '#e8604c', '#9a7bf0'].forEach((x, i) => { c.fillStyle = x; round(W / 2 - 234 + i * 80, H - 83, 60, 60, 15); c.fill() })

  // The note you can drag
  const { x, y } = d.note, held = d.finger?.down
  shadow(held ? 70 : 40, held ? 34 : 18, held ? 0.5 : 0.4); c.fillStyle = '#fff6cf'; round(x, y, NOTE.w, NOTE.h, 16); c.fill(); shadow(0, 0, 0)
  c.fillStyle = '#f3dc85'; round(x, y, NOTE.w, 46, [16, 16, 0, 0]); c.fill()
  ;['#c9ac3f', '#c9ac3f', '#c9ac3f'].forEach((q, i) => { c.fillStyle = q; c.beginPath(); c.arc(x + 26 + i * 22, y + 23, 6, 0, 7); c.fill() })
  c.fillStyle = '#2b2408'; font(34, 700); c.fillText('Move me', x + 30, y + 92)
  font(23); ['Drag this note', 'on the phone. It moves', 'on the computer too.'].forEach((t, i) => c.fillText(t, x + 30, y + 146 + i * 38))

  if (d.finger) {
    c.fillStyle = d.finger.down ? 'rgba(7,7,9,0.34)' : 'rgba(7,7,9,0.2)'
    c.beginPath(); c.arc(d.finger.x, d.finger.y, d.finger.down ? 34 : 42, 0, 7); c.fill()
    c.lineWidth = 4; c.strokeStyle = 'rgba(255,255,255,0.9)'; c.stroke()
  }
}
