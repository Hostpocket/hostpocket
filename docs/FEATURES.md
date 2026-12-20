# What Hostpocket does

55 features. Generated from [`features.json`](features.json) by `web/scripts/pages.py`;
the same list is on <https://hostpocket.vercel.app/features> and in the app.

## Your screen, under your thumb

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Live screen you can touch** | See the computer live and use it like a touchscreen: tap, drag, scroll, pinch to zoom. | Pinch into a button that is too small to hit, then tap it. | Mac, Windows |
| **Finger, cursor or drag** | Touch directly, steer a cursor like a trackpad, or drag windows and text. | Small link? Switch to Cursor and nudge the pointer onto it. | Mac, Windows |
| **Full keyboard** | Type with the phone's keyboard, with a row for Cmd, Option, Esc and arrows. Zoom stays where you left it. | Open a search box on the computer, tap the keyboard button and type. | Mac, Windows |
| **Several monitors** | Switch between displays. It remembers the one you used last. | Tap the display button in the screen view. | Mac, Windows |
| **Swipe between desktops** | Swipe with three fingers to change desktop. Four fingers up shows every open window. | Swipe left with three fingers. | Mac, Windows |
| **Rotate and fill** | Turn the phone, or use the rotate button when the phone refuses to. | Tap rotate in the screen view. | Mac, Windows |
| **Picture quality** | Choose sharper text, smoother motion or the lowest delay. Automatic by default. | Reading code on a slow network? Pick Sharper text. | Mac, Windows |
| **Shared clipboard** | What you copy on the computer is ready to paste on the phone. The other way round, tap Paste above the keyboard. | Copy a link on the computer and paste it into a chat on the phone. | Mac, Windows |

## Coding agents and the terminal

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Agent board** | Your Claude Code sessions with their real names and state: working, waiting for you, or done. Codex and other agents show up too. Agents you launch from Hostpocket show the most. On Windows, only those appear. | Start claude on the computer, then open Board on the phone. | Mac, Windows |
| **Answer from the phone** | Approve, say no, or type a reply without going back to the desk. Sessions started in an ordinary terminal window can be answered on a Mac. | Claude asks to run a test. Tap Approve. | Mac, Windows |
| **Launch an agent** | Start Claude Code, Codex or any command on the computer. Stop or restart it later. | Tap Launch agent and type claude. | Mac, Windows |
| **Continue a session** | Share a Claude Code session between the computer and the phone, and type from either. Needs tmux. Tap Enable shared sessions on the board once. | Open a session on the board and tap Continue on phone. | Mac |
| **Real terminal** | A shell on your computer with the keys a phone lacks: Esc, Ctrl, arrows, Tab. | Tap ctrl, then c, to stop a program. | Mac, Windows |
| **Copy, paste and text size** | Press and hold a word to copy it. Make the text bigger or smaller. | Hold an error message, drag to select it, tap Copy. | Mac, Windows |
| **Send a photo or file** | It lands in a Hostpocket folder in your home folder and its path is typed at the prompt. Up to 50 MB each. | Take a screenshot of a bug, tap the paperclip, and ask the agent to fix it. | Mac, Windows |
| **Usage** | How much of your Claude Code limits you have used, and when they reset. Also how long you were connected, kept on the phone only. | Check it before starting a long task. | Mac |
| **Open status protocol** | Agents you launch from Hostpocket that report their status with OSC 7501 show exactly that state. | Anything that already reports to Herdr works here. | Mac, Windows |

## Let an AI agent work for you

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Invite an agent** | Give Muse, Claude, Codex or any other agent its own link to your computer. It can run commands, build your apps and follow long jobs. | AI agents, then Invite an agent. Paste the instructions into your chat with it. | Mac |
| **You decide what it may do** | Look only, ask me first, or work freely. Deleting, pushing, passwords and keys always need your yes. | Choose Ask me first and let it create a file. Your phone asks you. | Mac |
| **See and stop everything** | A list of every command it ran, and a Stop button that ends its access and whatever it started. | Tap Stop while a build is running. | Mac |
| **It can use your apps too** | With your yes it reads the window in front by name, presses Save or Send, types, and switches windows. It can also pass messages to a running Claude Code session. | Ask it: tell Claude Code in my shop project to fix the failing test. | Mac |

No AI is built into Hostpocket. The agent connects straight to your computer, encrypted, for as long as you allow. What it reads there goes to the company that runs it.

## Guide for AI agents

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Use the agent link when you have one** | The page behind the link is made for agents: a command box, named buttons and a JavaScript function, all as text. It is much faster and surer than the phone app, and every change can ask the owner. | Open the link the owner gave you, then run status. | Mac |
| **Only the phone app? Know your way** | Open it with ?a11y=1 at the end of the address. That is text mode: real fields, named buttons, a Command field and readable output in Terminal. Terminal runs commands, Board lists coding sessions and what waits for an answer, Dock opens apps, Screen shows the computer. | hostpocket-app.vercel.app/?a11y=1, then read the names before you press one. | Mac |
| **Commands first, screen last** | Branches, builds and files are one line in a terminal and many clicks on a screen. Use the screen only for things without a command. Without a direct connection it updates about once a second. | git switch release-2, then flutter build apk --release. | Mac |
| **On the screen, use Actions** | Open an app, switch window, send keys and paste text work without aiming at anything. Wait a second after each, then look. | Actions, Open an app, Visual Studio Code. | Mac |
| **Write to a coding session** | Open Board, choose the session by its title, write the message and send it. Then wait until it says it is done or asks something. Don’t send the same message twice. | Board, a session, then ask it for a short status. | Mac |
| **Approvals belong to the owner** | A card says what will happen if you choose yes. Allow only what the owner asked you to do in this task. For anything else, tell them the exact command and wait. | Read the whole command on the card before you choose. | Mac |
| **Ask before anything leaves the computer** | Before you send a message, share a link, publish or pay, show the owner the exact text and who gets it. Check that the right chat is open first. | Send this to Daisy on Google Chat: ‘Build is ready: …’? | Mac |

Windows programs (.exe) can only be built on a Windows computer. On a Mac, build the Mac, iPhone or Android app there, or use your project’s build service for Windows.

## Told when it matters

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **An agent needs you** | Your phone says which agent is waiting. One tap takes you to it. | Leave the board and let an agent ask a question. | Mac, Windows |
| **Computer alerts** | CPU, memory, heat and battery, at the levels you choose. Windows can't tell its heat. | Open Monitor, tap the bell, set memory to 80%. | Mac, Windows |
| **Alerts from your own scripts** | One command sends a message to your phone. The command comes with the one-line installer. | `npm run build && hostpocket notify "build done"` | Mac |

Alerts arrive while the phone is connected. A locked iPhone pauses web apps, so it may stay quiet until you open Hostpocket again.

## Apps and controls

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Dock** | Stand the phone beside the keyboard: every app is one tap away. | Turn the phone sideways and tap an app. It comes to the front. | Mac, Windows |
| **Open windows** | Live previews of every open window. Tap one and exactly that window comes forward. | Find the right browser window among ten. | Mac |
| **Switch apps from the screen** | Jump to any running app while you are looking at the screen. Quit the ones you don't need. | In the screen view, tap the apps button at the top. | Mac, Windows |
| **Controls** | Volume, media, brightness, Wi-Fi, VPN, lock, sleep and screenshots, plus websites and apps you open often. | Pause the music from the sofa. | Mac, Windows |
| **Keep awake** | Keeps the Mac working, with the lid closed too. | Start a long build, turn it on and close the lid. | Mac |
| **Record the screen** | Start and stop a recording from the phone. It is saved on the Mac's desktop. | Control, then Rec. | Mac |

## Looking after the computer

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Monitor** | What is using the processor and memory right now. Quit the culprit from the phone. More detail on a Mac. | Fans loud? Open Monitor and stop the top process. | Mac, Windows |
| **Relief** | Free up memory when the Mac slows down, and see the biggest users. | Tap Free memory and watch the number change. | Mac |

## Your servers

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **SSH servers** | Terminal, files, logs, Docker, services, processes, databases, Git and an editor for each server, in one window. | Open the app on your computer and choose Servers. | Mac, Windows, Linux |
| **Move from Termius** | Bring your Termius hosts and keys over. One tap on a Mac, one command to paste on Windows and Linux. | Servers, then Migrate. | Mac, Windows, Linux |
| **Deploy and tunnel** | Ship with git and PM2 or a zip, and forward ports over SSH. | Open a server, then Deploy. | Mac, Windows, Linux |
| **Keys, access and alerts** | A key vault in the system keychain, SSH access for your team across servers, alerts on limits, and a read-only mode with a log. | Servers, then Access. | Mac, Windows, Linux |

## Connecting

| Feature | What it does | Try it | Works on |
|---|---|---|---|
| **Pair with the camera** | Point the phone's own camera at the code on the computer. No app store. | On the computer, click the QR button. | Mac, Windows |
| **iPhone and iPad together** | Up to four phones, tablets and browsers stay connected to one computer at the same time. They share terminals and sessions, and each can look at its own monitor. | Connect the iPad while the iPhone is connected. | Mac, Windows |
| **Several computers** | Saved computers are one tap away, each with its own server and password. | Tap a name on the connect screen to switch. | Mac, Windows |
| **From computer to computer** | Control one computer from another, with its own mouse and keyboard. | In the computer app, Connect to another computer. | Mac, Windows |
| **Works on strict networks** | When an office, a mobile carrier or a cloud machine allows no direct connection, it goes through our server instead, encrypted so the server can't read it. Slower, and the screen updates about once a second. The screen as pictures works on a Mac. | Nothing to do. The dashboard says when it happens. | Mac, Windows |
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
