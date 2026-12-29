//! Public API exposed to Flutter via flutter_rust_bridge.
//!
//! Host-side input injection. Coordinates arrive normalized to [0,1] against
//! the captured display; the shim maps them to absolute pixels for the target
//! display rectangle (multi-monitor + DPI handled by the caller passing the
//! display's bounds).

use flutter_rust_bridge::frb;

/// Phase 0 bridge smoke test.
#[frb(sync)]
pub fn hello_from_rust() -> String {
    format!(
        "hello from Rust (tether-core v{}, {} {})",
        env!("CARGO_PKG_VERSION"),
        std::env::consts::OS,
        std::env::consts::ARCH,
    )
}

/// True when this build can inject input (macOS / Windows hosts).
#[frb(sync)]
pub fn input_supported() -> bool {
    cfg!(any(target_os = "macos", target_os = "windows"))
}

/// Move the pointer. `nx`/`ny` are normalized [0,1]; the display rect
/// (`dx`,`dy`,`dw`,`dh`, in *logical* screen coordinates) selects the monitor.
pub fn inject_pointer_move(nx: f64, ny: f64, dx: i32, dy: i32, dw: i32, dh: i32) -> Result<(), String> {
    imp::pointer_move(nx, ny, dx, dy, dw, dh)
}

/// Press/release a mouse button at a position. button: 0 left, 1 middle, 2 right.
pub fn inject_pointer_button(
    nx: f64, ny: f64, dx: i32, dy: i32, dw: i32, dh: i32,
    button: u8, down: bool,
) -> Result<(), String> {
    imp::pointer_button(nx, ny, dx, dy, dw, dh, button, down)
}

/// Full click (down+up) at a position.
///
/// Move and press are separated by short settle delays: posted back-to-back,
/// the WindowServer delivers the click before it re-targets the new cursor
/// position — observed on hardware as "first tap only places the cursor,
/// second tap actually clicks".
pub fn inject_tap(nx: f64, ny: f64, dx: i32, dy: i32, dw: i32, dh: i32, button: u8) -> Result<(), String> {
    imp::tap(nx, ny, dx, dy, dw, dh, button)
}

/// Scroll by lines (positive dy scrolls down).
pub fn inject_scroll(dx: f64, dy: f64) -> Result<(), String> {
    imp::scroll(dx, dy)
}

/// Type literal text (soft-keyboard input).
pub fn inject_text(text: String) -> Result<(), String> {
    imp::text(&text)
}

/// Press/release a named key (protocol PortableKey names or single chars),
/// with modifiers among "ctrl" | "alt" | "shift" | "meta".
pub fn inject_key(key: String, modifiers: Vec<String>, down: bool) -> Result<(), String> {
    imp::key(&key, &modifiers, down)
}

// ---------------------------------------------------------------------------
// Platform implementations
// ---------------------------------------------------------------------------

#[cfg(any(target_os = "macos", target_os = "windows"))]
#[frb(ignore)]
mod imp {
    use enigo::{
        Axis, Button, Coordinate, Direction, Enigo, Key, Keyboard, Mouse, Settings,
    };
    use std::sync::Mutex;

    // enigo::Enigo is not Sync; a single injector behind a mutex is plenty —
    // input events arrive one at a time off the data channel.
    static ENIGO: Mutex<Option<Enigo>> = Mutex::new(None);

    fn with_enigo<R>(f: impl FnOnce(&mut Enigo) -> Result<R, String>) -> Result<R, String> {
        let mut guard = ENIGO.lock().map_err(|e| e.to_string())?;
        if guard.is_none() {
            *guard = Some(Enigo::new(&Settings::default()).map_err(|e| e.to_string())?);
        }
        f(guard.as_mut().unwrap())
    }

    fn to_abs(n: f64, offset: i32, size: i32) -> i32 {
        offset + (n.clamp(0.0, 1.0) * size as f64).round() as i32
    }

    fn button_of(b: u8) -> Button {
        match b {
            1 => Button::Middle,
            2 => Button::Right,
            _ => Button::Left,
        }
    }

    pub fn pointer_move(nx: f64, ny: f64, dx: i32, dy: i32, dw: i32, dh: i32) -> Result<(), String> {
        with_enigo(|e| {
            e.move_mouse(to_abs(nx, dx, dw), to_abs(ny, dy, dh), Coordinate::Abs)
                .map_err(|e| e.to_string())
        })
    }

    pub fn pointer_button(
        nx: f64, ny: f64, dx: i32, dy: i32, dw: i32, dh: i32,
        button: u8, down: bool,
    ) -> Result<(), String> {
        with_enigo(|e| {
            e.move_mouse(to_abs(nx, dx, dw), to_abs(ny, dy, dh), Coordinate::Abs)
                .map_err(|e| e.to_string())?;
            // Let the WindowServer re-target before the button event lands.
            std::thread::sleep(std::time::Duration::from_millis(15));
            let dir = if down { Direction::Press } else { Direction::Release };
            e.button(button_of(button), dir).map_err(|e| e.to_string())
        })
    }

    /// Move + settle + click. See `inject_tap` for why the delays exist.
    pub fn tap(nx: f64, ny: f64, dx: i32, dy: i32, dw: i32, dh: i32, button: u8) -> Result<(), String> {
        with_enigo(|e| {
            e.move_mouse(to_abs(nx, dx, dw), to_abs(ny, dy, dh), Coordinate::Abs)
                .map_err(|e| e.to_string())?;
            std::thread::sleep(std::time::Duration::from_millis(20));
            e.button(button_of(button), Direction::Press).map_err(|e| e.to_string())?;
            std::thread::sleep(std::time::Duration::from_millis(12));
            e.button(button_of(button), Direction::Release).map_err(|e| e.to_string())
        })
    }

    pub fn scroll(dx: f64, dy: f64) -> Result<(), String> {
        // macOS: pixel-precise scroll via CGEvent. enigo's line-based scroll
        // rounds small deltas to 0 (dead zone) and larger ones to whole
        // wheel notches (overshoot) — the "scroll a little = nothing, a bit
        // more = jumps" feel. Pixel units are 1:1 and trackpad-smooth.
        #[cfg(target_os = "macos")]
        {
            use core_graphics::event::{CGEvent, CGEventTapLocation, ScrollEventUnit};
            use core_graphics::event_source::{CGEventSource, CGEventSourceStateID};
            // dy>0 scrolls content down. CGEvent wheel1 positive scrolls UP,
            // so negate to match our convention (and dx on wheel2).
            let src = CGEventSource::new(CGEventSourceStateID::HIDSystemState)
                .map_err(|_| "cg source".to_string())?;
            let ev = CGEvent::new_scroll_event(
                src,
                ScrollEventUnit::PIXEL,
                2,
                (-dy).round() as i32,
                (-dx).round() as i32,
                0,
            )
            .map_err(|_| "cg scroll".to_string())?;
            ev.post(CGEventTapLocation::HID);
            return Ok(());
        }
        #[cfg(not(target_os = "macos"))]
        with_enigo(|e| {
            if dy.abs() >= 0.5 {
                e.scroll(dy.round() as i32, Axis::Vertical).map_err(|e| e.to_string())?;
            }
            if dx.abs() >= 0.5 {
                e.scroll(dx.round() as i32, Axis::Horizontal).map_err(|e| e.to_string())?;
            }
            Ok(())
        })
    }

    pub fn text(s: &str) -> Result<(), String> {
        with_enigo(|e| e.text(s).map_err(|e| e.to_string()))
    }

    pub fn key(name: &str, modifiers: &[String], down: bool) -> Result<(), String> {
        with_enigo(|e| {
            let mut mods: Vec<Key> = modifiers.iter().filter_map(|m| mod_of(m)).collect();
            // macOS: a character key must not go through enigo's layout lookup.
            // It calls TSMGetInputSourceProperty, which macOS only allows on the
            // main thread; from this worker thread the app was killed (SIGTRAP)
            // when typing fast. Send the fixed key code instead.
            #[cfg(target_os = "macos")]
            let key = match mac_keycode(name) {
                Some((code, shifted)) => {
                    if shifted && !mods.contains(&Key::Shift) {
                        mods.push(Key::Shift);
                    }
                    Key::Other(code)
                }
                None if name.chars().count() == 1 => {
                    // Not on a US key: type it as text (no modifiers make
                    // sense for it), once, on the press.
                    if down {
                        e.text(name).map_err(|e| e.to_string())?;
                    }
                    return Ok(());
                }
                None => key_of(name)?,
            };
            #[cfg(not(target_os = "macos"))]
            let key = key_of(name)?;
            let dir = if down { Direction::Press } else { Direction::Release };
            if down {
                for m in &mods {
                    e.key(*m, Direction::Press).map_err(|e| e.to_string())?;
                }
            }
            e.key(key, dir).map_err(|e| e.to_string())?;
            if !down {
                for m in mods.iter().rev() {
                    e.key(*m, Direction::Release).map_err(|e| e.to_string())?;
                }
            }
            Ok(())
        })
    }

    /// US ANSI virtual key code for a single printable character, and
    /// whether Shift is needed for it.
    #[cfg(target_os = "macos")]
    fn mac_keycode(name: &str) -> Option<(u32, bool)> {
        let mut it = name.chars();
        let c = it.next()?;
        if it.next().is_some() {
            return None;
        }
        const BASE: &str = "asdfhgzxcv bqweryt123465=97-80]ou[ip lj'k;\\,/nm.  `";
        const SHIFT: &str = "ASDFHGZXCV BQWERYT!@#$^%+(&_*)}OU{IP LJ\"K:|<?NM>  ~";
        if let Some(i) = BASE.chars().position(|b| b == c && b != ' ') {
            return Some((i as u32, false));
        }
        if let Some(i) = SHIFT.chars().position(|b| b == c && b != ' ') {
            return Some((i as u32, true));
        }
        None
    }

    fn mod_of(m: &str) -> Option<Key> {
        match m {
            "ctrl" => Some(Key::Control),
            "alt" => Some(Key::Alt),
            "shift" => Some(Key::Shift),
            "meta" => Some(Key::Meta),
            _ => None,
        }
    }

    fn key_of(name: &str) -> Result<Key, String> {
        Ok(match name {
            "enter" => Key::Return,
            "escape" => Key::Escape,
            "backspace" => Key::Backspace,
            "delete" => Key::Delete,
            "tab" => Key::Tab,
            "space" => Key::Space,
            "up" => Key::UpArrow,
            "down" => Key::DownArrow,
            "left" => Key::LeftArrow,
            "right" => Key::RightArrow,
            "home" => Key::Home,
            "end" => Key::End,
            "pageup" => Key::PageUp,
            "pagedown" => Key::PageDown,
            // Media keys (system-wide: whatever player owns Now Playing).
            "playpause" => Key::MediaPlayPause,
            "medianext" => Key::MediaNextTrack,
            "mediaprev" => Key::MediaPrevTrack,
            single if single.chars().count() == 1 => {
                Key::Unicode(single.chars().next().unwrap())
            }
            other => return Err(format!("unknown key: {other}")),
        })
    }
}

#[cfg(not(any(target_os = "macos", target_os = "windows")))]
#[frb(ignore)]
mod imp {
    // Non-host platforms (iOS/Android/Linux dev containers): injection is a no-op error.
    pub fn pointer_move(_: f64, _: f64, _: i32, _: i32, _: i32, _: i32) -> Result<(), String> {
        Err("input injection unsupported on this platform".into())
    }
    pub fn pointer_button(_: f64, _: f64, _: i32, _: i32, _: i32, _: i32, _: u8, _: bool) -> Result<(), String> {
        Err("input injection unsupported on this platform".into())
    }
    pub fn tap(_: f64, _: f64, _: i32, _: i32, _: i32, _: i32, _: u8) -> Result<(), String> {
        Err("input injection unsupported on this platform".into())
    }
    pub fn scroll(_: f64, _: f64) -> Result<(), String> {
        Err("input injection unsupported on this platform".into())
    }
    pub fn text(_: &str) -> Result<(), String> {
        Err("input injection unsupported on this platform".into())
    }
    pub fn key(_: &str, _: &[String], _: bool) -> Result<(), String> {
        Err("input injection unsupported on this platform".into())
    }
}
