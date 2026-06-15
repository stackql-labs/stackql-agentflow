//// Gate and Verdict - the Conductor's disposition over a proposed effect.
////
//// A Gate is a function from an Effect to a Verdict. The combinators (`when`,
//// `all_of`, `allow`, `deny`, `require_approval`) cover the common cases;
//// `custom` admits any Tier-2 function. Internally a gate may *abstain* (its
//// rule did not match); `decide` resolves an abstaining gate to `Deny`, so
//// nothing reaches the World without an explicit allow.

import agentflow/effect.{type Effect}

pub type Verdict {
  Allow
  Deny(reason: String)
  Transform(effect: Effect)
  Escalate(to: String)
}

type Decision {
  Decided(verdict: Verdict)
  Abstain
}

pub opaque type Gate {
  Gate(decide: fn(Effect) -> Decision)
}

pub fn allow() -> Gate {
  Gate(fn(_) { Decided(Allow) })
}

pub fn deny(reason reason: String) -> Gate {
  Gate(fn(_) { Decided(Deny(reason)) })
}

/// Require human approval, routing the effect to the named target. In an
/// autonomous run with no approver present this escalation halts the loop.
pub fn require_approval(to to: String) -> Gate {
  Gate(fn(_) { Decided(Escalate(to)) })
}

/// Rewrite the effect, e.g. tighten a parameter, then allow the rewritten form.
pub fn transform_with(rewrite rewrite: fn(Effect) -> Effect) -> Gate {
  Gate(fn(e) { Decided(Transform(rewrite(e))) })
}

/// A fully custom gate: any function from effect to verdict (Tier-2).
pub fn custom(decide decide: fn(Effect) -> Verdict) -> Gate {
  Gate(fn(e) { Decided(decide(e)) })
}

/// Apply the inner gate only when the predicate matches; otherwise abstain.
pub fn when(predicate predicate: fn(Effect) -> Bool, then then: Gate) -> Gate {
  Gate(fn(e) {
    case predicate(e) {
      True -> run(then, e)
      False -> Abstain
    }
  })
}

/// Evaluate gates in order, taking the first that does not abstain.
pub fn all_of(gates: List(Gate)) -> Gate {
  Gate(fn(e) { resolve_first(gates, e) })
}

fn resolve_first(gates: List(Gate), e: Effect) -> Decision {
  case gates {
    [] -> Abstain
    [gate, ..rest] ->
      case run(gate, e) {
        Decided(verdict) -> Decided(verdict)
        Abstain -> resolve_first(rest, e)
      }
  }
}

fn run(gate: Gate, e: Effect) -> Decision {
  gate.decide(e)
}

/// Resolve a gate to a concrete Verdict for an effect. An abstaining gate (no
/// rule matched) resolves to Deny: deny by default.
pub fn decide(gate: Gate, effect: Effect) -> Verdict {
  case run(gate, effect) {
    Decided(verdict) -> verdict
    Abstain -> Deny("no gate rule matched this effect")
  }
}

pub fn verdict_to_string(verdict: Verdict) -> String {
  case verdict {
    Allow -> "allow"
    Deny(_) -> "deny"
    Transform(_) -> "transform"
    Escalate(_) -> "escalate"
  }
}

pub fn verdict_detail(verdict: Verdict) -> String {
  case verdict {
    Allow -> ""
    Deny(reason) -> reason
    Transform(_) -> "effect rewritten by gate"
    Escalate(to) -> "approval required from " <> to
  }
}
