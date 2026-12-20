//! Tether signaling server library.
//!
//! A *blind* relay: peers join a room (keyed by host device ID or pairing
//! short code) and exchange opaque signaling payloads (SDP offers/answers,
//! ICE candidates). The server never inspects payloads beyond the envelope
//! and holds no state other than which sockets are currently in which room.
//!
//! Wire protocol (JSON over WebSocket text frames):
//!   client -> server:
//!     {"type":"join","room":"<room-id>","role":"host"|"remote"}
//!     {"type":"signal","payload":<opaque json>}         # relayed to the other peer(s)
//!     {"type":"leave"}
//!   server -> client:
//!     {"type":"joined","room":"<room-id>","peers":<n>}  # ack, n = peers already present
//!     {"type":"peer-joined","role":"host"|"remote"}
//!     {"type":"signal","payload":<opaque json>}
//!     {"type":"peer-left"}
//!     {"type":"error","message":"..."}

use std::net::SocketAddr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use axum::{
    extract::ws::{Message, WebSocket, WebSocketUpgrade},
    extract::State,
    response::IntoResponse,
    routing::{any, get},
    Router,
};
use dashmap::DashMap;
use futures_util::{sink::SinkExt, stream::StreamExt};
use serde::{Deserialize, Serialize};
use tokio::sync::{mpsc, Notify};
use tracing::{info, warn};

/// Max inbound frame size. SDP + ICE payloads are small; anything bigger is abuse.
const MAX_FRAME_BYTES: usize = 64 * 1024;
/// Simple per-connection rate limit: max messages per rolling window.
const RATE_LIMIT_MSGS: u32 = 120;
const RATE_LIMIT_WINDOW: Duration = Duration::from_secs(10);
/// Max peers per room (one host + one remote is the normal case; allow a spare).
const MAX_PEERS_PER_ROOM: usize = 6;
/// When a room is full, a remote that joined this long ago and never sent
/// anything makes way. Otherwise a few silent sockets could keep the owner out.
const IDLE_GRACE: Duration = Duration::from_secs(5);

#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "kebab-case")]
enum ClientMsg {
    Join { room: String, role: PeerRole },
    Signal { payload: serde_json::Value },
    Leave,
}

#[derive(Debug, Serialize)]
#[serde(tag = "type", rename_all = "kebab-case")]
enum ServerMsg<'a> {
    Joined { room: &'a str, peers: usize },
    PeerJoined { role: PeerRole },
    Signal { payload: serde_json::Value },
    PeerLeft,
    Error { message: &'a str },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
enum PeerRole {
    Host,
    Remote,
}

struct Peer {
    id: u64,
    role: PeerRole,
    tx: mpsc::UnboundedSender<String>,
    joined: Instant,
    /// Has sent at least one signal.
    spoke: bool,
    /// Tells its socket to close.
    leave: Arc<Notify>,
}

#[derive(Default)]
struct AppState {
    rooms: DashMap<String, Vec<Peer>>,
    next_peer_id: AtomicU64,
}

/// Build the axum router for the signaling server.
pub fn router() -> Router {
    let state = Arc::new(AppState::default());
    Router::new()
        .route("/", get(|| async { "tether-signaling ok" }))
        .route("/healthz", get(|| async { "ok" }))
        .route("/ws", any(ws_handler))
        .with_state(state)
}

/// Bind to `addr` and serve until the process exits.
/// Returns the actually-bound address (useful with port 0 in tests).
pub async fn serve(addr: SocketAddr) -> anyhow::Result<(SocketAddr, tokio::task::JoinHandle<()>)> {
    let listener = tokio::net::TcpListener::bind(addr).await?;
    let local = listener.local_addr()?;
    info!("tether-signaling listening on {local}");
    let handle = tokio::spawn(async move {
        if let Err(e) = axum::serve(listener, router()).await {
            warn!("signaling server exited: {e}");
        }
    });
    Ok((local, handle))
}

async fn ws_handler(
    ws: WebSocketUpgrade,
    State(state): State<Arc<AppState>>,
) -> impl IntoResponse {
    ws.max_message_size(MAX_FRAME_BYTES)
        .on_upgrade(move |socket| handle_socket(socket, state))
}

async fn handle_socket(socket: WebSocket, state: Arc<AppState>) {
    let peer_id = state.next_peer_id.fetch_add(1, Ordering::Relaxed);
    let (mut ws_tx, mut ws_rx) = socket.split();
    let (tx, mut rx) = mpsc::unbounded_channel::<String>();

    // Writer task: everything destined for this socket funnels through `tx`.
    let writer = tokio::spawn(async move {
        while let Some(text) = rx.recv().await {
            if ws_tx.send(Message::Text(text.into())).await.is_err() {
                break;
            }
        }
    });

    let mut joined_room: Option<String> = None;
    let mut window_start = Instant::now();
    let mut window_count: u32 = 0;

    let leave = Arc::new(Notify::new());

    loop {
        let msg = tokio::select! {
            m = ws_rx.next() => match m { Some(Ok(m)) => m, _ => break },
            _ = leave.notified() => break,
        };
        let text = match msg {
            Message::Text(t) => t,
            Message::Close(_) => break,
            _ => continue,
        };

        // Rate limiting.
        if window_start.elapsed() > RATE_LIMIT_WINDOW {
            window_start = Instant::now();
            window_count = 0;
        }
        window_count += 1;
        if window_count > RATE_LIMIT_MSGS {
            warn!(peer_id, "rate limit exceeded, closing");
            send_to(&tx, &ServerMsg::Error { message: "rate limit exceeded" });
            break;
        }

        let parsed: Result<ClientMsg, _> = serde_json::from_str(&text);
        match parsed {
            Ok(ClientMsg::Join { room, role }) => {
                if joined_room.is_some() {
                    send_to(&tx, &ServerMsg::Error { message: "already joined a room" });
                    continue;
                }
                if room.is_empty() || room.len() > 128 {
                    send_to(&tx, &ServerMsg::Error { message: "invalid room id" });
                    continue;
                }
                let mut entry = state.rooms.entry(room.clone()).or_default();
                if entry.len() >= MAX_PEERS_PER_ROOM {
                    let idle = entry.iter().position(|p| {
                        matches!(p.role, PeerRole::Remote) && !p.spoke && p.joined.elapsed() > IDLE_GRACE
                    });
                    if let Some(i) = idle {
                        let gone = entry.remove(i);
                        send_to(&gone.tx, &ServerMsg::Error { message: "idle" });
                        gone.leave.notify_one();
                    }
                }
                if entry.len() >= MAX_PEERS_PER_ROOM {
                    send_to(&tx, &ServerMsg::Error { message: "room full" });
                    continue;
                }
                let existing = entry.len();
                // Tell peers already in the room that someone arrived.
                for p in entry.iter() {
                    send_to(&p.tx, &ServerMsg::PeerJoined { role });
                }
                entry.push(Peer {
                    id: peer_id,
                    role,
                    tx: tx.clone(),
                    joined: Instant::now(),
                    spoke: false,
                    leave: leave.clone(),
                });
                drop(entry);
                joined_room = Some(room.clone());
                send_to(&tx, &ServerMsg::Joined { room: &room, peers: existing });
                info!(peer_id, room, ?role, "peer joined");
            }
            Ok(ClientMsg::Signal { payload }) => {
                let Some(room) = &joined_room else {
                    send_to(&tx, &ServerMsg::Error { message: "join a room first" });
                    continue;
                };
                if let Some(mut entry) = state.rooms.get_mut(room) {
                    if let Some(me) = entry.iter_mut().find(|p| p.id == peer_id) {
                        me.spoke = true;
                    }
                    for p in entry.iter().filter(|p| p.id != peer_id) {
                        send_to(&p.tx, &ServerMsg::Signal { payload: payload.clone() });
                    }
                }
            }
            Ok(ClientMsg::Leave) => break,
            Err(_) => {
                send_to(&tx, &ServerMsg::Error { message: "malformed message" });
            }
        }
    }

    // Cleanup: remove from room, notify the remaining peer, drop empty rooms.
    if let Some(room) = joined_room {
        if let Some(mut entry) = state.rooms.get_mut(&room) {
            entry.retain(|p| p.id != peer_id);
            for p in entry.iter() {
                send_to(&p.tx, &ServerMsg::PeerLeft);
            }
            let empty = entry.is_empty();
            drop(entry);
            if empty {
                state.rooms.remove_if(&room, |_, v| v.is_empty());
            }
        }
        info!(peer_id, room, "peer left");
    }
    writer.abort();
}

fn send_to(tx: &mpsc::UnboundedSender<String>, msg: &ServerMsg) {
    if let Ok(json) = serde_json::to_string(msg) {
        let _ = tx.send(json);
    }
}
