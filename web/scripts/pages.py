#!/usr/bin/env python3
"""Writes every page of the site, docs/FEATURES.md and the list inside the app.

Edit the text here (features: docs/features.json), then run it from anywhere."""
import argparse
import html
import json
import os

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.chdir(os.path.join(ROOT, 'web'))

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--site-only', action='store_true',
                    help='Generate web pages without changing docs or app assets.')
args = parser.parse_args()

NAV = [('/features', 'Features'), ('/agents', 'AI agents'), ('/how-it-works', 'How it works'), ('/compare', 'Compare'), ('/changelog', 'What’s new')]
SOURCE = 'https://github.com/ggaryaman12/tether'
PAGES = []


def page(path, title, desc, url, body, home=False, cls=''):
    PAGES.append(url)
    nav = ''
    for href, name in NAV:
        here = ' aria-current="page"' if href == url else ''
        nav += f'<a href="{href}"{here}>{name}</a>'
    cls = ' class="home"' if home else f' class="{cls}"' if cls else ''
    canon = 'https://hostpocket.vercel.app' + url
    header = f'''<header class="site-header"><div class="header-inner">
      <a class="name" href="/" aria-label="Hostpocket home">Hostpocket</a>
      <nav class="desktop-nav" aria-label="Site">{nav}</nav>
      <a class="header-get" href="/#download">Get Hostpocket</a>
      <details class="mobile-menu"><summary aria-label="Site menu">Menu</summary>
        <nav aria-label="Mobile site">{nav}<a href="https://hostpocket-app.vercel.app/?src=landing">Open web app</a></nav>
      </details>
    </div></header>'''
    main = f'{header}\n    <main id="main" tabindex="-1">\n{body}\n    </main>'
    open(path, 'w').write(f'''<!doctype html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <link rel="icon" type="image/svg+xml" href="/favicon.svg" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0, viewport-fit=cover" />
    <meta name="theme-color" content="#000000" />
    <title>{title}</title>
    <meta name="description" content="{desc}" />
    <link rel="canonical" href="{canon}" />
    <meta property="og:title" content="{title}" />
    <meta property="og:description" content="{desc}" />
    <meta property="og:url" content="{canon}" />
    <meta property="og:image" content="https://hostpocket.vercel.app/og.jpg" />
    <meta name="twitter:card" content="summary_large_image" />
    <script type="module" src="/src/pages/page.ts"></script>
  </head>
  <body{cls}>
    <a class="skip" href="#main">Skip to content</a>
    {main}
    <footer class="site-footer"><div class="footer-top">
      <a class="footer-name" href="/">Hostpocket</a>
      <p>Your computer, within reach.<br><span>Free and open source. AGPL-3.0.</span></p>
    </div><nav aria-label="Footer"><a href="/">Home</a>{nav}<a href="{SOURCE}">Source code</a><a href="{SOURCE}/issues">Report a mistake</a><a href="https://hostpocket-app.vercel.app/?src=landing">Open web app</a></nav></footer>
  </body>
</html>
''')


def rows(items):
    return '<ul class="rows">\n' + '\n'.join(
        f'  <li><div>{a}</div><div>{b}</div></li>' for a, b in items) + '\n</ul>'


def named(items):
    return rows([(f'<h3>{a}</h3>', b) for a, b in items])


DL = 'https://hostpocket-stats.vercel.app/dl'
APP = 'https://hostpocket-app.vercel.app/?src=landing'


def command(label, cmd, track):
    return f'''<div class="cmd"><span>{label}</span><code tabindex="0" aria-label="{label} install command">{cmd}</code><button type="button" data-copy aria-label="Copy {label} install command" data-track="copy_install:{track}">Copy</button></div>'''


def manual(name, steps):
    items = ''.join(f'<li>{x}</li>' for x in steps)
    return f'<details class="faq-item"><summary>{name}</summary><div class="answer"><ol>{items}</ol></div></details>'


page('index.html', 'Hostpocket: your computer, in your pocket',
     'Control your Mac or PC from your phone or any browser. Use your screen, apps, terminals and AI agents. Free, open source, no account.',
     '/', f'''
<section class="hero" id="top" aria-labelledby="hero-title">
  <div class="hero-copy wrap">
    <p class="eyebrow">Hostpocket / Remote desktop</p>
    <h1 id="hero-title">Your computer.<br><span>In your pocket.</span></h1>
    <div class="hero-meta grid">
      <p class="lead">Control your Mac or PC from your phone or any browser. Your apps, terminals, and AI agents come with you.</p>
      <div class="hero-actions">
        <div class="acts"><a class="go" id="primary" href="#download">Get Hostpocket</a><a class="button secondary" href="{APP}">Open web app <span aria-hidden="true">↗</span></a></div>
        <p class="src">Free. Open source. No account.</p>
      </div>
    </div>
  </div>
  <figure class="hero-media" id="watch">
    <video id="demo" src="/media/hostpocket-launch.mp4" poster="/media/hostpocket-launch.jpg" width="1280" height="720" autoplay muted playsinline loop preload="none" aria-label="Hostpocket launch video showing your computer on your phone"></video>
    <figcaption class="wrap media-caption"><span>Your desktop. Wherever you are.</span><button class="video-toggle" type="button" id="pause" aria-controls="demo" aria-label="Pause launch video" aria-pressed="false">Pause video</button></figcaption>
  </figure>
</section>

<section class="wrap control-section" id="touch" aria-labelledby="control-title">
  <div class="section-heading grid">
    <p class="eyebrow">01 / Take control</p>
    <h2 id="control-title">Type, click,<br>and scroll.</h2>
    <p class="section-note">Reach for your phone. Tap, drag, pinch, and scroll on your computer’s screen. Turn it sideways for more room.</p>
  </div>
  <figure class="control-media">
    <img src="/media/app-dock.webp" width="1500" height="702" loading="lazy" decoding="async" alt="Hostpocket on a phone in landscape, with the Mac’s open apps in a dock" />
    <figcaption>Open an app. Switch a window. Pick up where you left off.</figcaption>
  </figure>
</section>

<section class="feature-section wrap" id="features" aria-labelledby="feature-title">
  <div class="section-heading grid">
    <p class="eyebrow">02 / More than a screen</p>
    <h2 id="feature-title">Everything<br>you left open.</h2>
    <div class="section-note"><p>Use your apps. Check your terminal. Give your agent an answer.</p><a class="text-link" href="/features">Explore all features <span aria-hidden="true">↗</span></a></div>
  </div>
  <div class="strip-controls"><p class="src" id="strip-help">Swipe or use the arrows to explore.</p><div><button type="button" data-slide="-1" aria-label="Previous features" aria-controls="feature-strip">←</button><button type="button" data-slide="1" aria-label="Next features" aria-controls="feature-strip">→</button></div></div>
  <div class="feature-strip" id="feature-strip" tabindex="0" role="region" aria-label="Hostpocket feature screenshots" aria-describedby="strip-help">
    <article class="feature-card" id="care"><div class="card-copy"><p class="eyebrow">Controls</p><h3>Control your Mac.</h3><p>Lock your Mac. Change the volume. Keep it awake while you work.</p></div><div class="card-media"><img src="/media/app-control.webp" width="590" height="1189" loading="lazy" decoding="async" alt="Mac controls for Wi-Fi, lock, screenshot, keep awake, volume and brightness" /></div></article>
    <article class="feature-card" id="apps"><div class="card-copy"><p class="eyebrow">Apps</p><h3>Open any app.</h3><p>Bring an app or an open window to the front on your computer.</p></div><div class="card-media landscape"><img src="/media/app-dock.webp" width="1500" height="702" loading="lazy" decoding="async" alt="The Mac app dock with large icons on a phone held sideways" /></div></article>
    <article class="feature-card"><div class="card-copy"><p class="eyebrow">Terminal</p><h3>Use your terminal.</h3><p>Use Esc, Tab, arrows, and Ctrl. Send a photo or file straight to your prompt.</p></div><div class="card-media"><img src="/media/app-terminal.webp" width="590" height="1230" loading="lazy" decoding="async" alt="A coding terminal on a phone with Esc, arrow and Ctrl keys" /></div></article>
    <article class="feature-card"><div class="card-copy"><p class="eyebrow">Relief</p><h3>Free up memory.</h3><p>Free memory, clean caches, and see what is using your resources.</p></div><div class="card-media"><img src="/media/app-relief.webp" width="590" height="1189" loading="lazy" decoding="async" alt="Memory usage and controls to free memory and clean caches on a Mac" /></div></article>
    <article class="feature-card" id="agents"><div class="card-copy"><p class="eyebrow">AI agents</p><h3>Answer your agents.</h3><p>See which agent needs you. Tap Answer, check its request, and respond.</p></div><div class="card-media"><img src="/media/app-answer.webp" width="590" height="1230" loading="lazy" decoding="async" alt="An AI agent waiting for permission, with Answer and Approve controls" /></div></article>
  </div>
  <div class="feature-foot"><p>Your scripts can reach you too: <code>hostpocket notify &quot;build done&quot;</code></p><a class="text-link" href="/agents">Meet your agent board <span aria-hidden="true">↗</span></a></div>
</section>

<section class="wrap setup-section" id="download" aria-labelledby="setup-title">
  <div class="section-heading grid"><p class="eyebrow">03 / Get connected</p><h2 id="setup-title">Three steps.<br>Then you’re in.</h2><p class="section-note">Start on your computer. Finish on the device in your hand.</p></div>
  <ol class="setup-grid">
    <li><span class="step-number" aria-hidden="true">01</span><h3>Install on your computer</h3><p>Get Hostpocket and choose a password. On a Mac, allow Screen Recording and Accessibility.</p><div class="download-links"><a class="button" href="{DL}/macos.dmg?src=landing">Download for Mac</a><a class="button secondary" href="{DL}/windows-setup.exe?src=landing">Windows (beta)</a></div></li>
    <li><span class="step-number" aria-hidden="true">02</span><h3>Open on your phone</h3><p>Use your browser on iPhone, iPad, or Android. Add it to your Home Screen for quick access.</p><div class="download-links"><a class="button" href="{APP}">Open web app</a><a class="text-link" href="{DL}/android.apk?src=landing">Download Android app</a></div></li>
    <li><span class="step-number" aria-hidden="true">03</span><h3>Scan or type the ID</h3><p>Scan the code on your computer, or enter its ID in the web app. Enter your password and approve the new device on your computer.</p><a class="text-link" href="/how-it-works">How pairing works <span aria-hidden="true">↗</span></a></li>
  </ol>
  <details class="install-options faq-item"><summary>Prefer to install from a terminal?</summary><div class="answer">
    {command('Mac', 'curl -fsSL https://hostpocket.vercel.app/install.sh | bash', 'mac_linux')}
    {command('Windows', 'irm https://hostpocket.vercel.app/install.ps1 | iex', 'windows')}
  </div></details>
  <p class="src after">Windows is in beta. Linux can control other computers but cannot share its screen yet. <a class="text-link" href="/compare#limits">See current limits</a></p>
  <p class="copy-status sr-only" role="status" aria-live="polite"></p>
</section>

<section class="wrap connection-section" id="privacy" aria-labelledby="connection-title">
  <div class="section-heading grid"><p class="eyebrow">04 / Beyond your Wi-Fi</p><h2 id="connection-title">A blocked direct link.<br>A way through.</h2><p class="section-note">Your devices connect directly when they can. When a network blocks that link, an encrypted relay carries the connection.</p></div>
  <div class="connection-path" role="img" aria-label="Your phone connects directly to your computer, or uses an encrypted relay if the direct connection is blocked"><span>Your phone</span><div><span class="path-label">Direct when possible</span><span class="path-line" aria-hidden="true"></span><span class="path-label">Encrypted relay when needed</span></div><span>Your computer</span></div>
  {named([
    ('Your connection stays private', '<p>Your screen, input, and terminal are encrypted end to end on either path. The relay carries the traffic without being able to read it.</p>'),
    ('You decide who gets in', '<p>A new device needs your password and your approval on the computer. Your password is checked between your devices, never sent to a server.</p>'),
    ('Know the tradeoff', '<p>The relay is slower. The screen updates about once a second on this path. Direct connections use live video. <a class="text-link" href="/how-it-works">See how it works</a></p>'),
    ('You can check the source', f'<p>Hostpocket is <a href="{SOURCE}">open source</a>. You can run your own server. Anonymous usage counts can be turned off in the app.</p>'),
  ])}
</section>

<section class="wrap real-section" id="real" aria-labelledby="real-title" hidden>
  <div class="section-heading grid"><p class="eyebrow">Real use</p><h2 id="real-title">On real phones.</h2><p class="section-note">Short clips filmed on real devices, and what people say.</p></div>
  <div class="real-clips"></div>
  <ul class="real-words"></ul>
</section>

<section class="wrap faq-section" id="faq" aria-labelledby="faq-title">
  <div class="section-heading grid"><p class="eyebrow">05 / A few answers</p><h2 id="faq-title">Before you go.</h2><p class="section-note">The practical details, without the small print.</p></div>
  <div class="faq-list">
    <details class="faq-item"><summary>Do I need an account or a subscription?</summary><div class="answer"><p>No. Hostpocket is free and open source, including for work. You pair your devices with a password and approve them on your computer.</p></div></details>
    <details class="faq-item"><summary>Can I use it on my iPhone?</summary><div class="answer"><p>Yes. <a class="text-link" href="{APP}">Open the web app</a> in your browser, then add it to your Home Screen. You can also connect from iPad, Android, or another computer’s browser.</p></div></details>
    <details class="faq-item" id="away"><summary>Does my computer need to stay awake?</summary><div class="answer"><p>Yes. Leave it running Hostpocket. On a Mac, Keep awake lets your work continue with the lid closed. You can also choose alerts for CPU, memory, battery, and heat.</p></div></details>
    <details class="faq-item"><summary>Can I send a screenshot to my coding agent?</summary><div class="answer"><p>Yes. Pick a photo or file on your phone. It lands on the computer and its path is typed at the prompt so Claude Code or Codex can read it. <a class="text-link" href="/agents">Set up an agent</a></p></div></details>
    {manual('macOS won’t open the downloaded app. What next?', ['Move tether.app to Applications.', 'Open it once, then go to System Settings, Privacy &amp; Security, and choose Open Anyway. The app is not notarised by Apple yet. You only need to do this once.'])}
    {manual('Windows says it protected my PC. What next?', ['Choose More info, then Run anyway. The app is not signed with a paid Windows certificate yet.', 'If the firewall asks, choose Allow so Hostpocket can connect to your phone.'])}
    {manual('How do I install the Android app?', ['Open the downloaded APK and allow installs from your browser when Android asks.', 'Scan the code on your computer from inside the app.'])}
    <details class="faq-item"><summary>What does not work yet?</summary><div class="answer"><p>Linux cannot share its screen. Windows has fewer extras than Mac. Computer audio is not sent to your phone. <a class="text-link" href="/compare#limits">Read the full limits</a></p></div></details>
    <details class="faq-item"><summary>What usage data do you collect?</summary><div class="answer"><p>Anonymous usage, such as which features you open and whether connecting worked. Never your screen, files, or terminal content. Turn it off under Usage in the app. <a class="text-link" href="{SOURCE}/blob/main/docs/ANALYTICS-PLAN.md">See what is counted</a></p></div></details>
    <details class="faq-item"><summary>Can I watch a longer walkthrough?</summary><div class="answer">
      <video class="film" src="/media/hostpocket-story.mp4" poster="/media/film-poster.webp" width="1280" height="720" controls playsinline preload="none" aria-label="Hostpocket walkthrough: starting work on a computer and continuing from a phone"></video>
      <p class="src">87 seconds, with sound. Music: “Dreams Become Real” and “Inspired” by Kevin MacLeod (incompetech.com), CC BY 4.0.</p>
    </div></details>
  </div>
  <div class="closing"><p>Leave your desk.<br>Keep your computer close.</p><div class="acts"><a class="go" href="#download">Get Hostpocket</a><a class="button secondary" href="{APP}">Open web app <span aria-hidden="true">↗</span></a></div></div>
</section>
''', home=True)

FEATURES = json.load(open(os.path.join(ROOT, 'docs', 'features.json')))['groups']
OS = {'mac': 'Mac', 'windows': 'Windows', 'linux': 'Linux'}


def feature(f):
    tag = f' <span class="new">New in {f["new"]}</span>' if f.get('new') else ''
    sample = f'<code class="line" tabindex="0">{html.escape(f["try"])}</code>' if f.get('code') else html.escape(f['try'], quote=False)
    note = f'<p class="src">{f["note"]}</p>' if f.get('note') else ''
    return (f'<li data-on="{" ".join(f["on"])}"><div><h3>{f["name"]}{tag}</h3><p class="src">{", ".join(OS[o] for o in f["on"])}</p></div>'
            f'<div><p>{html.escape(f["what"], quote=False)}</p><p class="ex"><b>Try it</b> {sample}</p>{note}</div></li>')


groups = ''.join(f'''<section id="{g["id"]}">
<h2>{g["name"]}</h2>
<ul class="rows">{"".join(feature(f) for f in g["items"])}</ul>
{f'<p class="src after">{g["note"]}</p>' if g.get("note") else ""}
</section>
''' for g in FEATURES)
toc = ''.join(f'<li><a href="#{g["id"]}">{g["name"]}</a></li>' for g in FEATURES)
count = sum(len(g['items']) for g in FEATURES)
page('features.html', 'Everything Hostpocket does',
     f'All {count} features of Hostpocket with something to try for each: touch screen, terminal, coding agents, alerts, apps, servers and privacy. Shows what works on Mac, Windows and Linux.',
     '/features', f'''
<h1>Your computer.<br>All of it.</h1>
<p class="lead">{count} features, each with something to try. Filter by your computer to see what works.</p>
<fieldset class="pick"><legend>Show what works on my computer</legend>
<label><input type="radio" name="os" value="" checked> Any</label><label><input type="radio" name="os" value="mac"> Mac</label><label><input type="radio" name="os" value="windows"> Windows</label><label><input type="radio" name="os" value="linux"> Linux</label>
<output id="shown" aria-live="polite">{count} features</output></fieldset>
<div class="book">
<nav class="toc" aria-label="Features"><ul>{toc}</ul></nav>
<div>
{groups}
<a class="go" href="/#download">Set it up</a>
<p class="src after">Missing something? <a href="/compare#limits">What it can’t do yet</a></p>
</div></div>
''')

page('agents.html', 'Let Muse, Claude or Codex use your computer',
     'Give an AI agent safe access to your own computer: it runs commands, builds your apps and uses the screen, and asks you on your phone before it changes anything. Free and open source.',
     '/agents', f'''
<h1>Your agent.<br>Your computer.</h1>
<p class="lead">Invite the agent you already use to work with your code, tools, and apps. Review its requests from your phone.</p>
<p class="quote">“Check my iOS app on branch new-cart. If it builds, make an Android build too and tell me when it’s done.”</p>
<section id="set-up">
<h2>Invite. Choose. Connect.</h2>
<ol class="steps">
<li><h3>Invite it</h3><p>On your phone or in the computer app, open AI agents and choose Invite an agent.</p></li>
<li><h3>Choose what it may do</h3><p><b>Look only</b> reads and checks. <b>Ask me first</b> waits for your yes before anything changes. <b>Work freely</b> still asks before it deletes, pushes, or touches passwords and keys.</p></li>
<li><h3>Paste the instructions into your chat</h3><p>They hold a private link and tell the agent how to use it. Then say what you want done.</p></li>
</ol>
</section>
<section id="which">
<h2>Works with</h2>
{named([
  ('Muse and others with a browser', '<p>The link opens a plain page with a command box and buttons to open apps, switch windows and press things by name. It rarely needs a screenshot, so each step takes seconds.</p>'),
  ('Agents with a terminal', '<p>One file, nothing to install but Node 22:</p><p><code class="line" tabindex="0">curl -fsSL https://hostpocket-app.vercel.app/agent/hostpocket.mjs -o hostpocket.mjs</code></p><p><code class="line" tabindex="0">node hostpocket.mjs "&lt;your link&gt;" run "git status" --cwd "~/code/app"</code></p>'),
  ('Claude, Codex and anything that speaks MCP', '<p>The same file is an MCP server. Use <code>node</code> as the command, and the file, your link and <code>mcp</code> as its arguments.</p>'),
])}
</section>
<section id="guide">
<h2>For the agent: how to work here</h2>
<p>You don’t have to read this out. The instructions you paste already point the agent to it.</p>
<ul class="rows">{"".join(feature(f) for g in FEATURES if g["id"] == "operator" for f in g["items"])}</ul>
</section>
<section id="safe">
<h2>Before you invite one</h2>
{named([
  ('The link is the key', '<p>Whoever has it can do what you chose. Send it to your agent only. It ends by itself after an hour, a day or a week, and Stop ends it at once.</p>'),
  ('Its maker sees what it sees', '<p>The connection to your computer is encrypted end to end, so we can’t read it. But what an agent reads goes to the company that runs it. Keep it out of folders you would not show them.</p>'),
  ('Agents can be fooled', '<p>A web page or a file can contain text meant to trick an agent. That is why changing things asks you first, with the exact command on your screen. Read it before you allow it.</p>'),
  ('Sending messages', '<p>It can use your apps once you allow the mouse and keyboard. Ask it to check the text and the person with you before it sends anything.</p>'),
  ('Mac for now', '<p>The computer needs to be a Mac that is awake and running Hostpocket.</p>'),
])}
<a class="go" href="/#download">Get Hostpocket</a>
</section>
''')

CHAPTERS = [
    ('Two devices that can’t find each other', 'Your phone and your computer both sit behind a router. Routers let you call out, but nobody can call in. So neither can reach the other by itself.',
     'This is called NAT. It is why remote desktop apps usually send everything through their own servers.'),
    ('A small server introduces them', 'Both call our little server and name the same computer ID. It hands each one a note with the other’s address, and that is its whole job.',
     'The notes are WebRTC session descriptions and network candidates, sent over a secure WebSocket. The server is open source, and you can run your own.'),
    ('They check each other', 'Both work out an answer from your password and this exact connection, then compare. The password itself is never sent. A new phone also needs a yes on the computer.',
     'Argon2id makes guessing slow. The answer covers both ends’ encryption certificates, so a server in the middle would be caught. Five wrong tries lock pairing for ten minutes.'),
    ('Then they talk directly', 'The phone and the computer connect straight to each other. If a network won’t allow that, our server passes the locked messages along. It has no key to them.',
     'WebRTC with DTLS and SRTP, or, through the server, X25519 and AES-256-GCM. Either way the keys exist only on your two devices.'),
    ('After that it is a video call with your computer', 'The screen comes to you as video. Your taps go back on a faster lane of their own, so they don’t wait for the picture.',
     'Hardware H.264 video. Pointer moves may be dropped, because a late one is worse than a lost one. Keys, terminal and files always arrive, in order.'),
]
KNOWS = named([
    ('What our server can see', '<p>The computer ID, the two internet addresses, when they connected and, when it has to pass messages along, how much.</p>'),
    ('What it can’t', '<p>Your screen, what you type, your files, your terminal, your password.</p>'),
    ('What stays on your computer', '<p>The list of phones you approved, and a scrambled form of your password that can check it but not reveal it.</p>'),
    ('What we count', f'<p>Anonymous use, such as which features get opened and whether connecting worked. Never content. You can turn it off under Usage in the app. <a href="{SOURCE}/blob/main/docs/ANALYTICS-PLAN.md">Exactly what is counted</a></p>'),
    ('What it is built from', f'<p>One Flutter app for phone and computer, WebRTC for the connection, and a little Rust for the mouse, the keyboard and the server. <a href="{SOURCE}">Read the source</a></p>'),
])
steps = ''.join(f'<li class="chapter"><div><h2>{t}</h2><p>{b}</p><p class="src">{d}</p></div></li>' for t, b, d in CHAPTERS)
page('how-it-works.html', 'How Hostpocket connects your phone and your computer',
     'How your phone finds your computer, why our server can’t read anything, how the password is checked without being sent, and what the server can and can’t see.',
     '/how-it-works', f'''
<h1>How it works</h1>
<p class="lead">Your phone and your computer, talking directly. Here is how they find each other, and who can see what.</p>
<div class="tale">
<ol>{steps}</ol>
</div>
<section id="knows">
<h2>Who can see what</h2>
{KNOWS}
<a class="go" href="/#download">Set it up</a>
</section>
''', cls='how')

# ---- the same list for the docs and the app ----
md = ['# What Hostpocket does', '', f'{count} features. Generated from [`features.json`](features.json) by `web/scripts/pages.py`;',
      'the same list is on <https://hostpocket.vercel.app/features> and in the app.', '']
for g in FEATURES:
    md += [f'## {g["name"]}', '', '| Feature | What it does | Try it | Works on |', '|---|---|---|---|']
    for f in g['items']:
        t = f'`{f["try"]}`' if f.get('code') else f['try']
        what = f['what'] + (f' {f["note"]}' if f.get('note') else '')
        md.append(f'| **{f["name"]}** | {what} | {t} | {", ".join(OS[o] for o in f["on"])} |')
    md += ['', g['note'], ''] if g.get('note') else ['']
if not args.site_only:
    open(os.path.join(ROOT, 'docs', 'FEATURES.md'), 'w').write('\n'.join(md))
    json.dump({'groups': FEATURES}, open(os.path.join(ROOT, 'app', 'assets', 'features.json'), 'w'), ensure_ascii=False, separators=(',', ':'))

PICK = named([
    ('You work from a phone', '<p>Tap, drag, pinch and scroll land on the computer as real input. Your apps and open windows sit in a dock, and the terminal has the keys a phone keyboard lacks.</p>'),
    ('You run coding agents', '<p>See which Claude Code or Codex session is working and which is waiting, answer it from the phone, and send it a screenshot of the bug.</p>'),
    ('You don’t want an account', '<p>There isn’t one. Screen, input and terminal go straight between your devices, encrypted end to end. Work use is free.</p>'),
])
OTHERS = named([
    ('RustDesk', '<p>Also open source and free. You can host its ID and relay servers yourself, and it falls back to a relay when a direct connection fails. Choose it if you look after many computers or your network blocks direct connections.</p><p class="src"><a href="https://rustdesk.com/">rustdesk.com</a>, <a href="https://github.com/rustdesk/rustdesk-server">server source</a></p>'),
    ('Chrome Remote Desktop', '<p>Free and simple, from Google. You sign in with a Google account on both devices. Choose it if you already live in Chrome and only want to see your desktop now and then.</p><p class="src"><a href="https://support.google.com/chrome/answer/1649523">Google’s setup guide</a></p>'),
    ('AnyDesk and TeamViewer', '<p>Established support tools with long feature lists. Their free versions are for personal use only. Choose them if you run a help desk and have a licence.</p><p class="src"><a href="https://anydesk.com/en/commercial-use">AnyDesk on commercial use</a>, <a href="https://www.teamviewer.com/en/global/support/knowledge-base/teamviewer-classic/licensing/personal-use/commercial-use-suspected/">TeamViewer on commercial use</a></p>'),
    ('Herdr and Rex', '<p>Excellent homes for terminals and coding agents. They work with terminals, not with your screen, mouse and apps. Choose one if a terminal is all you need.</p><p class="src"><a href="https://herdr.dev">herdr.dev</a>, <a href="https://www.superlogical.com/rex">Rex</a></p>'),
])
LIMITS = named([
    ('Linux', '<p>You can control other computers from Linux, but it can’t share its own screen yet.</p>'),
    ('Windows', '<p>In beta. Screen and control work; some Mac extras are missing.</p>'),
    ('Strict networks', '<p>The two devices connect directly when they can. Where a network blocks that, it goes through our server, encrypted. That is slower, and the screen updates about once a second.</p>'),
    ('Sound', '<p>The computer’s audio isn’t sent to your phone.</p>'),
    ('App stores', '<p>On iPhone and iPad it’s a web app you add to the Home Screen. Android also has an APK.</p>'),
])
page('compare.html', 'Which remote desktop should you use? Hostpocket compared',
     'An honest comparison of Hostpocket with RustDesk, Chrome Remote Desktop, AnyDesk, TeamViewer, Herdr and Rex, including what Hostpocket can’t do yet.',
     '/compare', f'''
<h1>Find your fit.</h1>
<p class="lead">Hostpocket is for reaching your own computers from a phone, with your apps and agents in place. Here is how the alternatives compare.</p>
<section id="pick">
<h2>Pick Hostpocket if</h2>
{PICK}
</section>
<section id="others">
<h2>Pick something else if</h2>
{OTHERS}
</section>
<section id="limits">
<h2>What Hostpocket can’t do yet</h2>
{LIMITS}
<a class="go" href="/#download">Get Hostpocket</a>
<p class="src" style="margin-top:2rem">Other products checked on 19 December 2026 against their own pages.</p>
</section>
''')

D30, D29, D20, D19, D18, D12, D9 = [(f'2026-12-{n:02}', f'{n} December 2026') for n in (30, 29, 20, 19, 18, 12, 9)]
J2 = ('2027-01-02', '2 January 2027')
LOG = [
    ('0.27.2', J2, ['Keep an agent going without a new link. When its access has under three days left, tap Keep on the Agents page for seven more days. A day before it ends, you get a heads-up.', 'AI agents get only what changed on screen after each step, once the screen has settled. That makes their replies shorter and faster. Each button keeps the same id while the app stays open.', 'After an agent fills in a field, Hostpocket reads the field back and tells the agent if the text did not land.']),
    ('0.27.1', D30, ['AI agents type and click only in the app they meant. If another app is in front, they stop without typing anything. Found in a real test, where an agent typed into the wrong window.', 'Opening an app that is already running brings it to the front.']),
    ('0.27.0', D30, ['Switch window shows every open window in one list. Tap one and you are there. Search it by app or title.', 'Run your saved recipes from Quick Open on your phone, filling in the blanks.', 'AI agents can run any long task in the background and check on it later, and see all open windows even with many apps open.', 'Agents can see and press things on Windows computers too, and wait while you use the keyboard or mouse on Windows and Linux.', 'If the computer app crashed, the next start notes it in the diagnostics log, when diagnostics are on.']),
    ('0.26.9', D30, ['When an AI agent needs your yes and Hostpocket is closed on your phone, the phone shows a notification. Allow notifications for Hostpocket once; it comes straight from your computer, encrypted, with no Hostpocket server in between.', 'Agents never fight you for the mouse: while you type or move the pointer, they wait for a pause, and stop if you keep going.', 'Agents press buttons without moving your pointer where the app allows it, and point at exactly one thing by its number from what they last saw. A number never carries over to another window.', 'Update the computer app to get this.']),
    ('0.26.8', D30, ['AI agents using the command-line tool keep one connection open: after the first command, each one answers in about a second instead of ten.', 'Ask a running Claude chat in Warp, Terminal or iTerm something and get its whole answer back in one step, without reading the screen.', 'Links come with their web address when an agent reads a window, and finding a page returns its exact link.', 'Invitation links are hidden from what agents can read, like passwords. Update the computer app to get this.']),
    ('0.26.7', D30, ['AI agents work several times faster: they send a whole plan in one go instead of one step at a time, and every action answers with what is on screen now.', 'New steps for agents: wait until something appears, fill a field, read the page address, find a page in open tabs and browser history, use the clipboard.', 'Recipes: a task that worked once is saved with your yes, and next time runs in seconds. They stay on your computer. Update the computer app to get this.']),
    ('0.26.6', D30, ['A row of keys for the app in front: Reload and Address in a browser, Run in Xcode, Commands in VS Code, Stop in a terminal.', 'Quick Open: type an app, a website, or text, and it opens or types on the computer. Can also search the Mac with Spotlight.', 'Dictation: speak, and the words are typed on the computer.', 'The Mac keyboard opens by itself when you tap into a text field on the Mac, and closes when you leave it.', 'Keys click softly in the web app too. Update the computer app to get the app keys and the auto keyboard.']),
    ('0.26.5', D30, ['The Mac app no longer quits when you type very fast or press many shortcuts.', 'Desktop browsers get the real mouse and keyboard: type on your own keyboard, scroll with two fingers, pinch to zoom, right click.', 'Cmd shortcuts become Ctrl when you control a Windows or Linux computer.']),
    ('0.26.4', D29, ['New phone layout: a trackpad under the picture, and a Mac keyboard with esc, ctrl, option and cmd.', 'Turn the phone sideways: the whole screen is a trackpad, with a slim side rail.', 'Opens straight to your last computer.', 'A Hostpocket item in the Mac menu bar: status, devices, allow or deny, disconnect.']),
    ('0.26.3', D20, ['Keeps working when an introduction server is down: the computer stays on several, and the phone uses one that works. Update the computer app to get this.']),
    ('0.26.2', D20, ['iPhone, iPad and laptop can stay connected at the same time, up to four devices. Update the computer app to get this.', 'Connects directly more often. Phone and computer could lose each other’s first messages, and then the link went through the server or did not open.', 'AI agents press buttons by name, list and switch windows, and read a window as text instead of guessing in a picture.', 'The invitation for an agent is readable text, not only a copy button. Requests say what happens if you allow them.', 'Buttons and fields have names for screen readers, password managers and browser agents.', 'Actions on the screen view: open an app, switch window, send keys and paste text without aiming.', 'If nobody approves a new device, the phone now says so.']),
    ('0.26.1', D20, ['Works on networks that allow no direct connection, such as many offices, mobile carriers and cloud machines. It then goes through our server, encrypted so the server can’t read it. Update the computer app to get this.', 'Clear reasons when connecting fails: computer off, wrong password, or network.', 'Nobody can push your phone off the computer any more without signing in first.', 'After a lost connection the terminal carries on exactly where it was. Nothing is missing, nothing shows twice.', 'Windows: Monitor with processor, memory and the biggest programs, and alerts for both.', 'A phone that was replaced by another one no longer takes the connection back by itself.', 'More time to approve a new phone while it reconnects.']),
    ('0.26.0', D20, ['Invite an AI agent to work on your computer: Muse, Claude, Codex or any other. You choose whether it may only look, asks you first, or works freely, and you can stop it at any moment. <a href="/agents">How to set it up</a>', 'Macs with an Apple chip now download about 14 MB instead of 42.']),
    ('0.25.3', D20, ['Signing in is now tied to the encrypted connection itself, and the computer proves who it is too. Not even our own server could stand in between. Update both the computer app and reload the web app to get it.', 'Typing and clicks no longer get lost on a weak network.', 'Copy text from the terminal: press and hold it, then tap Copy.', 'Choose the terminal’s text size.', 'A list of everything Hostpocket does, in the app and on this site. Tap one to open it.', 'A program that prints nonstop no longer clogs the phone. The terminal skips ahead to the latest screen.', 'Alerts stack, so a new one no longer replaces the last.', 'The installer checks that the app really comes from us, and keeps your old version until the new one opens.', 'If the web app is slow to load, it offers a reload.']),
    ('0.25.2', D19, ['The phone terminal now has Esc, arrows, Tab and Ctrl in the web app, and Ctrl works with typed letters.', 'Send a photo or file to your computer. It lands in <code>~/Hostpocket</code> and its path is typed at the prompt.', '<code>hostpocket notify "build done"</code> alerts your phone from any script on a Mac.', 'An alert when an agent needs your answer. One tap takes you to it.', 'If your computer is off, the app says so in about 4 seconds, not a minute. Connecting now has a Cancel button.', 'Several files can be sent one after another.', 'Closing a terminal asks first if you typed in it.', 'Programs that report their status with OSC 7501 show up on the agent board.', 'Scanning a code that uses a different server now asks first.']),
    ('0.25.1', D19, ['Alerts for CPU, memory, battery and heat.', 'Start Hostpocket when you log in.', 'With the keyboard open, taps in the web app land where you touch.', 'Connect no longer spins forever when the computer is off.', 'Downloads are 3 to 7 MB smaller.']),
    ('0.25.0', D19, ['Scan the computer’s code with your normal phone camera to pair.', 'A feedback button, anonymous.', 'The first new Windows build since 0.23.3.']),
    ('0.24.6 to 0.24.8', D18, ['Zoom and position stay put when the keyboard opens.', 'Rotate with the phone, or with a button.']),
    ('0.24.0', D12, ['Tether became Hostpocket, and the source opened under AGPL-3.0.']),
    ('0.23.0 to 0.23.3', D9, ['Live Claude Code sessions on the phone, and messages to a session that’s already running.', 'Every open window as a live preview in the dock.', 'A frozen picture recovers by itself.']),
    ('0.22.0', D9, ['Relief: free up memory and clean caches from the phone.']),
]
RELEASES = rows([(f'<h2>{v}</h2><time datetime="{d[0]}">{d[1]}</time>',
                  '<ul>' + ''.join(f'<li>{x}</li>' for x in xs) + '</ul>') for v, d, xs in LOG])
page('changelog.html', 'What’s new in Hostpocket',
     'Every Hostpocket release in plain words: new features, fixes and dates.',
     '/changelog', f'''
<h1>What’s new</h1>
<p class="lead">The computer app updates itself. The web app is current each time you open it.</p>
<section id="releases" aria-label="Releases">
{RELEASES}
<p style="margin-top:2rem"><a href="https://github.com/ggaryaman12/tether-releases/releases">Files for every release</a></p>
</section>
''')

open('public/sitemap.xml', 'w').write('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
     + ''.join(f'  <url><loc>https://hostpocket.vercel.app{u}</loc></url>\n' for u in PAGES) + '</urlset>\n')
open('public/robots.txt', 'w').write('User-agent: *\nAllow: /\nSitemap: https://hostpocket.vercel.app/sitemap.xml\n')
