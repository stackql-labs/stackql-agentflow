//// Loop terminators - the declared condition under which the cognitive loop
//// stops. The loop always stops when the Mind concludes; `Until` bounds the
//// maximum number of turns. `goal_met_or` and `turns` differ in intent (stop
//// early on goal vs. a hard turn budget); richer goal predicates land later.

pub opaque type Until {
  Until(max_turns: Int)
}

/// Stop when the goal is met (the Mind concludes), or after `turns` turns.
pub fn goal_met_or(turns turns: Int) -> Until {
  Until(turns)
}

/// Run up to `n` turns (stopping earlier if the Mind concludes).
pub fn turns(n: Int) -> Until {
  Until(n)
}

pub fn max_turns(until: Until) -> Int {
  until.max_turns
}
