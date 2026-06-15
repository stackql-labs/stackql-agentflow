//// Tier-2 sandboxed any-language effect - placeholder seam.
////
//// A foreign function (any language, sandboxed via WASM) is exposed as a gated
//// effect, never inline: `call` reifies it as an effect descriptor so it passes
//// the gate and ledger like everything else. The sandboxed interpreter is later
//// work; this session ships the descriptor shape.

import agentflow/effect.{type Effect}
import agentflow/internal/json

pub type Lang {
  Wasm
}

pub fn call(
  lang lang: Lang,
  module module: String,
  input input: String,
) -> Effect {
  effect.new(
    kind: effect.Custom("foreign"),
    capability: "foreign",
    action: lang_to_string(lang),
    summary: "foreign call to " <> module,
    tags: ["foreign", "sandboxed"],
    payload: json.object([
      #("module", json.string(module)),
      #("input", json.string(input)),
    ]),
  )
}

fn lang_to_string(lang: Lang) -> String {
  case lang {
    Wasm -> "wasm"
  }
}
