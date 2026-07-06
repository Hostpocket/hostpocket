# /learn — interactive 3D "How Tether works" page

Date: 2026-07-06. Approved by owner in chat.

## Purpose
Public-friendly, analogy-first explainer of Tether's end-to-end flow, in the
landing page's visual language. Hidden: no nav link; reachable only at /learn.

## Placement & build
- Same repo (web/), separate Vite entry `learn.html` → own bundle; landing
  bundle untouched. Vercel `cleanUrls: true` serves it at /learn.
- Reuses: R3F/three (Scene infra), GSAP ScrollTrigger (lib/scroll), design
  tokens (sections.css variables), existing 3D models (Phone, Laptop, Thread).

## Structure — scroll journey, 8 beats
1. Cast: phone + laptop + tiny server. 
2. Problem: NAT maze — devices can't find each other.
3. Matchmaker: signaling relay passes address notes; room = Computer ID;
   never sees content (2MB Rust binary on AWS, WebSocket).
4. Secret handshake: password never travels; both sides run argon2id and
   compare proofs.
5. Tunnel: direct DTLS-encrypted WebRTC link; server fades from scene;
   packets fly phone↔laptop.
6. Stream: hardware-compressed frames 60/s adapt to bandwidth; touches ride
   a lossy low-latency lane back.
7. Tech wall: Flutter, Rust, WebRTC, AWS+Apache, React/three.js one-liners.
8. Playground: free orbit; click actor → role card + replay of its animation.

## Non-goals
Engineer-depth wire formats; mobile-perfect playground physics; SEO.

## Testing
`npm run build` clean; manual scroll-through in browser; deploy check 200.
