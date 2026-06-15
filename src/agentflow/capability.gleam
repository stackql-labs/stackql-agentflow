//// Capability - the only way a module reaches the outside world (invariant 6).
////
//// A Capability is an interpreter: a name plus a `perform` function that turns
//// an approved Effect descriptor into a typed ToolResult. The interpreter is
//// where actuation lives; the Effect descriptor stays inert data. Tier-2
//// extensions add capabilities by passing a value to `new` - they never edit
//// the framework, and an effect they emit still passes the gate before its
//// capability is ever invoked.

import agentflow/effect.{type Effect}
import agentflow/message.{type ToolResult}

pub type CapabilityError {
  CapabilityError(reason: String)
}

pub opaque type Capability {
  Capability(
    name: String,
    perform: fn(Effect) -> Result(ToolResult, CapabilityError),
  )
}

pub fn new(
  name name: String,
  perform perform: fn(Effect) -> Result(ToolResult, CapabilityError),
) -> Capability {
  Capability(name, perform)
}

pub fn name(capability: Capability) -> String {
  capability.name
}

/// Interpret an effect through this capability. Only ever called by the World,
/// and only after the Conductor's gate has approved the effect.
pub fn perform(
  capability: Capability,
  effect: Effect,
) -> Result(ToolResult, CapabilityError) {
  capability.perform(effect)
}
