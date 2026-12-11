import { useReveal } from '../lib/useReveal'
import { Eyebrow, GlassCard } from '../components/ui'

/** Everything Hostpocket does, grouped. Kept in sync with the shipped app. */
const GROUPS = [
  {
    tag: 'AGENTS',
    title: 'Run many, miss nothing',
    items: [
      ['Parallel agent board', 'Every session at once in swipeable columns — Needs You · Working · Idle · Done — with approve, deny and interrupt inline.'],
      ['Join outside sessions', 'Claude Code or Codex already running in Warp or iTerm shows up too. One tap resumes it inside Hostpocket in its own folder.'],
      ['Start & resume', 'New Claude, Resume Claude (--continue), New Codex — launched on your machine from your pocket.'],
      ['Live terminal', 'The real TTY, streamed. Full keyboard, xterm-accurate, latency in keystrokes.'],
    ],
  },
  {
    tag: 'YOUR MACHINE',
    title: 'A control center in your hand',
    items: [
      ['System settings', 'Volume, brightness, Wi-Fi and VPN — flip them from the phone, live.'],
      ['App launcher', 'Open your apps fullscreen, hide, quit — or freeze one to zero CPU to save battery.'],
      ['Quit anything', 'Every open app listed; close any of them like ⌘Q from your pocket.'],
      ['Websites', 'Hotstar, YouTube, anything you save — opened in the Mac’s browser with one tap.'],
    ],
  },
  {
    tag: 'MONITOR',
    title: 'See what the machine is doing',
    items: [
      ['Live CPU · RAM', 'Real-time gauges, sampled only while you’re looking. Hostpocket stays the lightest app on the machine.'],
      ['Fan & temperature', 'Actual RPM and CPU die temp, so you know if it’s cooking behind a closed lid.'],
      ['Top processes', 'What’s eating memory, sorted — force-kill any of it with one tap.'],
      ['Battery on the hub', 'Charge, charging state and thermal warnings right on the main screen.'],
    ],
  },
  {
    tag: 'ALWAYS ON',
    title: 'Built for 24/7, away from home',
    items: [
      ['Lid-closed keep-awake', 'Agents keep running with the lid shut. Auto-reverts under 15% battery so a bag-packed laptop never cooks.'],
      ['Panic sleep', 'Sleep the Mac from anywhere, instantly.'],
      ['Idle screen pause', 'After 10 idle minutes the video encoder stops to save battery, and snaps back the instant you touch.'],
      ['Clipboard sync', 'Copy on the Mac, paste on the phone — and back — while connected.'],
    ],
  },
  {
    tag: 'TOUCH & SCREEN',
    title: 'Your Mac, as a touchscreen',
    items: [
      ['Pixel-smooth scroll', 'Trackpad-grade, 1:1 with your finger. No dead zone, no overshoot.'],
      ['Multi-finger gestures', 'Three fingers switch Spaces, four open Mission Control — like the trackpad, over the wire.'],
      ['Pick screen & desktop', 'Choose which monitor to watch and flip between virtual desktops.'],
      ['Quality modes', 'Sharper text, smoother motion, or lowest latency — pick per session, or let auto decide.'],
      ['Stylus ready', 'Apple Pencil maps to an absolute pointer — the software half of a snap-on Mac touchscreen.'],
    ],
  },
  {
    tag: 'IN THE BROWSER',
    title: 'No install. Any device.',
    items: [
      ['Full remote in a tab', 'The entire remote — screen, touch, terminal, control center — runs in Safari or Chrome. Nothing to install.'],
      ['Add to Home Screen', 'Save it as an app on iPhone or Android; it opens fullscreen like a native install.'],
      ['Hardware-encoded video', 'The same end-to-end encrypted H264 stream native apps get, full Retina resolution.'],
      ['Agent usage monitor', 'Your Claude Code limits live: 5-hour and weekly windows, reset times, and what’s eating them.'],
    ],
  },
  {
    tag: 'CONNECT & TRUST',
    title: 'Yours, and only yours',
    items: [
      ['Multi-computer switch', 'An address book of your machines — one tap to hop between home, office, a teammate’s.'],
      ['QR pairing', 'Scan the code on the Mac; the password never leaves your phone’s secure enclave.'],
      ['End-to-end P2P', 'DTLS-SRTP peer-to-peer. A blind relay sees only encrypted setup — never your screen.'],
      ['Auto-update', 'The app tells you when a new build ships and links straight to it.'],
    ],
  },
]

export function Capabilities({ reducedMotion }: { reducedMotion: boolean }) {
  const ref = useReveal<HTMLElement>(reducedMotion)

  return (
    <section ref={ref} id="capabilities" className="beat" data-beat="cap">
      <div className="container">
        <div className="cap-head">
          <span data-reveal>
            <Eyebrow>EVERYTHING IT DOES</Eyebrow>
          </span>
          <h2 className="display-lg" data-reveal>
            One thread,
            <br />
            <span className="display-accent">the whole machine</span>
          </h2>
          <p className="lede" data-reveal>
            Start as a phone remote for your coding agents. Grow into a control center, a system
            monitor, and the software half of a touchscreen Mac — all peer-to-peer, all yours.
          </p>
        </div>

        <div className="cap-grid">
          {GROUPS.map((g) => (
            <div key={g.tag} data-reveal>
              <GlassCard className="cap-card">
                <span className="cap-card__tag">{g.tag}</span>
                <h3 className="cap-card__title">{g.title}</h3>
                <ul className="cap-list">
                  {g.items.map(([name, body]) => (
                    <li key={name}>
                      <span className="cap-list__name">{name}</span>
                      <span className="cap-list__body">{body}</span>
                    </li>
                  ))}
                </ul>
              </GlassCard>
            </div>
          ))}
        </div>
      </div>
    </section>
  )
}
