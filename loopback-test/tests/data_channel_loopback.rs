//! Phase 0 gate: two WebRTC peers discover each other through the blind
//! signaling server, negotiate a real ICE/DTLS/SCTP session, open a data
//! channel, and echo a message.
//!
//! The "host" peer answers and echoes whatever arrives on the channel.
//! The "remote" peer offers, sends a ping, and asserts the echo round-trips.
//! No STUN/TURN needed: both peers are on localhost, host candidates suffice.

use std::sync::Arc;
use std::time::Duration;

use anyhow::{Context, Result};
use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::Message;
use webrtc::api::APIBuilder;
use webrtc::data_channel::data_channel_message::DataChannelMessage;
use webrtc::data_channel::RTCDataChannel;
use webrtc::ice_transport::ice_candidate::RTCIceCandidateInit;
use webrtc::peer_connection::configuration::RTCConfiguration;
use webrtc::peer_connection::sdp::session_description::RTCSessionDescription;
use webrtc::peer_connection::RTCPeerConnection;

const ROOM: &str = "LOOPBACK-TEST-ROOM";
const ECHO_PAYLOAD: &str = "ping from tether remote";

/// Thin client for the signaling server's JSON protocol.
struct SignalClient {
    tx: mpsc::UnboundedSender<String>,
    rx: mpsc::UnboundedReceiver<Value>,
}

impl SignalClient {
    async fn connect(addr: std::net::SocketAddr, room: &str, role: &str) -> Result<Self> {
        let (ws, _) = tokio_tungstenite::connect_async(format!("ws://{addr}/ws"))
            .await
            .context("ws connect")?;
        let (mut ws_tx, mut ws_rx) = ws.split();
        let (out_tx, mut out_rx) = mpsc::unbounded_channel::<String>();
        let (in_tx, in_rx) = mpsc::unbounded_channel::<Value>();

        tokio::spawn(async move {
            while let Some(text) = out_rx.recv().await {
                if ws_tx.send(Message::Text(text.into())).await.is_err() {
                    break;
                }
            }
        });
        tokio::spawn(async move {
            while let Some(Ok(msg)) = ws_rx.next().await {
                if let Message::Text(t) = msg {
                    if let Ok(v) = serde_json::from_str::<Value>(&t) {
                        if in_tx.send(v).is_err() {
                            break;
                        }
                    }
                }
            }
        });

        let client = Self { tx: out_tx, rx: in_rx };
        client.send_raw(json!({"type": "join", "room": room, "role": role}));
        Ok(client)
    }

    fn send_raw(&self, v: Value) {
        let _ = self.tx.send(v.to_string());
    }

    fn send_signal(&self, payload: Value) {
        self.send_raw(json!({"type": "signal", "payload": payload}));
    }

    async fn next(&mut self) -> Result<Value> {
        tokio::time::timeout(Duration::from_secs(10), self.rx.recv())
            .await
            .context("timed out waiting for signaling message")?
            .context("signaling stream closed")
    }
}

async fn new_peer() -> Result<Arc<RTCPeerConnection>> {
    // Localhost loopback: no ICE servers required, host candidates connect.
    let api = APIBuilder::new().build();
    let pc = api
        .new_peer_connection(RTCConfiguration::default())
        .await
        .context("create peer connection")?;
    Ok(Arc::new(pc))
}

/// Wire pc's trickle ICE to the signaling channel.
fn forward_ice(pc: &Arc<RTCPeerConnection>, tx: mpsc::UnboundedSender<String>) {
    pc.on_ice_candidate(Box::new(move |candidate| {
        let tx = tx.clone();
        Box::pin(async move {
            if let Some(c) = candidate {
                if let Ok(init) = c.to_json() {
                    let msg = json!({
                        "type": "signal",
                        "payload": {"kind": "ice", "candidate": init.candidate,
                                     "sdpMid": init.sdp_mid, "sdpMLineIndex": init.sdp_mline_index}
                    });
                    let _ = tx.send(msg.to_string());
                }
            }
        })
    }));
}

fn ice_init_from_payload(p: &Value) -> RTCIceCandidateInit {
    RTCIceCandidateInit {
        candidate: p["candidate"].as_str().unwrap_or_default().to_string(),
        sdp_mid: p["sdpMid"].as_str().map(str::to_string),
        sdp_mline_index: p["sdpMLineIndex"].as_u64().map(|v| v as u16),
        username_fragment: None,
    }
}

/// Host: waits for an offer, answers, echoes everything on the data channel.
async fn run_host(addr: std::net::SocketAddr) -> Result<()> {
    let mut signal = SignalClient::connect(addr, ROOM, "host").await?;
    let pc = new_peer().await?;
    forward_ice(&pc, signal.tx.clone());

    // Echo whatever arrives on any incoming data channel.
    pc.on_data_channel(Box::new(move |dc: Arc<RTCDataChannel>| {
        Box::pin(async move {
            let dc2 = Arc::clone(&dc);
            dc.on_message(Box::new(move |msg: DataChannelMessage| {
                let dc3 = Arc::clone(&dc2);
                Box::pin(async move {
                    let text = String::from_utf8_lossy(&msg.data).to_string();
                    let _ = dc3.send_text(format!("echo:{text}")).await;
                })
            }));
        })
    }));

    loop {
        let msg = signal.next().await?;
        match msg["type"].as_str() {
            Some("signal") => {
                let p = &msg["payload"];
                match p["kind"].as_str() {
                    Some("offer") => {
                        let sdp = p["sdp"].as_str().context("offer sdp")?;
                        pc.set_remote_description(RTCSessionDescription::offer(sdp.to_string())?)
                            .await?;
                        let answer = pc.create_answer(None).await?;
                        pc.set_local_description(answer.clone()).await?;
                        signal.send_signal(json!({"kind": "answer", "sdp": answer.sdp}));
                    }
                    Some("ice") => {
                        pc.add_ice_candidate(ice_init_from_payload(p)).await?;
                    }
                    Some("done") => return Ok(()),
                    _ => {}
                }
            }
            Some("peer-left") => return Ok(()),
            _ => {}
        }
    }
}

/// Remote: offers, opens the "echo" channel, sends a ping, verifies the echo.
async fn run_remote(addr: std::net::SocketAddr) -> Result<String> {
    let mut signal = SignalClient::connect(addr, ROOM, "remote").await?;

    // Wait until the host is actually in the room before offering.
    loop {
        let msg = signal.next().await?;
        match msg["type"].as_str() {
            Some("joined") if msg["peers"].as_u64() == Some(1) => break,
            Some("peer-joined") => break,
            Some("joined") => continue, // room was empty; wait for peer-joined
            _ => continue,
        }
    }

    let pc = new_peer().await?;
    forward_ice(&pc, signal.tx.clone());

    let dc = pc.create_data_channel("echo", None).await?;
    let (echo_tx, mut echo_rx) = mpsc::unbounded_channel::<String>();
    dc.on_message(Box::new(move |msg: DataChannelMessage| {
        let echo_tx = echo_tx.clone();
        Box::pin(async move {
            let _ = echo_tx.send(String::from_utf8_lossy(&msg.data).to_string());
        })
    }));
    let dc_open = Arc::clone(&dc);
    let (open_tx, mut open_rx) = mpsc::unbounded_channel::<()>();
    dc.on_open(Box::new(move || {
        let open_tx = open_tx.clone();
        let dc = Arc::clone(&dc_open);
        Box::pin(async move {
            let _ = dc.send_text(ECHO_PAYLOAD.to_string()).await;
            let _ = open_tx.send(());
        })
    }));

    let offer = pc.create_offer(None).await?;
    pc.set_local_description(offer.clone()).await?;
    signal.send_signal(json!({"kind": "offer", "sdp": offer.sdp}));

    // Pump signaling until the echo arrives.
    let echo = loop {
        tokio::select! {
            msg = signal.next() => {
                let msg = msg?;
                if msg["type"] == "signal" {
                    let p = &msg["payload"];
                    match p["kind"].as_str() {
                        Some("answer") => {
                            let sdp = p["sdp"].as_str().context("answer sdp")?;
                            pc.set_remote_description(
                                RTCSessionDescription::answer(sdp.to_string())?,
                            ).await?;
                        }
                        Some("ice") => {
                            pc.add_ice_candidate(ice_init_from_payload(p)).await?;
                        }
                        _ => {}
                    }
                }
            }
            Some(echo) = echo_rx.recv() => break echo,
        }
    };

    // Drain the open notification (avoids unused warnings; also proves on_open ran).
    let _ = open_rx.try_recv();
    signal.send_signal(json!({"kind": "done"}));
    Ok(echo)
}

#[tokio::test]
async fn data_channel_echo_through_signaling_server() -> Result<()> {
    let (addr, _server) = tether_signaling::serve(([127, 0, 0, 1], 0).into())
        .await
        .context("start signaling server")?;

    let host = tokio::spawn(run_host(addr));
    // Give the host a beat to join the room first.
    tokio::time::sleep(Duration::from_millis(100)).await;
    let remote = tokio::spawn(run_remote(addr));

    let echo = tokio::time::timeout(Duration::from_secs(30), remote)
        .await
        .context("loopback timed out")??
        .context("remote failed")?;
    assert_eq!(echo, format!("echo:{ECHO_PAYLOAD}"));

    host.abort(); // host loop may still be waiting; test is done
    Ok(())
}
