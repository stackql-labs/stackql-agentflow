//// Evaluators - per-turn assessments that produce ledgered signals.
////
//// `cost` is functional: it accumulates model-reported cost and flags a breach
//// of the budget. `faithfulness` and `safety` are declarative placeholders that
//// emit a neutral, logged signal until scored for real. Each evaluator reads a
//// `Reading` of the turn and returns a `Signal` the Conductor records.

pub type Kind {
  Faithfulness
  Safety
  Cost
}

pub type Signal {
  Signal(name: String, kind: Kind, score: Float, flagged: Bool, note: String)
}

pub type Reading {
  Reading(cumulative_cost_usd: Float, last_cost_usd: Float, turn: Int)
}

pub opaque type Evaluator {
  Evaluator(name: String, kind: Kind, assess: fn(Reading) -> Signal)
}

/// A budget evaluator: flags the turn when cumulative cost exceeds `usd`.
pub fn cost(usd budget: Float) -> Evaluator {
  Evaluator("cost", Cost, fn(reading) {
    let flagged = reading.cumulative_cost_usd >. budget
    Signal(
      name: "cost",
      kind: Cost,
      score: reading.cumulative_cost_usd,
      flagged: flagged,
      note: case flagged {
        True -> "cumulative cost exceeds budget"
        False -> "within budget"
      },
    )
  })
}

pub fn faithfulness() -> Evaluator {
  Evaluator("faithfulness", Faithfulness, fn(_) {
    Signal(
      "faithfulness",
      Faithfulness,
      1.0,
      False,
      "declarative: not scored in skeleton",
    )
  })
}

pub fn safety() -> Evaluator {
  Evaluator("safety", Safety, fn(_) {
    Signal("safety", Safety, 1.0, False, "declarative: not scored in skeleton")
  })
}

pub fn run(evaluator: Evaluator, reading: Reading) -> Signal {
  evaluator.assess(reading)
}

pub fn kind_to_string(kind: Kind) -> String {
  case kind {
    Faithfulness -> "faithfulness"
    Safety -> "safety"
    Cost -> "cost"
  }
}
