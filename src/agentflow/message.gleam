//// Message, Role, History, ToolResult - the transcript surface of the World.
////
//// The history is the running record of user goals, assistant proposals, and
//// tool results. It is the raw material the Conductor snapshots into the ledger
//// each turn (context-as-ledgered-surface).

import agentflow/internal/json.{type Json}

pub type Role {
  User
  Assistant
  System
  Tool
}

pub type Message {
  Message(role: Role, content: String)
}

/// A running transcript. The Conductor maintains it; the Mind only reads it.
pub type History =
  List(Message)

/// The typed result of performing an effect in the World, flowing back into the
/// transcript so the Mind can reflect on it next turn.
pub type ToolResult {
  ToolResult(tool: String, output: String, is_error: Bool)
}

pub fn user(content: String) -> Message {
  Message(User, content)
}

pub fn assistant(content: String) -> Message {
  Message(Assistant, content)
}

pub fn system(content: String) -> Message {
  Message(System, content)
}

/// Render a tool result as a transcript message so it re-enters the Mind's
/// context as governed content.
pub fn from_tool_result(result: ToolResult) -> Message {
  let prefix = case result.is_error {
    True -> "[tool error] "
    False -> "[tool result] "
  }
  Message(Tool, prefix <> result.tool <> ": " <> result.output)
}

pub fn role_to_string(role: Role) -> String {
  case role {
    User -> "user"
    Assistant -> "assistant"
    System -> "system"
    Tool -> "tool_result"
  }
}

pub fn message_to_json(message: Message) -> Json {
  json.object([
    #("role", json.string(role_to_string(message.role))),
    #("content", json.string(message.content)),
  ])
}

pub fn history_to_json(history: History) -> Json {
  json.array(history, message_to_json)
}

pub fn tool_result_to_json(result: ToolResult) -> Json {
  json.object([
    #("tool", json.string(result.tool)),
    #("output", json.string(result.output)),
    #("is_error", json.bool(result.is_error)),
  ])
}
