#!/usr/bin/env python3
"""Writes index.html, compare.html and changelog.html. Edit the text here, then run it."""

NAV = [('/compare', 'Compare'), ('/changelog', 'What’s new'), ('https://github.com/ggaryaman12/tether', 'Source')]


def page(path, title, desc, url, body, home=False):
    nav = ''
    for href, name in NAV:
        here = ' aria-current="page"' if href == url else ''
        nav += f'<a href="{href}"{here}>{name}</a>'
    cls = ' class="home"' if home else ''
    canon = 'https://hostpocket.vercel.app' + url
    header = f'<header><a class="name" href="/">Hostpocket</a>{nav}</header>'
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
    <footer><span>Free and open source, AGPL-3.0</span><a href="/">Home</a><a href="https://github.com/ggaryaman12/tether/issues">Report a mistake</a></footer>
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
<div class="hero" id="top">
  %HEADER%
  <div class="hero-in">
    <div>
      <h1>Your computer, on your phone.</h1>
      <p class="lead">Touch its screen, open its apps, run a terminal, and answer your coding agents from wherever you are. Free, open source, no account.</p>
      <p class="acts"><a class="go" id="primary" href="#download">Set it up</a><a class="plain" href="#watch">Watch the film</a></p>
    </div>
    <figure class="phone">
      <video id="demo" src="/media/app-answer.mp4" poster="/media/app-answer.webp" width="590" height="1230" autoplay muted loop playsinline aria-label="The Hostpocket app: a coding agent asks for permission, a tap on Answer opens it, a tap on Approve and it carries on."></video>
      <button type="button" id="pause" aria-pressed="false">Pause</button>
    </figure>
  </div>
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
    <p>Choose what you want to hear about: CPU, memory, battery or heat. The checks use readings the computer already sends, so they add no load.</p>
  </div>
</section>

<section id="privacy">
  <h2>Nobody in the middle</h2>
  {named([
    ('Straight between your devices', '<p>Screen, keys and terminal go directly from the computer to the phone, encrypted end to end. A small server introduces the two and then has nothing to see.</p>'),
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
  <p>Linux computers, sound and strict office networks are <a href="/compare#limits">not covered yet</a>.</p>
</section>
''', home=True)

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
    ('Strict networks', '<p>The two devices connect directly. Some mobile carriers and offices block that, and there is no relay to fall back on yet.</p>'),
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

D19, D18, D12, D9 = [(f'2026-12-{n:02}', f'{n} December 2026') for n in (19, 18, 12, 9)]
LOG = [
    ('0.25.3', D19, ['Copy text from the terminal: press and hold it, then tap Copy.', 'Choose the terminal’s text size.', 'A program that prints nonstop no longer clogs the phone. The terminal skips ahead to the latest screen.', 'Alerts stack, so a new one no longer replaces the last.', 'If the web app is slow to load, it offers a reload.']),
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
