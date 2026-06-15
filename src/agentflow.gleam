//// agentflow - a functional agentic harness on Gleam/BEAM, organised as
//// Mind-World-Conductor.
////
//// This module is the public entry point. `run` drives a Mind under a Conductor
//// in a World toward a goal until a termination condition - the cognitive loop
//// observe -> reason -> gate -> act -> reflect, with every step ledgered.
////
//// `run` is effect-composable: running a Mind under a Conductor is itself
//// expressible as a Capability (see `agentflow/agent.subagent_capability`), so
//// subagent delegation - landing in a later session - is "run a child MWC as a
//// gated effect", not a special path. Coordination primitives (`all`, `race`)
//// arrive with delegation.
////
//// See SURFACE.md for the Tier-1 (declarative) and Tier-2 (extend-by-value)
//// contract, and `agentflow/example` for a working Tier-1 loop and a Tier-2
//// custom gate.

import agentflow/conductor.{type Conductor, type Halted, type Outcome}
import agentflow/loop.{type Until}
import agentflow/mind.{type Mind}
import agentflow/world.{type World}

/// Run a Mind under a Conductor toward a goal until the condition holds.
pub fn run(
  conductor c: Conductor,
  mind m: Mind,
  world w: World,
  goal goal: String,
  until until: Until,
) -> Result(Outcome, Halted) {
  conductor.run(c, m, w, goal, until)
}
