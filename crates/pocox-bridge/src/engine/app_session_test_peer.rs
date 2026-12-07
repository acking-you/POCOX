//! A scripted app-server peer for the connection-level tests.

use std::sync::Arc;

use futures::{SinkExt, StreamExt};
use pocox_codex::client::AppClient;
use serde_json::{json, Value};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::broadcast;
use tokio_tungstenite::tungstenite::protocol::WebSocketConfig;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::{accept_async_with_config, WebSocketStream};

use super::{sessions, Session};
use crate::engine::runtime;

/// A scripted peer: each reply is a `result` or, when it has `code`, an
/// error. `None` closes the connection instead of answering.
pub(super) struct Peer(tokio::task::JoinHandle<Vec<Value>>);

impl Peer {
    /// Every request the peer received, once it has answered its script.
    pub(super) fn requests(self) -> Vec<Value> {
        runtime::runtime().block_on(self.0).expect("peer task")
    }
}

/// A client connected to a peer answering `replies` in order.
pub(super) fn scripted(replies: Vec<Option<Value>>) -> (Arc<AppClient>, Peer) {
    runtime::init(std::env::temp_dir()).expect("runtime");
    runtime::runtime().block_on(async {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let url = format!("ws://{}", listener.local_addr().expect("address"));
        let peer = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.expect("accept");
            let mut socket = accept_async_with_config(stream, Some(WebSocketConfig::default()))
                .await
                .expect("handshake");
            answer_all(&mut socket, replies).await
        });
        let (client, _) = AppClient::connect(&url).await.expect("connect");
        (Arc::new(client), Peer(peer))
    })
}

async fn answer_all(
    socket: &mut WebSocketStream<TcpStream>,
    replies: Vec<Option<Value>>,
) -> Vec<Value> {
    let mut seen = Vec::new();
    for reply in replies {
        let frame = socket
            .next()
            .await
            .expect("frame")
            .expect("frame")
            .into_text()
            .expect("text");
        let request: Value = serde_json::from_str(&frame).expect("json");
        let id = request["id"].clone();
        seen.push(request);
        let Some(reply) = reply else {
            return seen;
        };
        let frame = if reply.get("code").is_some() {
            json!({"id": id, "error": reply})
        } else {
            json!({"id": id, "result": reply})
        };
        socket
            .send(Message::text(frame.to_string()))
            .await
            .expect("send");
    }
    seen
}

/// Register `client` as a connected service; returns its key.
pub(super) fn session(client: Arc<AppClient>) -> String {
    static NEXT: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
    let key = format!("peer-test-{}", NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed));
    sessions()
        .lock()
        .expect("sessions")
        .insert(key.clone(), Session {
            owner: None,
            client,
            events: broadcast::channel(1).0,
            forwarder: runtime::runtime().spawn(std::future::pending()),
            active_turns: Default::default(),
            runtime_config: Default::default(),
            pending_approvals: Default::default(),
            transcript: Default::default(),
            pagination: Default::default(),
            side_chats: Default::default(),
        });
    key
}
