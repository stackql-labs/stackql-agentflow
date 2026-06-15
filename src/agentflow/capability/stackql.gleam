//// StackQL read/mutate tools and capability - a DETERMINISTIC FAKE.
////
//// This stands in for the real StackQL data/control plane. It is clearly marked
//// as a fake of the outside world: reads return canned rows, mutations are
//// reified as effects but the fake refuses to actuate (it has no live target).
//// The tool descriptors and effect constructors are the real shape a wired
//// capability would expose; only the interpreter is faked.

import agentflow/capability.{type Capability}
import agentflow/effect.{type Effect}
import agentflow/internal/json
import agentflow/message.{ToolResult}
import agentflow/mind.{type Tool, Tool}

pub fn read_tool() -> Tool {
  Tool(
    name: "stackql.read",
    description: "Run a read-only StackQL SELECT over a provider.",
    kind: effect.Read,
  )
}

pub fn mutate_tool() -> Tool {
  Tool(
    name: "stackql.mutate",
    description: "Run a StackQL mutation (INSERT/UPDATE/DELETE).",
    kind: effect.Mutation,
  )
}

/// Build a read effect targeting the `stackql` capability.
pub fn read(
  provider provider: String,
  query query: String,
  tags tags: List(String),
) -> Effect {
  effect.read(
    capability: "stackql",
    action: "select",
    summary: "select on " <> provider,
    tags: ["provider:" <> provider, ..tags],
    payload: json.object([
      #("provider", json.string(provider)),
      #("query", json.string(query)),
    ]),
  )
}

/// Build a mutation effect targeting the `stackql` capability.
pub fn mutate(
  provider provider: String,
  statement statement: String,
  tags tags: List(String),
) -> Effect {
  effect.mutation(
    capability: "stackql",
    action: "mutate",
    summary: "mutation on " <> provider,
    tags: ["provider:" <> provider, ..tags],
    payload: json.object([
      #("provider", json.string(provider)),
      #("statement", json.string(statement)),
    ]),
  )
}

/// A fake Cloudflare-scoped StackQL capability. Reads report elevated traffic so
/// the edgepilot example has something to react to; mutations are reified but
/// not actuated.
pub fn cloudflare() -> Capability {
  capability.new("stackql", fn(eff) {
    case effect.action(eff) {
      "select" ->
        Ok(ToolResult(
          "stackql",
          "{\"provider\":\"cloudflare\",\"requests_per_min\":9001,\"status\":\"elevated\"}",
          False,
        ))
      "mutate" ->
        Ok(ToolResult(
          "stackql",
          "fake stackql: mutation reified but not actuated (no live target)",
          False,
        ))
      other ->
        Ok(ToolResult(
          "stackql",
          "fake stackql: unsupported action " <> other,
          True,
        ))
    }
  })
}

/// A fake read-only StackQL capability: it refuses any non-select action. Used
/// to scope a World to least privilege (e.g. an orchestrator that reads only).
pub fn read_only() -> Capability {
  capability.new("stackql", fn(eff) {
    case effect.action(eff) {
      "select" ->
        Ok(ToolResult(
          "stackql",
          "{\"rows\":[],\"note\":\"fake read-only\"}",
          False,
        ))
      other ->
        Ok(ToolResult(
          "stackql",
          "read_only capability refuses action " <> other,
          True,
        ))
    }
  })
}
