//! Public API exposed to Flutter via flutter_rust_bridge.
//!
//! Phase 0: prove the bridge works ("hello from Rust").
//! Phase 2 will add: `inject_pointer`, `inject_key`, `inject_scroll` (enigo).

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
