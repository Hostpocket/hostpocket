# Study: NVIDIA NOCA (Open Computer Agent) — should Hostpocket do this?

Source: github.com/NVIDIA/NOCA (Apache-2.0, research toolkit, ~15k stars).

## What it is
- An AI agent (Python, Pydantic AI) that runs inside a Docker sandbox and
  controls a *separate* target machine: a fresh Ubuntu VM (Multipass) or an
  existing machine over SSH. Many VMs can run tasks in parallel; you watch
  each through noVNC.
- Needs an AI model endpoint (NVIDIA API / any OpenAI-compatible) for planner
  and executor. Needs Docker + Multipass on the host. Research grade.

## Why it's fast/parallel
- The agent and the desktop it drives sit close together (no browser agent
  clicking a web form per step).
- Each task gets its own desktop, so it never fights the human for the
  mouse and keyboard.

## Fit for Hostpocket
- Owner's rules: no AI inside Hostpocket, free, lightweight, safe.
- NOCA's core needs a model (cost) and Docker + VMs (GBs of disk, RAM). Its
  VM has none of your logins/history, so tasks like "find my dashboard link
  and send it on Google Chat" can't run there.
- Verdict: don't copy NOCA. Take the two ideas that fit:
  1. Close-to-the-desktop execution without AI: done — `do` plans and
     recipes run on the computer (0.26.7).
  2. Not fighting the human: next — "background actions" through
     Accessibility (press buttons, set field text, pick menu items in a
     window without moving the pointer or stealing focus), so an agent works
     while you keep using the Mac. Falls back to the real mouse only when an
     app doesn't support it.
- Optional later, opt-in: a separate "agent desktop" (macOS VM via Apple's
  free Virtualization framework, or a Linux VM) for risky or long jobs,
  streamed in Hostpocket like any other computer. Costs ~20–40 GB disk and
  4–8 GB RAM while running; Apple allows 2 macOS VMs per Mac.

## Live test of 0.26.7 (30 Dec)
- 6-step TextEdit plan: one call, 8 s including connecting.
- find → open history result → read exact address → close tab: one call,
  8.6 s. Old way: ~10 Muse turns, several minutes.
- Bugs found and fixed: same-named links needed `#2`; find read Chrome's
  history before it loaded. Open: `windows` missed a TextEdit window.
