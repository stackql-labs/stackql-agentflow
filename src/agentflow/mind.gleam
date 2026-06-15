//// Mind - the reasoning half of MWC: a model, a system prompt, and the tools it
//// may propose. The Mind proposes; it never actuates. `propose` runs inference
//// over the running history and returns a Proposal for the Conductor to gate.

import agentflow/effect
import agentflow/message.{type History}
import agentflow/model.{
  type Model, type ModelClass, type ModelError, type Proposal,
}
import agentflow/prompt.{type SystemPrompt}

/// A tool the Mind is permitted to propose. Descriptive: it declares the name,
/// purpose, and the kind of effect the tool yields, so the surface the Mind can
/// reach for is explicit and auditable.
pub type Tool {
  Tool(name: String, description: String, kind: effect.Kind)
}

pub opaque type Mind {
  Mind(model: Model, system: SystemPrompt, tools: List(Tool))
}

pub fn new(
  model model: Model,
  system system: SystemPrompt,
  tools tools: List(Tool),
) -> Mind {
  Mind(model, system, tools)
}

pub fn system(mind: Mind) -> SystemPrompt {
  mind.system
}

pub fn tools(mind: Mind) -> List(Tool) {
  mind.tools
}

pub fn model_id(mind: Mind) -> String {
  model.id(mind.model)
}

pub fn model_class(mind: Mind) -> ModelClass {
  model.class(mind.model)
}

/// Reason over the history and propose the next move.
pub fn propose(mind: Mind, history: History) -> Result(Proposal, ModelError) {
  model.generate(mind.model, mind.system, history)
}
