//// Model - the generation capability of the Mind.
////
//// A Model is a capability record: an id, a class, a `propose` function over
//// (system prompt, history), and an optional failover chain. It proposes; it
//// never actuates. `frontier` and `sovereign` name real provider classes but
//// are deliberately *not wired* this session - they return `ModelUnavailable`
//// so nothing is hardcoded. The only working generator here is `scripted`, a
//// clearly-marked deterministic fake used by tests and examples.

import agentflow/effect.{type Effect}
import agentflow/message.{type History, Assistant}
import agentflow/prompt.{type SystemPrompt}
import gleam/list

/// A turn's output from the Mind: either an effect to be gated, or a conclusion.
/// This is the Mind's *proposal* - the Conductor decides what becomes of it.
pub type Proposal {
  ProposeEffect(effect: Effect, rationale: String, cost_usd: Float)
  Conclude(answer: String, cost_usd: Float)
}

pub type ModelError {
  ModelUnavailable(id: String)
  GenerationExhausted(id: String)
  GenerationFailed(reason: String)
}

pub type ModelClass {
  Frontier
  Sovereign
  Scripted
}

pub opaque type Model {
  Model(
    id: String,
    class: ModelClass,
    propose: fn(SystemPrompt, History) -> Result(Proposal, ModelError),
    failover: List(Model),
  )
}

pub fn id(model: Model) -> String {
  model.id
}

pub fn class(model: Model) -> ModelClass {
  model.class
}

/// A frontier (hosted) model. Not wired this session: proposing fails over to
/// the failover chain if any, else reports unavailable.
pub fn frontier(id: String) -> Model {
  Model(id, Frontier, fn(_, _) { Error(ModelUnavailable(id)) }, [])
}

/// A sovereign (on-prem) model. Not wired this session.
pub fn sovereign(id: String) -> Model {
  Model(id, Sovereign, fn(_, _) { Error(ModelUnavailable(id)) }, [])
}

/// Survive provider or model loss: the first model is primary, the rest are
/// tried in order when generation fails.
pub fn with_failover(models: List(Model)) -> Model {
  case models {
    [] ->
      Model("none", Frontier, fn(_, _) { Error(ModelUnavailable("none")) }, [])
    [primary, ..rest] -> Model(..primary, failover: rest)
  }
}

/// Generate a proposal, transparently failing over down the chain.
pub fn generate(
  model: Model,
  system: SystemPrompt,
  history: History,
) -> Result(Proposal, ModelError) {
  case model.propose(system, history) {
    Ok(proposal) -> Ok(proposal)
    Error(_) -> generate_failover(model.failover, system, history, model.id)
  }
}

fn generate_failover(
  models: List(Model),
  system: SystemPrompt,
  history: History,
  primary_id: String,
) -> Result(Proposal, ModelError) {
  case models {
    [] -> Error(ModelUnavailable(primary_id))
    [next, ..rest] ->
      case next.propose(system, history) {
        Ok(proposal) -> Ok(proposal)
        Error(_) -> generate_failover(rest, system, history, primary_id)
      }
  }
}

/// DETERMINISTIC FAKE MODEL - tests and examples only, never a production
/// provider. It returns scripted proposals keyed by the number of assistant
/// turns already in the history, so the whole cognitive loop is reproducible.
pub fn scripted(id id: String, script script: List(Proposal)) -> Model {
  Model(
    id,
    Scripted,
    fn(_system, history) {
      case at(script, count_assistant(history)) {
        Ok(proposal) -> Ok(proposal)
        Error(Nil) -> Error(GenerationExhausted(id))
      }
    },
    [],
  )
}

fn count_assistant(history: History) -> Int {
  list.fold(history, 0, fn(acc, message) {
    case message.role {
      Assistant -> acc + 1
      _ -> acc
    }
  })
}

fn at(items: List(a), index: Int) -> Result(a, Nil) {
  case items, index {
    [], _ -> Error(Nil)
    [first, ..], 0 -> Ok(first)
    [_, ..rest], n if n > 0 -> at(rest, n - 1)
    _, _ -> Error(Nil)
  }
}

pub fn error_to_string(error: ModelError) -> String {
  case error {
    ModelUnavailable(id) -> "model unavailable: " <> id
    GenerationExhausted(id) -> "scripted model exhausted: " <> id
    GenerationFailed(reason) -> "generation failed: " <> reason
  }
}
