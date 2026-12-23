#!/usr/bin/env python3
"""Writes every page of the site, docs/FEATURES.md and the list inside the app.

Edit the text here (features: docs/features.json), then run it from anywhere."""
import html
import json
import os

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.chdir(os.path.join(ROOT, 'web'))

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
    header = f'<header><a class="name" href="/">Hostpocket</a><nav aria-label="Site">{nav}</nav></header>'
    main = f'<main id="main">\n{body}\n    </main>' if home else f'{header}\n    <main id="main">\n{body}\n    </main>'
    main = main.replace('%HEADER%', header)
    open(path, 'w').write(f'''<!doctype html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <link rel="icon" type="image/svg+xml" href="/favicon.svg" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <meta name="theme-color" content="#070709" />
    <title>{title}</title>
    <meta name="description" content="{desc}" />
    <link rel="canonical" href="{canon}" />
    <meta property="og:title" content="{title}" />
    <meta property="og:description" content="{desc}" />
    <meta property="og:url" content="{canon}" />
    <meta property="og:image" content="https://hostpocket.vercel.app/og.jpg" />
    <meta name="twitter:card" content="summary_large_image" />
    <link rel="preconnect" href="https://fonts.googleapis.com" />
    <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
    <link href="https://fonts.googleapis.com/css2?family=Archivo:wght@700;800&family=Inter:wght@400;600&family=JetBrains+Mono:wght@500&display=swap" rel="stylesheet" />
    <script type="module" src="/src/pages/page.ts"></script>
  </head>
  <body{cls}>
    <a class="skip" href="#main">Skip to content</a>
    {main}
    <footer><span>Free and open source, AGPL-3.0</span><a href="/">Home</a>{nav}<a href="{SOURCE}">Source code</a><a href="{SOURCE}/issues">Report a mistake</a></footer>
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
    return f'''<div class="cmd"><span>{label}</span><code tabindex="0">{cmd}</code><button type="button" data-copy data-track="copy_install:{track}">Copy</button></div>'''


def manual(name, steps):
    items = ''.join(f'<li>{x}</li>' for x in steps)
    return f'<details><summary>{name}</summary><ol>{items}</ol></details>'


page('index.html', 'Hostpocket: your computer, on your phone',
     'Touch your computer’s screen, open apps, run a terminal and answer your coding agents from your phone. Free, open source, encrypted, no account. For Mac and Windows.',
     '/', f'''
<div class="story" id="top">
  <div class="track"><div class="scene" aria-hidden="true"></div></div>
  <div class="act hero">
    %HEADER%
    <div class="hero-in">
      <div>
        <h1>Your computer, on your phone.</h1>
        <p class="lead">Touch its screen, open its apps, run a terminal, and answer your coding agents from wherever you are. Free, open source, no account.</p>
        <p class="acts"><a class="go" id="primary" href="#download">Set it up</a><a class="plain" href="#watch">Watch the film</a></p>
      </div>
      <figure class="phone">
        <video id="demo" src="/media/app-answer.mp4" poster="/media/app-answer.webp" width="590" height="1230" muted loop playsinline preload="none" aria-label="The Hostpocket app: a coding agent asks for permission, a tap on Answer opens it, a tap on Approve and it carries on."></video>
      </figure>
    </div>
  </div>
  <div class="act" id="touch">
    <div class="act-in">
      <h2>Touch here. It happens there.</h2>
      <p>Hold the phone sideways and it is your computer’s screen. Drag, tap, pinch and scroll land on the real thing.</p>
      <p class="try">Try it: drag the yellow note on the phone.</p>
    </div>
  </div>
  <div class="act" id="away">
    <div class="act-in">
      <h2>Close the laptop. Keep going.</h2>
      <p>Keep awake holds the Mac at work with the lid shut. When a coding agent has a question, your phone asks you. Tap Approve and it carries on.</p>
      <p><a class="plain" href="/agents">Or let your AI agent do the work</a></p>
    </div>
  </div>
  <button type="button" id="pause" aria-pressed="false">Pause</button>
</div>

<section id="watch">
  <h2>A morning with it</h2>
  <video class="film" src="/media/hostpocket-story.mp4" poster="/media/film-poster.webp" width="1280" height="720" controls playsinline preload="none" aria-label="Film: starting work on a laptop, then finishing it from a phone on the way to the office. 87 seconds, with sound."></video>
  <p class="src">87 seconds, with sound. Music: “Dreams Become Real” and “Inspired” by Kevin MacLeod (incompetech.com), CC BY 4.0.</p>
</section>

<section id="agents" class="split">
  <div>
    <h2>Show your agent the bug</h2>
    <p>Take a photo or pick a screenshot. It lands on the computer and its path is typed at the prompt, so Claude Code or Codex can look at it.</p>
    <p>The terminal has the keys a phone keyboard leaves out: Esc, arrows, Tab, Ctrl. When an agent needs a yes, your phone tells you.</p>
    <p>Your own scripts can do that too:</p>
    <p><code class="line">hostpocket notify "build done"</code></p>
  </div>
  <figure class="phone small"><img src="/media/app-terminal.webp" width="590" height="1230" loading="lazy" alt="The terminal on a phone: an agent has read a photo, found the bug and asks whether to apply a one-line fix. Keys for Esc, arrows and Ctrl sit below." /></figure>
</section>

<section id="apps" class="wide">
  <figure><img src="/media/app-dock.webp" width="1500" height="702" loading="lazy" alt="The dock on a phone held sideways, with large icons for the apps on the Mac." /></figure>
  <div class="cols">
    <h2>Every app, one tap</h2>
    <p>Stand the phone beside the keyboard and it’s a dock: tap an app and it comes to the front on the computer. Away from the desk, the live screen takes your touch directly. Tap, drag, pinch, scroll.</p>
  </div>
</section>

<section id="care" class="split flip">
  <div class="pair">
    <figure class="phone small"><img src="/media/app-relief.webp" width="590" height="1189" loading="lazy" alt="Relief on a phone: 44 percent of memory available, buttons to free memory and clean caches, and the biggest memory users." /></figure>
    <figure class="phone small"><img src="/media/app-control.webp" width="590" height="1189" loading="lazy" alt="Controls on a phone: Wi-Fi, lock, screenshot, keep awake, volume, playback and brightness." /></figure>
  </div>
  <div>
    <h2>Look after it from afar</h2>
    <p>Free up memory when the Mac slows down. Lock it, change the volume, or keep it awake with the lid closed so work carries on.</p>
    <p>Choose what you want to hear about: CPU, memory, battery or heat.</p>
    <p><a href="/features">All features, with something to try for each</a></p>
  </div>
</section>

<section id="privacy">
  <h2>Nobody in the middle</h2>
  {named([
    ('Straight between your devices', '<p>Screen, keys and terminal go directly from the computer to the phone, encrypted end to end. A small server introduces the two. If a network blocks direct connections, it carries the encrypted traffic too, without being able to read it. <a href="/how-it-works">How it works</a></p>'),
    ('You approve every device', '<p>A new phone needs your password and a yes on the computer. The password is checked between the two devices and is never sent to a server.</p>'),
    ('You can check', f'<p>All of it is <a href="https://github.com/ggaryaman12/tether">open source</a>, and you can run the server yourself. We count anonymous use, such as which features get opened. You can turn that off.</p>'),
  ])}
</section>

<section id="download">
  <h2>Two minutes to set up</h2>
  <ol class="steps">
    <li><h3>On the computer, paste this into a terminal</h3>
      {command('Mac', 'curl -fsSL https://hostpocket.vercel.app/install.sh | bash', 'mac_linux')}
      {command('Windows', 'irm https://hostpocket.vercel.app/install.ps1 | iex', 'windows')}
      <p class="src">Or download it: <a href="{DL}/macos.dmg?src=landing">Mac</a>, <a href="{DL}/windows-setup.exe?src=landing">Windows (beta)</a>. <a href="{DL}/android.apk?src=landing">Android app</a>, if you don’t want the web app.</p></li>
    <li><h3>Choose a password</h3><p>On a Mac, also allow Screen Recording and Accessibility when it asks. That is what lets your phone see the screen and move the pointer.</p></li>
    <li><h3>Point your phone’s camera at the code on the computer</h3><p>It opens the app in your browser. Add it to the Home Screen and it behaves like any other app.</p></li>
  </ol>
  <div class="more">
  {manual('Downloaded the Mac app and macOS won’t open it?', ['Move tether.app to Applications.', 'Open it once, then go to System Settings, Privacy &amp; Security, and choose Open Anyway. macOS asks because the app isn’t notarised by Apple yet. It only asks once.'])}
  {manual('Windows says it protected your PC?', ['Choose More info, then Run anyway. The app isn’t signed with a paid Windows certificate yet.', 'If the firewall asks, choose Allow. Hostpocket talks to your phone directly.'])}
  {manual('Installing the Android app', ['Open the downloaded file and allow installs from your browser when Android asks.', 'Scan the code on the computer from inside the app.'])}
  </div>
  <p>Linux computers and sound are <a href="/compare#limits">not covered yet</a>.</p>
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
<h1>Everything it does</h1>
<p class="lead">{count} things, each with something to try. The same list is in the app, under Features.</p>
<fieldset class="pick"><legend>Show what works on my computer</legend>
<label><input type="radio" name="os" value="" checked> Any</label><label><input type="radio" name="os" value="mac"> Mac</label><label><input type="radio" name="os" value="windows"> Windows</label><label><input type="radio" name="os" value="linux"> Linux</label>
<output id="shown">{count} features</output></fieldset>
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
<h1>Let your agent use your computer</h1>
<p class="lead">You are out. Your code, your tools and your logins are at home. Invite the agent you already talk to, and it does the work there while your phone asks for your yes.</p>
<p class="quote">“Check my iOS app on branch new-cart. If it builds, make an Android build too and tell me when it’s done.”</p>
<section id="set-up">
<h2>Set it up in a minute</h2>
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
<div class="scene" aria-hidden="true"></div>
<button type="button" id="pause" aria-pressed="false">Pause</button>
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
<h1>Which remote desktop should you use?</h1>
<p class="lead">Maybe not ours. Hostpocket is made for one person reaching their own computers from a phone, often with coding agents running on them. If that isn’t you, something below fits better.</p>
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

D20, D19, D18, D12, D9 = [(f'2026-12-{n:02}', f'{n} December 2026') for n in (20, 19, 18, 12, 9)]
LOG = [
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
