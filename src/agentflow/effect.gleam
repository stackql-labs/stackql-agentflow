//// Effect - the unit of actuation, reified as data.
////
//// Invariant 5: effects are data before they are actions. An Effect carries a
//// descriptor (kind, target capability, action, tags, payload) that is pure,
//// inspectable, and JSON-encodable. The gate inspects it and the ledger logs it
//// *before* anything is performed. Performing an Effect is a separate step,
//// carried out by the World by resolving the named capability - the descriptor
//// never holds a live function, so it cannot smuggle actuation past the gate.

import agentflow/internal/json.{type Json}
import gleam/list

pub type Kind {
  Read
  Mutation
  Delegation
  Custom(label: String)
}

pub opaque type Effect {
  Effect(
    kind: Kind,
    capability: String,
    action: String,
    summary: String,
    tags: List(String),
    payload: Json,
  )
}

/// The single general constructor. Capabilities provide thin wrappers (see
/// `read`, `mutation`) so callers rarely build effects by hand.
pub fn new(
  kind kind: Kind,
  capability capability: String,
  action action: String,
  summary summary: String,
  tags tags: List(String),
  payload payload: Json,
) -> Effect {
  Effect(kind, capability, action, summary, tags, payload)
}

pub fn read(
  capability capability: String,
  action action: String,
  summary summary: String,
  tags tags: List(String),
  payload payload: Json,
) -> Effect {
  Effect(Read, capability, action, summary, tags, payload)
}

pub fn mutation(
  capability capability: String,
  action action: String,
  summary summary: String,
  tags tags: List(String),
  payload payload: Json,
) -> Effect {
  Effect(Mutation, capability, action, summary, tags, payload)
}

pub fn kind(effect: Effect) -> Kind {
  effect.kind
}

pub fn capability(effect: Effect) -> String {
  effect.capability
}

pub fn action(effect: Effect) -> String {
  effect.action
}

pub fn summary(effect: Effect) -> String {
  effect.summary
}

pub fn tags(effect: Effect) -> List(String) {
  effect.tags
}

pub fn payload(effect: Effect) -> Json {
  effect.payload
}

pub fn is_read(effect: Effect) -> Bool {
  effect.kind == Read
}

pub fn is_mutation(effect: Effect) -> Bool {
  effect.kind == Mutation
}

pub fn is_delegation(effect: Effect) -> Bool {
  effect.kind == Delegation
}

/// Whether the effect is tagged with the given label, e.g. `"env:prod"`. Tags
/// are how gates and guardrails reason about an effect's blast radius.
pub fn touches(effect: Effect, tag tag: String) -> Bool {
  list.contains(effect.tags, tag)
}

pub fn kind_to_string(kind: Kind) -> String {
  case kind {
    Read -> "read"
    Mutation -> "mutation"
    Delegation -> "delegation"
    Custom(label) -> "custom:" <> label
  }
}

pub fn to_json(effect: Effect) -> Json {
  json.object([
    #("kind", json.string(kind_to_string(effect.kind))),
    #("capability", json.string(effect.capability)),
    #("action", json.string(effect.action)),
    #("summary", json.string(effect.summary)),
    #("tags", json.array(effect.tags, json.string)),
    #("payload", effect.payload),
  ])
}
