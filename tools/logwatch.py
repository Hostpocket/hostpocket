#!/opt/homebrew/bin/python3
"""Listen to a Tether device's -LOGS signaling room and print host events."""
import asyncio, json, sys, datetime
import websockets

URL = "wss://52-66-24-29.sslip.io/tether/ws"
DEVICE = sys.argv[1] if len(sys.argv) > 1 else "THR-957T-NVC6"
ROOM = f"{DEVICE}-LOGS"

async def main():
    print(f"listening on {ROOM} …", flush=True)
    async with websockets.connect(URL, ping_interval=20) as ws:
        await ws.send(json.dumps({"type": "join", "room": ROOM, "role": "remote"}))
        async for raw in ws:
            try:
                m = json.loads(raw)
            except Exception:
                continue
            if m.get("type") == "signal":
                p = m.get("payload", {})
                tag = p.get("tag", "?")
                msg = p.get("msg", "")
                ts = p.get("ts", "")[11:23]
                print(f"{ts} [{tag}] {msg}", flush=True)
            elif m.get("type") in ("peer-joined", "peer-left", "error"):
                print(f"-- {m.get('type')}: {m.get('reason','')}", flush=True)

if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
