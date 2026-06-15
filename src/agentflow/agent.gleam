//// Delegation seam - subagent dispatch as a gated effect.
////
//// This session ships the *seam*, not the full feature. Two pieces:
////
////   - `delegation` reifies a delegation as an Effect descriptor (pure data: the
////     sub-goal, the child's model, its turn budget, and the names of the
////     capabilities its World is scoped to). The parent's gate can inspect it
////     exactly like any other effect via `effect.is_delegation`.
////
////   - `subagent_capability` proves `agentflow.run` is effect-composable:
////     running a child Mind under its own Conductor is itself expressible as a
////     Capability whose `perform` runs the child MWC and returns its answer plus
////     its ledger root (the link a parent ledger entry will reference, invariant
////     7). Because a delegation is "a capability whose perform runs a child run",
////     session two adds the ergonomic dispatch, scoping, and coordination on top
////     of this seam rather than rewriting the loop.

import agentflow/capability.{type Capability, CapabilityError}
import agentflow/conductor.{type Conductor, type Outcome}
import agentflow/effect.{type Effect}
import agentflow/internal/json
import agentflow/loop.{type Until}
import agentflow/message.{ToolResult}
import agentflow/mind.{type Mind}
import agentflow/world.{type World}
import gleam/list

/// Reify a delegation as an inspectable, gateable effect descriptor. The child
/// Mind/World are not embedded (they are not data); the descriptor records the
/// least-privilege capability surface the child would be scoped to.
pub fn delegation(
  mind m: Mind,
  world w: World,
  goal goal: String,
  until until: Until,
) -> Effect {
  let capability_names = list.map(world.capabilities(w), capability.name)
  effect.new(
    kind: effect.Delegation,
    capability: "subagent",
    action: "delegate",
    summary: "delegate sub-goal: " <> goal,
    tags: ["delegation"],
    payload: json.object([
      #("goal", json.string(goal)),
      #("model", json.string(mind.model_id(m))),
      #("max_turns", json.int(loop.max_turns(until))),
      #("scoped_capabilities", json.array(capability_names, json.string)),
    ]),
  )
}

/// The effect-composable run seam: a Capability whose `perform` runs a child
/// MWC. Performing it through the World is how a delegation effect becomes a
/// child run - the same path any actuation takes. Used by tests to prove
/// composability; session two builds delegation dispatch on top of it.
pub fn subagent_capability(
  name name: String,
  conductor cond: Conductor,
  mind m: Mind,
  world w: World,
  goal goal: String,
  until until: Until,
) -> Capability {
  capability.new(name, fn(_effect) {
    case conductor.run(cond, m, w, goal, until) {
      Ok(outcome) ->
        Ok(ToolResult(
          tool: name,
          output: outcome_to_output(outcome),
          is_error: False,
        ))
      Error(halted) -> Error(CapabilityError(halted.reason))
    }
  })
}

fn outcome_to_output(outcome: Outcome) -> String {
  // The child's answer plus its ledger root: a parent ledger entry referencing
  // this is the walkable audit-trail link of invariant 7.
  outcome.answer <> " [child_ledger_root=" <> outcome.ledger_root <> "]"
}
