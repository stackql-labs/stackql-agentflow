//// World - what the Mind perceives and what gets acted on.
////
//// The World holds the run's Context, its tool capabilities, and the running
//// history. Actuation goes through `perform`, which resolves an effect's named
//// capability and runs it, folding the result back into the history. The World
//// never decides *whether* to act - that is the Conductor's gate. By the time
//// `perform` is called the effect is already approved.

import agentflow/capability.{
  type Capability, type CapabilityError, CapabilityError,
}
import agentflow/context.{type Context}
import agentflow/effect.{type Effect}
import agentflow/message.{type History, type Message, type ToolResult}
import gleam/list

pub type WorldError {
  CapabilityNotFound(name: String)
  CapabilityFailed(error: CapabilityError)
}

pub opaque type World {
  World(context: Context, capabilities: List(Capability), history: History)
}

pub fn new(
  context context: Context,
  capabilities capabilities: List(Capability),
) -> World {
  World(context, capabilities, [])
}

pub fn context(world: World) -> Context {
  world.context
}

pub fn history(world: World) -> History {
  world.history
}

pub fn capabilities(world: World) -> List(Capability) {
  world.capabilities
}

pub fn with_message(world: World, message: Message) -> World {
  World(..world, history: list.append(world.history, [message]))
}

pub fn with_tool_result(world: World, result: ToolResult) -> World {
  with_message(world, message.from_tool_result(result))
}

pub fn find_capability(world: World, name: String) -> Result(Capability, Nil) {
  list.find(world.capabilities, fn(c) { capability.name(c) == name })
}

/// Perform an approved effect: resolve its capability by name, interpret it, and
/// return the tool result together with the World that now contains it.
pub fn perform(
  world: World,
  effect: Effect,
) -> Result(#(ToolResult, World), WorldError) {
  case find_capability(world, effect.capability(effect)) {
    Error(Nil) -> Error(CapabilityNotFound(effect.capability(effect)))
    Ok(cap) ->
      case capability.perform(cap, effect) {
        Error(error) -> Error(CapabilityFailed(error))
        Ok(result) -> Ok(#(result, with_tool_result(world, result)))
      }
  }
}

pub fn error_to_string(error: WorldError) -> String {
  case error {
    CapabilityNotFound(name) -> "no capability named " <> name
    CapabilityFailed(CapabilityError(reason)) -> "capability failed: " <> reason
  }
}
