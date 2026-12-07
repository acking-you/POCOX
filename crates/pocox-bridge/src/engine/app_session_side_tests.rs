use serde_json::Value;

use super::super::test_peer::{scripted, session};
use super::*;

const SOURCE: &str = "main-thread";
const SIDE: &str = "side-thread";

fn metadata(thread_source: Option<&str>) -> Option<Value> {
    Some(json!({"thread": {"id": SOURCE, "threadSource": thread_source, "cwd": "/work"}}))
}

fn config(developer_instructions: Option<&str>) -> Option<Value> {
    Some(json!({"config": {"developer_instructions": developer_instructions}, "origins": {}}))
}

fn forked() -> Option<Value> {
    Some(json!({"thread": {"id": SIDE, "forkedFromId": SOURCE, "ephemeral": true}}))
}

fn side_chats(key: &str) -> SideChats {
    let map = sessions().lock().expect("sessions");
    Arc::clone(&map.get(key).expect("session").side_chats)
}

#[test]
fn a_side_chat_is_an_ephemeral_read_only_fork_behind_a_boundary() {
    let (client, peer) =
        scripted(vec![metadata(None), config(Some("Be brief.")), forked(), Some(json!({}))]);
    let key = session(client);
    let side = side_chat_start(&key, SOURCE).expect("side chat");
    assert_eq!(side, SIDE);
    let requests = peer.requests();
    let methods: Vec<&str> = requests
        .iter()
        .map(|r| r["method"].as_str().unwrap_or_default())
        .collect();
    assert_eq!(methods, ["thread/read", "config/read", "thread/fork", "thread/inject_items"]);
    assert_eq!(requests[1]["params"], json!({"cwd": "/work"}), "the source's project config");
    let fork = &requests[2]["params"];
    assert_eq!(fork["threadId"], SOURCE);
    assert_eq!(fork["ephemeral"], true, "never saved or listed");
    assert_eq!(fork["excludeTurns"], true);
    assert_eq!(fork["approvalPolicy"], "never", "no approval it could not answer");
    assert_eq!(fork["sandbox"], "read-only");
    assert!(fork.get("deferGoalContinuation").is_none(), "Codex refuses it with ephemeral");
    assert!(fork.get("path").is_none());
    let instructions = fork["developerInstructions"]
        .as_str()
        .expect("instructions");
    assert!(instructions.starts_with("Be brief.\n\n"), "the configured ones stay");
    assert!(instructions.contains("You are in a side conversation, not the main thread."));
    let inject = &requests[3]["params"];
    assert_eq!(inject["threadId"], SIDE);
    assert_eq!(inject["items"][0]["role"], "user");
    let boundary = inject["items"][0]["content"][0]["text"]
        .as_str()
        .expect("boundary");
    assert!(boundary.starts_with("Side conversation boundary."));
    assert_eq!(side_chat(&side_chats(&key), SIDE), Some(SideChat::Open));
    assert_eq!(side_chat(&side_chats(&key), SOURCE), None, "the source is no side chat");
}

#[test]
fn guardian_reviews_have_no_side_chat() {
    let (client, peer) = scripted(vec![metadata(Some("guardian_review"))]);
    let key = session(client);
    let error = side_chat_start(&key, SOURCE).expect_err("read-only source");
    assert!(error.to_string().contains("Guardian"));
    assert_eq!(peer.requests().len(), 1, "nothing is forked");
}

#[test]
fn an_unstarted_conversation_asks_for_a_first_message() {
    let refusal = Some(json!({
        "code": -32600,
        "message": "thread/fork failed: no rollout found for thread id main-thread",
    }));
    let (client, peer) = scripted(vec![metadata(None), config(None), refusal]);
    let key = session(client);
    let error = side_chat_start(&key, SOURCE).expect_err("nothing to fork");
    assert!(error.to_string().contains("send a message first"), "{error:#}");
    peer.requests();
}

#[test]
fn a_side_chat_that_cannot_be_prepared_is_let_go() {
    let refusal = Some(json!({"code": -32601, "message": "method not found"}));
    let (client, peer) =
        scripted(vec![metadata(None), config(None), forked(), refusal, Some(json!({}))]);
    let key = session(client);
    assert!(side_chat_start(&key, SOURCE).is_err());
    let requests = peer.requests();
    assert_eq!(requests[4]["method"], "thread/unsubscribe");
    assert_eq!(requests[4]["params"], json!({"threadId": SIDE}));
    assert_eq!(side_chat(&side_chats(&key), SIDE), Some(SideChat::Closed));
}

#[test]
fn closing_interrupts_the_running_turn_and_unloads_the_thread() {
    let (client, peer) = scripted(vec![
        metadata(None),
        config(None),
        forked(),
        Some(json!({})),
        Some(json!({})),
        Some(json!({})),
    ]);
    let key = session(client);
    side_chat_start(&key, SOURCE).expect("side chat");
    {
        let map = sessions().lock().expect("sessions");
        let session = map.get(&key).expect("session");
        session
            .active_turns
            .lock()
            .expect("turns")
            .insert(SIDE.into(), json!("turn-1"));
    }
    side_chat_close(&key, SIDE).expect("closed");
    let requests = peer.requests();
    assert_eq!(requests[4]["method"], "turn/interrupt");
    assert_eq!(requests[4]["params"], json!({"threadId": SIDE, "turnId": "turn-1"}));
    assert_eq!(requests[5]["method"], "thread/unsubscribe");
    let map = sessions().lock().expect("sessions");
    let session = map.get(&key).expect("session");
    assert!(session.active_turns.lock().expect("turns").is_empty(), "nothing pins the connection");
    assert_eq!(side_chat(&session.side_chats, SIDE), Some(SideChat::Closed));
}

#[test]
fn only_a_side_chat_can_be_closed_this_way() {
    let (client, peer) = scripted(Vec::new());
    let key = session(client);
    let error = side_chat_close(&key, SOURCE).expect_err("not a side chat");
    assert!(error.to_string().contains("not a side chat"));
    assert!(peer.requests().is_empty(), "the conversation is not touched");
}
