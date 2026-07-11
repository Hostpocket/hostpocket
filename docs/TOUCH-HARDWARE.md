# Touch-your-Mac — hardware sourcing & build path

Goal: an Intricuit-Magic-Screen-class product — transparent touch layer that
snaps over the MacBook display — where **Tether is the software half**
(touch → macOS input injection, already built and shipping).

## The architecture insight

A snap-on Mac touchscreen is two components:

1. **Digitizer hardware**: transparent PCAP (projected-capacitive) foil or
   glass + touch controller IC that outputs standard **USB-HID digitizer**
   events. Commodity — the kiosk/retail industry has sold this for a decade.
2. **Mac-side software**: macOS does NOT natively accept external HID touch
   digitizers as touch. Every product in this space ships a driver that
   reads the HID reports and synthesizes mouse/gesture events. The industry
   incumbent is UPDD (Touch-Base, commercial license per seat). **This layer
   is exactly Tether's InputSink/enigo path** — read coordinates, inject
   CGEvents, map gestures. We replace UPDD with ~200 lines: IOHIDManager
   callback → the injection code we already run in production.

So the moat isn't hardware (commodity) or the driver (we own it) — it's
fit/finish: optical clarity, magnet alignment, calibration UX, latency.

## Sourcing — prototype (1-5 units)

| What | Vendor | Notes |
|---|---|---|
| Transparent PCAP touch foil, 13"/14"/16" custom | **VisualPlanet** (touchfoil™, UK), **Displax** (Portugal, Skin Ultra) | The two premium foil makers; both sell samples/dev kits; foil laminates onto thin acrylic/glass |
| PCAP glass sensor + controller, standard sizes | **GreenTouch**, **Chariot**, dozens on Alibaba ("PCAP touch foil USB" / "capacitive touch overlay kit") | $40–120 for 13–16" incl. USB controller; quality varies, order 2-3 vendors |
| Touch controller ICs (if separating parts) | **EETI/eGalax** (industry default; USB-HID out of the box), **ILITEK** | eGalax controllers enumerate as standard HID digitizer — nothing custom to write on the MCU side |
| IR-frame alternative (no glass at all) | **Neonode zForce AIR modules** (the AirBar tech, sold as sensor modules via Digi-Key), generic "IR touch frame" Alibaba | Sits under the screen as a light bar instead of over it; thicker bezels, no overlay glass, cheaper |
| Magnets + frame | any CNC/3D-print shop; MagSafe-region magnet placement | MacBook lids tolerate thin magnet strips (Apple's own leather sleeve uses them); keep clear of the camera |
| Wireless (if cable-free matters) | ESP32-S3 (BLE HID) bridging the controller's I2C/USB | Intricuit itself is USB-C wired — wired is fine for v1, lower latency, no battery |

## Prototype recipe (weekend-scale)

1. Buy a 13.6" PCAP foil/glass kit with eGalax USB controller (~$80).
2. Stick to 1 mm acrylic cut to the display size; add magnet strips top
   corners + bottom edge.
3. Plug USB-C into the Mac: it enumerates as an HID digitizer immediately.
4. Mac side, two options:
   - Quick: trial of UPDD to prove the hardware.
   - Ours: small daemon in the Tether host app — IOHIDManager subscribe to
     GenericDesktop/Digitizer usage page, read X/Y/tip-switch reports, feed
     the exact same injection path InputSink uses (absolute move + button,
     the stylus contract we just shipped for iPad/Pencil).
5. Calibration: 4-point tap targets → affine transform (store per-display).
   We already own DPI/multi-display mapping host-side.

## What Tether already ships toward this (as of v0.4.x)

- Absolute-pointer touchscreen semantics (TOUCH mode + new stylus path:
  press = click at point, drag = real drag, barrel button = right-click).
- Sub-frame LAN input latency (unreliable/unordered channel).
- "Lowest latency" video tier for the mirror case.
- Fullscreen-app launch (one-tap single-app focus — kiosk feel).
- The full injection/gesture stack the overlay driver needs, in production.

## Reality checks

- Intricuit Magic Screen: $139, USB-C wired, CES 2026, Kickstarter pending —
  validates demand AND price ceiling.
- Optical quality is the hard part: cheap foils add haze/glare over a Retina
  panel. Premium foil (Displax/VisualPlanet) or ship as "matte paper-feel"
  positioning (what drawing-tablet overlays do).
- macOS gesture depth: our driver can map 1-finger fully; multi-finger
  gestures (pinch inside apps) need CGEvent gesture synthesis — private-ish
  APIs; UPDD manages it, so it's provably possible.
- Apple could Sherlock the category any year (touch Macs rumored forever).
