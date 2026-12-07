//! Pictures a Codex tool call returned, lifted out of its result.
//!
//! An MCP tool (a browser screenshot, a chart) answers with content blocks
//! `{"type":"image","data":<base64>,"mimeType":"image/png"}`; a dynamic tool
//! with `{"type":"inputImage","imageUrl":"data:image/…"}` items. The step shows
//! them as thumbnails, so its text carries a short marker in their place rather
//! than megabytes of base64 nobody can read.
//!
//! Only typed image content counts: a path or URL written in a result's text
//! is never fetched, the same rule the host's image route keeps.

use serde_json::Value;

/// Most images taken from one tool call.
const MAX_TOOL_IMAGES: usize = 8;
/// Largest base64 payload kept: the controller's 8 MiB decoded-image budget.
const MAX_BASE64_BYTES: usize = (8 * 1024 * 1024_usize).div_ceil(3) * 4;
/// Longest media type accepted in a data URL header.
const MAX_MIME_TYPE: usize = 64;

/// The content items of a tool result that may carry images, by item type.
fn content_items(item: &Value) -> Option<&Vec<Value>> {
    match item.get("type").and_then(Value::as_str)? {
        "mcpToolCall" => item.pointer("/result/content")?.as_array(),
        "dynamicToolCall" => item.get("contentItems")?.as_array(),
        _ => None,
    }
}

/// The data URL of one content item, when it is an image within budget.
fn image_url(content: &Value) -> Option<String> {
    match content.get("type").and_then(Value::as_str)? {
        "image" => {
            let data = content.get("data")?.as_str()?;
            let mime = content.get("mimeType")?.as_str()?;
            let typed = mime.starts_with("image/")
                && mime.len() <= MAX_MIME_TYPE
                && !mime.contains([',', ';']);
            (typed && !data.is_empty() && data.len() <= MAX_BASE64_BYTES)
                .then(|| format!("data:{mime};base64,{data}"))
        },
        "inputImage" => {
            let url = content.get("imageUrl")?.as_str()?;
            (url.starts_with("data:image/") && url.len() <= MAX_BASE64_BYTES + 128)
                .then(|| url.to_owned())
        },
        _ => None,
    }
}

/// The images a finished or running tool call returned, as data URLs, in
/// order; empty for every other item.
pub(super) fn tool_images(item: &Value) -> Vec<String> {
    content_items(item)
        .map(|items| {
            items
                .iter()
                .filter_map(image_url)
                .take(MAX_TOOL_IMAGES)
                .collect()
        })
        .unwrap_or_default()
}

/// `value` with every image payload replaced by a short marker, for the
/// step's readable detail. The images themselves travel as [`tool_images`].
pub(super) fn without_image_payloads(value: &Value) -> Value {
    match value {
        Value::Object(map) => {
            let kind = map.get("type").and_then(Value::as_str);
            let payload = match kind {
                Some("image") => Some("data"),
                Some("inputImage") => Some("imageUrl"),
                _ => None,
            };
            Value::Object(
                map.iter()
                    .map(|(key, field)| {
                        let replaced = match (payload, field.as_str()) {
                            (Some(name), Some(text)) if name == key => {
                                Value::String(format!("[image, {} bytes]", text.len()))
                            },
                            _ => without_image_payloads(field),
                        };
                        (key.clone(), replaced)
                    })
                    .collect(),
            )
        },
        Value::Array(items) => Value::Array(items.iter().map(without_image_payloads).collect()),
        other => other.clone(),
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn mcp_image_blocks_become_data_urls() {
        let item = json!({"type": "mcpToolCall", "result": {"content": [
            {"type": "text", "text": "took a screenshot"},
            {"type": "image", "data": "AAAA", "mimeType": "image/png"},
        ]}});
        assert_eq!(tool_images(&item), ["data:image/png;base64,AAAA"]);
    }

    #[test]
    fn dynamic_tool_input_images_are_kept_as_given() {
        let item = json!({"type": "dynamicToolCall", "contentItems": [
            {"type": "inputText", "text": "done"},
            {"type": "inputImage", "imageUrl": "data:image/jpeg;base64,BBBB"},
        ]});
        assert_eq!(tool_images(&item), ["data:image/jpeg;base64,BBBB"]);
    }

    #[test]
    fn only_typed_images_within_budget_count() {
        // A remote URL or a path is never something to fetch, and a media type
        // that is not an image (or would break the data URL) is no picture.
        let item = json!({"type": "dynamicToolCall", "contentItems": [
            {"type": "inputImage", "imageUrl": "https://example.com/a.png"},
            {"type": "inputImage", "imageUrl": "/home/u/.ssh/key.png"},
        ]});
        assert!(tool_images(&item).is_empty());
        let item = json!({"type": "mcpToolCall", "result": {"content": [
            {"type": "image", "data": "AAAA", "mimeType": "text/html"},
            {"type": "image", "data": "AAAA", "mimeType": "image/png;x=1,"},
            {"type": "image", "data": "", "mimeType": "image/png"},
            {"type": "image", "data": "A".repeat(MAX_BASE64_BYTES + 1), "mimeType": "image/png"},
        ]}});
        assert!(tool_images(&item).is_empty());
        let many: Vec<Value> = (0..20)
            .map(|_| json!({"type": "image", "data": "AAAA", "mimeType": "image/png"}))
            .collect();
        let item = json!({"type": "mcpToolCall", "result": {"content": many}});
        assert_eq!(tool_images(&item).len(), MAX_TOOL_IMAGES);
        // Other items report none, whatever they hold.
        let command = json!({"type": "commandExecution", "result": {"content": [
            {"type": "image", "data": "AAAA", "mimeType": "image/png"},
        ]}});
        assert!(tool_images(&command).is_empty());
    }

    #[test]
    fn detail_text_names_images_instead_of_carrying_them() {
        let result = json!({"content": [
            {"type": "text", "text": "ok"},
            {"type": "image", "data": "AAAA", "mimeType": "image/png"},
            {"type": "inputImage", "imageUrl": "data:image/png;base64,BB"},
        ]});
        let shown = without_image_payloads(&result);
        assert_eq!(shown["content"][0]["text"], "ok");
        assert_eq!(shown["content"][1]["data"], "[image, 4 bytes]");
        assert_eq!(shown["content"][1]["mimeType"], "image/png");
        assert_eq!(shown["content"][2]["imageUrl"], "[image, 24 bytes]");
    }
}
