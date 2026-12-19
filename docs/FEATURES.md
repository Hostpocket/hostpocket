# What Hostpocket does

36 features. Generated from [`features.json`](features.json) by `web/scripts/pages.py`;
the same list is on <https://hostpocket.vercel.app/features> and in the app.

## Your screen, under your thumb

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Live screen you can touch** | See the computer live and use it like a touchscreen: tap, drag, scroll, pinch to zoom. | Pinch into a button that is too small to hit, then tap it. | Mac, Windows |
| **Full keyboard** | Type with the phone's keyboard, with a row for Cmd, Option, Esc and arrows. Zoom stays where you left it. | Open a search box on the computer, tap the keyboard button and type. | Mac, Windows |
| **Several monitors** | Switch between displays. It remembers the one you used last. | Tap the display button in the screen view. | Mac, Windows |
| **Three-finger swipes** | Move between desktops and open Mission Control with the same gestures as a trackpad. | Swipe left with three fingers. | Mac |
| **Rotate and fill** | Turn the phone, or use the rotate button when the phone refuses to. | Tap rotate in the screen view. | Mac, Windows |
| **Picture quality** | Choose sharper text, smoother motion or the lowest delay. Automatic by default. | Reading code on a slow network? Pick Sharper text. | Mac, Windows |
| **Shared clipboard** | Copy on the computer, paste on the phone, and the other way round. | Copy a link on the computer and paste it into a chat on the phone. | Mac, Windows |

## Coding agents and the terminal

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Agent board** | Every Claude Code and Codex session with its real name and state: working, waiting for you, or done. On Windows it shows the agents you start from Hostpocket. | Start claude on the computer, then open Board on the phone. | Mac, Windows |
| **Answer from the phone** | Approve, deny or type a reply without going back to the desk. | Claude asks to run a test. Tap Approve. | Mac, Windows |
| **Continue a session** | Share a Claude Code session between the computer and the phone, and type from either. | Open a session on the board and tap Continue on phone. | Mac |
| **Real terminal** | A shell on your computer with the keys a phone lacks: Esc, Ctrl, arrows, Tab. | Tap ctrl, then c, to stop a program. | Mac, Windows |
| **Copy, paste and text size** | Press and hold a word to copy it. Make the text bigger or smaller. | Hold an error message, drag to select it, tap Copy. | Mac, Windows |
| **Send a photo or file** | It lands in a Hostpocket folder in your home folder and its path is typed at the prompt. Up to 50 MB each. | Take a screenshot of a bug, tap the paperclip, and ask the agent to fix it. | Mac, Windows |
| **Usage** | How much of your Claude Code and Codex limits you have used, and when they reset. | Check it before starting a long task. | Mac |
| **Open status protocol** | Programs that report their status with OSC 7501 show up on the board too. | Works with anything that already reports to Herdr. | Mac, Windows |

## Told when it matters

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **An agent needs you** | Your phone says which agent is waiting. One tap takes you to it. | Leave the board and let an agent ask a question. | Mac, Windows |
| **Computer alerts** | CPU, memory, heat and battery, at the levels you choose. Windows reports its battery only. | Open Monitor, tap the bell, set memory to 80%. | Mac, Windows |
| **Alerts from your own scripts** | One command sends a message to your phone. | `npm run build && hostpocket notify "build done"` | Mac |

Alerts arrive while the phone is connected. A locked iPhone pauses web apps, so it may stay quiet until you open Hostpocket again.

## Apps and controls

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Dock** | Stand the phone beside the keyboard: every app is one tap away. | Turn the phone sideways and tap an app. It comes to the front. | Mac, Windows |
| **Open windows** | Live previews of every open window. Tap one and exactly that window comes forward. | Find the right browser window among ten. | Mac |
| **Controls** | Volume, media, brightness, Wi-Fi, VPN, lock, sleep, screenshot, and websites you open often. | Pause the music from the sofa. | Mac, Windows |
| **Keep awake** | Keeps the Mac working, with the lid closed too. | Start a long build, turn it on and close the lid. | Mac |

## Looking after the computer

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Monitor** | What is using the processor and memory right now. Quit the culprit from the phone. More detail on a Mac. | Fans loud? Open Monitor and stop the top process. | Mac, Windows |
| **Relief** | Free up memory and clean caches when the Mac slows down. | Tap Free memory and watch the number change. | Mac |

## Your servers

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **SSH servers** | Terminal, files, logs, Docker, services, processes and disk use for each server, in one window. | Open the app on your computer and choose Servers. | Mac, Windows, Linux |
| **Move from Termius** | Bring your hosts and keys over in one go. | Servers, then Import. | Mac, Windows, Linux |
| **Deploy and tunnel** | Ship with git and PM2 or a zip, and forward ports over SSH. | Open a server, then Deploy. | Mac, Windows, Linux |

## Connecting

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Pair with the camera** | Point the phone's own camera at the code on the computer. No app store. | On the computer, click the QR button. | Mac, Windows |
| **Several computers** | Saved computers are one tap away, each with its own server and password. | Tap a name on the connect screen to switch. | Mac, Windows |
| **Comes back by itself** | Change from Wi-Fi to mobile data and it reconnects. If the computer is off, it says so in seconds. | Turn Wi-Fi off while connected. | Mac, Windows |
| **Start at login** | Hostpocket opens when you log in, so the computer can always be reached. | Turn it on in the computer app. | Mac, Windows |
| **Updates itself** | The computer app updates on its own. The web app is always current. | Nothing to do. | Mac, Windows |

## Private by design

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Straight between your devices** | Screen, keys, files and terminal are encrypted end to end. Our server only introduces the two devices. | Read how on the How it works page. | Mac, Windows |
| **You approve each device** | A new phone needs your password and a yes on the computer. The password never goes to a server. | In the computer app, open Trusted devices and revoke an old phone. | Mac, Windows |
| **Run your own server** | The small server that introduces devices is open source. Use yours if you prefer. | Connect screen, Server settings. | Mac, Windows |
| **Turn counting off** | We count anonymous use, such as which features get opened. Never content. You can turn it off. | Usage, then Share anonymous usage stats. | Mac, Windows |
