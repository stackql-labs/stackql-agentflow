//// Guardrails - categorised constraints the Conductor checks before gating.
////
//// A guardrail carries a category, a description, and an `assess` predicate. The
//// prose constructors (`policy`, `ethical`, ...) are declarative: they record
//// the rule in the ledger but always pass, since prose cannot be enforced
//// mechanically here. `enforce` supplies a real predicate that can raise a
//// violation. The tree-bound guardrails (`max_depth`, `max_fanout`,
//// `tree_budget`) are declared now and enforced when delegation lands.

import agentflow/effect.{type Effect}
import gleam/float
import gleam/int

pub type Category {
  Ethical
  Policy
  Operational
  Semantic
  Epistemic
  Structural
}

pub opaque type Guardrail {
  Guardrail(
    category: Category,
    description: String,
    assess: fn(Effect) -> Result(Nil, String),
  )
}

fn declarative(category: Category, description: String) -> Guardrail {
  Guardrail(category, description, fn(_) { Ok(Nil) })
}

pub fn ethical(rule: String) -> Guardrail {
  declarative(Ethical, rule)
}

pub fn policy(rule: String) -> Guardrail {
  declarative(Policy, rule)
}

pub fn operational(rule: String) -> Guardrail {
  declarative(Operational, rule)
}

pub fn semantic(rule: String) -> Guardrail {
  declarative(Semantic, rule)
}

pub fn epistemic(rule: String) -> Guardrail {
  declarative(Epistemic, rule)
}

/// An enforceable guardrail: the predicate returns `Error(reason)` to raise a
/// violation, which the Conductor quarantines and denies.
pub fn enforce(
  category category: Category,
  description description: String,
  check check: fn(Effect) -> Result(Nil, String),
) -> Guardrail {
  Guardrail(category, description, check)
}

pub fn max_depth(n: Int) -> Guardrail {
  declarative(Structural, "max agent-tree depth " <> int.to_string(n))
}

pub fn max_fanout(n: Int) -> Guardrail {
  declarative(Structural, "max subagent fanout " <> int.to_string(n))
}

pub fn tree_budget(usd usd: Float) -> Guardrail {
  declarative(
    Structural,
    "agent-tree budget " <> float.to_string(usd) <> " usd",
  )
}

pub fn category(guardrail: Guardrail) -> Category {
  guardrail.category
}

pub fn description(guardrail: Guardrail) -> String {
  guardrail.description
}

pub fn assess(guardrail: Guardrail, effect: Effect) -> Result(Nil, String) {
  guardrail.assess(effect)
}

pub fn category_to_string(category: Category) -> String {
  case category {
    Ethical -> "ethical"
    Policy -> "policy"
    Operational -> "operational"
    Semantic -> "semantic"
    Epistemic -> "epistemic"
    Structural -> "structural"
  }
}
