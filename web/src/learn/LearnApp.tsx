import { Suspense, lazy, useEffect, useRef, useState } from 'react'
import { learnState } from './state'
import '../styles/global.css'
import './learn.css'

const LearnScene = lazy(() => import('./LearnScene').then((m) => ({ default: m.LearnScene })))

interface Chapter {
  index: string
  eyebrow: string
  title: string
  accent?: string
  body: string
  detail?: string
}

const CHAPTERS: Chapter[] = [
  {
    index: '01',
    eyebrow: 'THE CAST',
    title: 'Three characters.',
    accent: 'One thread.',
    body: 'Your phone. Your computer. And one tiny server whose only job is introductions. Everything Hostpocket does happens between these three.',
    detail: 'The server is a 2 MB program running in Mumbai. It will leave the story soon — remember that.',
  },
  {
    index: '02',
    eyebrow: 'THE PROBLEM',
    title: 'They can’t find',
    accent: 'each other.',
    body: 'The internet is a maze of doors that only open from the inside. Your phone on 5G and your laptop on wifi both sit behind such doors — neither can simply "call" the other, because neither has a public address.',
    detail: 'The doors are called NAT — network address translation. Your router answers for you, and strangers can’t knock first.',
  },
  {
    index: '03',
    eyebrow: 'THE MATCHMAKER',
    title: 'A mutual friend',
    accent: 'passes notes.',
    body: 'Both devices call the little server and say the same room name — your Computer ID. The server passes folded notes between them: "here’s how to reach me." It never opens the notes. It never sees your screen, your keys, your files.',
    detail: 'The notes are WebRTC session descriptions and network candidates, relayed over a WebSocket. The room name looks like THR-XXXX-XXXX.',
  },
  {
    index: '04',
    eyebrow: 'THE HANDSHAKE',
    title: 'Prove it’s you —',
    accent: 'without saying it.',
    body: 'Your master password never travels. Instead, both sides run the same slow math on it and compare answers. Match: door opens. No match: silence. Even the matchmaker never learns the password.',
    detail: 'The math is argon2id — deliberately slow so guessing millions of passwords is impractical — plus a per-connection challenge so answers can’t be replayed.',
  },
  {
    index: '05',
    eyebrow: 'THE TUNNEL',
    title: 'Direct line.',
    accent: 'Server exits.',
    body: 'With introductions done, the devices punch through their doors and connect directly — phone to laptop, no middleman. The line is encrypted end-to-end. The matchmaker fades out of the story, exactly as promised.',
    detail: 'This is a WebRTC peer connection secured by DTLS: keys live only on your two devices. The server could be seized whole and reveal nothing.',
  },
  {
    index: '06',
    eyebrow: 'THE STREAM',
    title: 'Sixty frames.',
    accent: 'Zero cloud.',
    body: 'Your computer compresses its screen with the same hardware that streams movies, and ships frames down the tunnel — adapting quality to your network, moment to moment. Your taps and keystrokes ride a faster lane back.',
    detail: 'Capture is ScreenCaptureKit (macOS) / DXGI (Windows), encoded H.264 in hardware. Input rides an unordered lossy channel: a lost mouse-move is better than a late one.',
  },
  {
    index: '07',
    eyebrow: 'THE MATERIALS',
    title: 'What it’s',
    accent: 'built from.',
    body: 'One codebase, every screen. A pinch of native code where it counts.',
  },
  {
    index: '08',
    eyebrow: 'THE PLAYGROUND',
    title: 'Now touch',
    accent: 'everything.',
    body: 'Drag to orbit. Tap any character — the phone, the laptop, the little server, the tunnel — to hear its side of the story.',
  },
]

const STACK = [
  ['Flutter + Dart', 'One app for macOS, Windows, iPhone, Android — same code drives them all.'],
  ['Rust', 'The signaling server (2 MB, runs anywhere) and the native input shim that moves your cursor.'],
  ['WebRTC', 'Battle-tested video calling tech, repurposed: screen as the video, your taps as the data.'],
  ['libwebrtc + hardware codecs', 'The same encoder pipeline behind video calls — smooth under bad networks.'],
  ['AWS + Apache', 'One small box in Mumbai fronts the matchmaker over the existing web server.'],
  ['React + three.js', 'This site — including the scene behind these words.'],
  ['GitHub Actions', 'Every release is built by robots for all three platforms at once.'],
  ['argon2id + Ed25519', 'Password proof and device identity — cryptography, not accounts.'],
]

const ACTOR_CARDS: Record<string, { title: string; body: string }> = {
  phone: {
    title: 'THE PHONE — remote',
    body: 'Speaks the offer first: "here’s how to reach me." After the handshake it renders the incoming video stream and sends your touches back on the fast lane. If the link drops, it quietly redials until the thread is whole again.',
  },
  laptop: {
    title: 'THE COMPUTER — host',
    body: 'Waits in the room named by its Computer ID. Verifies your password proof, then captures its screen with movie-streaming hardware and answers your taps by moving its own cursor. Nothing leaves except encrypted frames.',
  },
  server: {
    title: 'THE MATCHMAKER — signaling',
    body: 'A 2 MB Rust program. Passes sealed introduction notes between devices in the same room, then leaves the story. Sees no passwords, no pixels, no keystrokes — ever. Costs almost nothing to run.',
  },
  tunnel: {
    title: 'THE TUNNEL — WebRTC + DTLS',
    body: 'The direct, end-to-end encrypted line between your two devices. Video frames flow one way, your input flows the other. Keys exist only at the two ends — not on the server, not in any cloud.',
  },
}

export default function LearnApp() {
  const pageRef = useRef<HTMLDivElement>(null)
  const [playground, setPlayground] = useState(false)
  const [selected, setSelected] = useState<'phone' | 'laptop' | 'server' | 'tunnel' | null>(null)

  useEffect(() => {
    const onScroll = () => {
      const el = pageRef.current
      if (!el) return
      const max = el.scrollHeight - window.innerHeight
      const p = max > 0 ? window.scrollY / max : 0
      learnState.chapter = p * (CHAPTERS.length - 1)
      setPlayground(learnState.chapter > CHAPTERS.length - 1.6)
    }
    onScroll()
    window.addEventListener('scroll', onScroll, { passive: true })
    return () => window.removeEventListener('scroll', onScroll)
  }, [])

  const pick = (a: typeof selected) => {
    learnState.selected = a
    setSelected(a)
  }

  return (
    <>
      <Suspense fallback={null}>
        <LearnScene playground={playground} onSelect={pick} />
      </Suspense>

      <div className="learn-page" ref={pageRef}>
        <header className="learn-top">
          <a className="learn-brand" href="/">HOSTPOCKET</a>
          <span className="learn-crumb">HOW IT WORKS</span>
        </header>

        {CHAPTERS.map((c, i) => (
          <section className="learn-beat" key={c.index} data-ch={i}>
            <div className="learn-card">
              <span className="learn-index">{c.index} / 08</span>
              <span className="eyebrow">{c.eyebrow}</span>
              <h2 className="display-lg">
                {c.title}
                {c.accent && (
                  <>
                    <br />
                    <span className="display-accent">{c.accent}</span>
                  </>
                )}
              </h2>
              <p className="lede">{c.body}</p>
              {c.detail && <p className="learn-detail">{c.detail}</p>}

              {i === 6 && (
                <div className="stack-grid">
                  {STACK.map(([name, what]) => (
                    <div className="glass stack-card" key={name}>
                      <span className="stack-card__name">{name}</span>
                      <span className="stack-card__what">{what}</span>
                    </div>
                  ))}
                </div>
              )}
            </div>
          </section>
        ))}

        {/* playground spacer: card floats over live scene */}
        <section className="learn-beat learn-beat--playground" />
      </div>

      {playground && selected && (
        <aside className="actor-card glass" role="dialog">
          <span className="eyebrow">{ACTOR_CARDS[selected].title}</span>
          <p>{ACTOR_CARDS[selected].body}</p>
          <button onClick={() => pick(null)}>CLOSE</button>
        </aside>
      )}
      {playground && !selected && (
        <div className="playground-hint">DRAG TO ORBIT · TAP A CHARACTER</div>
      )}
    </>
  )
}
