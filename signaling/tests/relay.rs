//! Integration test: two peers join the same room and the server blindly
//! relays opaque signal payloads between them.

use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use tokio_tungstenite::{connect_async, tungstenite::Message};

type Ws = tokio_tungstenite::WebSocketStream<
    tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
>;

async fn connect(addr: std::net::SocketAddr) -> Ws {
    let (ws, _) = connect_async(format!("ws://{addr}/ws")).await.expect("connect");
    ws
}

async fn send(ws: &mut Ws, v: Value) {
    ws.send(Message::Text(v.to_string().into())).await.expect("send");
}

async fn recv_json(ws: &mut Ws) -> Value {
    loop {
        let msg = tokio::time::timeout(std::time::Duration::from_secs(5), ws.next())
            .await
            .expect("timed out waiting for message")
            .expect("stream ended")
            .expect("ws error");
        if let Message::Text(t) = msg {
            return serde_json::from_str(&t).expect("valid json");
        }
    }
}

#[tokio::test]
async fn relays_signals_between_room_peers() {
    let (addr, _server) = tether_signaling::serve(([127, 0, 0, 1], 0).into())
        .await
        .expect("server start");

    let mut host = connect(addr).await;
    send(&mut host, json!({"type": "join", "room": "HOSTDEVICE1", "role": "host"})).await;
    let joined = recv_json(&mut host).await;
    assert_eq!(joined["type"], "joined");
    assert_eq!(joined["peers"], 0);

    let mut remote = connect(addr).await;
    send(&mut remote, json!({"type": "join", "room": "HOSTDEVICE1", "role": "remote"})).await;
    let joined = recv_json(&mut remote).await;
    assert_eq!(joined["type"], "joined");
    assert_eq!(joined["peers"], 1);

    // Host is notified that the remote arrived.
    let notice = recv_json(&mut host).await;
    assert_eq!(notice["type"], "peer-joined");
    assert_eq!(notice["role"], "remote");

    // Remote sends an (opaque) offer; host receives it verbatim.
    let offer = json!({"kind": "offer", "sdp": "v=0 fake-sdp-for-test"});
    send(&mut remote, json!({"type": "signal", "payload": offer})).await;
    let relayed = recv_json(&mut host).await;
    assert_eq!(relayed["type"], "signal");
    assert_eq!(relayed["payload"]["sdp"], "v=0 fake-sdp-for-test");

    // Host answers; remote receives it.
    let answer = json!({"kind": "answer", "sdp": "v=0 fake-answer"});
    send(&mut host, json!({"type": "signal", "payload": answer})).await;
    let relayed = recv_json(&mut remote).await;
    assert_eq!(relayed["payload"]["kind"], "answer");

    // Peers in *other* rooms hear nothing: signals never leak across rooms.
    let mut outsider = connect(addr).await;
    send(&mut outsider, json!({"type": "join", "room": "OTHERROOM", "role": "remote"})).await;
    recv_json(&mut outsider).await; // joined ack
    send(&mut host, json!({"type": "signal", "payload": {"kind": "secret"}})).await;
    let relayed = recv_json(&mut remote).await; // remote gets it
    assert_eq!(relayed["payload"]["kind"], "secret");
    let nothing = tokio::time::timeout(std::time::Duration::from_millis(300), outsider.next()).await;
    assert!(nothing.is_err(), "outsider must not receive cross-room signals");

    // Disconnect notice.
    drop(remote);
    let left = recv_json(&mut host).await;
    assert_eq!(left["type"], "peer-left");
}

#[tokio::test]
async fn rejects_signal_before_join() {
    let (addr, _server) = tether_signaling::serve(([127, 0, 0, 1], 0).into())
        .await
        .expect("server start");
    let mut ws = connect(addr).await;
    send(&mut ws, json!({"type": "signal", "payload": {}})).await;
    let err = recv_json(&mut ws).await;
    assert_eq!(err["type"], "error");
}
