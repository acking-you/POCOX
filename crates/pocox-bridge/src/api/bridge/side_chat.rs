//! Side chats: a temporary branch of a conversation for a quick question,
//! answered in a sheet over it and gone when the sheet closes. Codex only:
//! no other agent offers a fork that is never saved.

use anyhow::Result;

use crate::engine::app_session;
use crate::engine::execution::{self, Lane};
use crate::engine::session_engine::require_native;

/// Start a side chat of `thread_id` on the host serving it; returns the side
/// chat's own thread id, to send turns to and follow events of like any
/// thread. It inherits the conversation's context read-only, is told the
/// history is reference only, never asks for approval and is not saved.
pub async fn app_side_chat_start(service_key: String, thread_id: String) -> Result<String> {
    execution::run(Lane::Control, move || {
        require_native(&service_key, "side chats")?;
        app_session::side_chat_start(&service_key, &thread_id)
    })
    .await
}

/// End side chat `thread_id`: stop its running turn and let the host unload
/// it. Refused for any thread that is not a side chat of this connection.
pub async fn app_side_chat_close(service_key: String, thread_id: String) -> Result<()> {
    execution::run(Lane::Control, move || {
        require_native(&service_key, "side chats")?;
        app_session::side_chat_close(&service_key, &thread_id)
    })
    .await
}
