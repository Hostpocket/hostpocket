//! Tether native shim.
//!
//! Architecture (see docs/ARCHITECTURE-DECISION.md): the app is Flutter-first —
//! WebRTC transport, screen capture, hardware encoding, PTY, and crypto all live
//! in Dart/libwebrtc. This crate exists only for the pieces Dart cannot do:
//! host-side mouse/keyboard injection (Phase 2, via `enigo`).

mod api;
mod frb_generated;

pub use api::*;
