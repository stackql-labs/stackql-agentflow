//// System prompts and templates - part of what the Mind is shown each turn,
//// and therefore part of the ledgered context surface.

import gleam/list
import gleam/string

pub type SystemPrompt {
  SystemPrompt(text: String)
}

pub fn system(text: String) -> SystemPrompt {
  SystemPrompt(text)
}

/// Render a template by substituting `{key}` placeholders with their values.
pub fn template(text: String, vars: List(#(String, String))) -> SystemPrompt {
  let rendered =
    list.fold(vars, text, fn(acc, pair) {
      let #(key, value) = pair
      string.replace(acc, "{" <> key <> "}", value)
    })
  SystemPrompt(rendered)
}

pub fn text(prompt: SystemPrompt) -> String {
  prompt.text
}
