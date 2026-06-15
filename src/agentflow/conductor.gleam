//// Conductor - control: the gate, guardrails, evaluators, the cognitive-loop
//// driver, and the wiring to the Cognitive Ledger.
////
//// The driver runs observe -> reason -> gate -> act -> reflect until the `until`
//// condition. Every step is ledgered: the context shown to the Mind, the
//// proposal, the guardrail and evaluator results, the verdict, and the outcome.
//// The Mind's proposal only reaches the World after the gate approves it; a
//// denial is fed back as context and the loop adapts, while an escalation with
//// no approver present halts the loop. No path skips the gate or the ledger.

import agentflow/context
import agentflow/effect
import agentflow/eval.{type Evaluator, Reading}
import agentflow/gate.{type Gate, type Verdict, Allow, Deny, Escalate, Transform}
import agentflow/guardrail.{type Guardrail}
import agentflow/internal/json
import agentflow/ledger.{type Entry, type Ledger, type LedgerSpec}
import agentflow/loop.{type Until}
import agentflow/message.{ToolResult}
import agentflow/mind.{type Mind}
import agentflow/model.{Conclude, ProposeEffect}
import agentflow/prompt
import agentflow/world.{type World}
import gleam/list
import gleam/otp/actor

pub opaque type Conductor {
  Conductor(
    gate: Gate,
    guardrails: List(Guardrail),
    evaluators: List(Evaluator),
    ledger_spec: LedgerSpec,
  )
}

pub fn new(
  gate gate: Gate,
  guardrails guardrails: List(Guardrail),
  evaluators evaluators: List(Evaluator),
  ledger ledger_spec: LedgerSpec,
) -> Conductor {
  Conductor(gate, guardrails, evaluators, ledger_spec)
}

/// A run that reached a terminal condition. `goal_met` is true when the Mind
/// concluded, false when the turn budget was exhausted. `ledger` is the full
/// chain; `ledger_root` is its head hash (a parent references this for a child).
pub type Outcome {
  Outcome(
    answer: String,
    goal_met: Bool,
    turns_used: Int,
    ledger: List(Entry),
    ledger_root: String,
  )
}

/// A run halted by the Conductor: an unresolved escalation, a model failure, or
/// a failure to start the ledger. The ledger up to the halt is included.
pub type Halted {
  Halted(
    reason: String,
    turns_used: Int,
    ledger: List(Entry),
    ledger_root: String,
  )
}

/// Run a Mind under this Conductor toward a goal until the condition holds.
pub fn run(
  conductor c: Conductor,
  mind m: Mind,
  world w: World,
  goal goal: String,
  until until: Until,
) -> Result(Outcome, Halted) {
  case ledger.start(c.ledger_spec) {
    Error(error) ->
      Error(Halted(
        reason: "ledger failed to start: " <> start_error_to_string(error),
        turns_used: 0,
        ledger: [],
        ledger_root: ledger.genesis_hash,
      ))
    Ok(led) -> {
      let seeded = world.with_message(w, message.user(goal))
      drive(c, m, seeded, led, until, 0, 0.0)
    }
  }
}

fn drive(
  c: Conductor,
  m: Mind,
  w: World,
  led: Ledger,
  until: Until,
  turn: Int,
  cumulative_cost: Float,
) -> Result(Outcome, Halted) {
  case turn >= loop.max_turns(until) {
    True ->
      Ok(Outcome(
        answer: "turn budget reached without concluding",
        goal_met: False,
        turns_used: turn,
        ledger: ledger.snapshot(led),
        ledger_root: ledger.head(led),
      ))
    False -> {
      // observe: record exactly what the Mind is about to be shown.
      record(led, w, ledger.ContextAssembled(turn, snapshot_context(m, w)))
      // reason.
      case mind.propose(m, world.history(w)) {
        Error(model_error) -> {
          let reason = "model failure: " <> model.error_to_string(model_error)
          record(led, w, ledger.LoopHalted(turn, reason))
          Error(halted(led, reason, turn))
        }
        Ok(proposal) ->
          handle_proposal(c, m, w, led, until, turn, cumulative_cost, proposal)
      }
    }
  }
}

fn handle_proposal(
  c: Conductor,
  m: Mind,
  w: World,
  led: Ledger,
  until: Until,
  turn: Int,
  cumulative_cost: Float,
  proposal: model.Proposal,
) -> Result(Outcome, Halted) {
  case proposal {
    Conclude(answer, cost) -> {
      let new_cost = cumulative_cost +. cost
      let w = world.with_message(w, message.assistant(answer))
      record(led, w, ledger.Proposed(turn, conclude_record(answer, cost)))
      run_evaluators(c, led, w, turn, new_cost, cost)
      record(led, w, ledger.Concluded(turn, answer))
      Ok(Outcome(
        answer: answer,
        goal_met: True,
        turns_used: turn + 1,
        ledger: ledger.snapshot(led),
        ledger_root: ledger.head(led),
      ))
    }
    ProposeEffect(eff, rationale, cost) -> {
      let new_cost = cumulative_cost +. cost
      // The proposal becomes part of the transcript (and advances the turn).
      let w = world.with_message(w, message.assistant(rationale))
      record(led, w, ledger.Proposed(turn, effect_record(eff, rationale, cost)))
      run_evaluators(c, led, w, turn, new_cost, cost)
      case check_guardrails(c.guardrails, eff, led, w, turn) {
        Error(violation) -> {
          record(led, w, ledger.Quarantined(turn, violation))
          let w =
            world.with_tool_result(
              w,
              ToolResult(
                effect.capability(eff),
                "blocked by guardrail: " <> violation,
                True,
              ),
            )
          record(led, w, ledger.Denied(turn, violation))
          drive(c, m, w, led, until, turn + 1, new_cost)
        }
        Ok(Nil) -> {
          // gate: the disposition over the effect.
          let verdict = gate.decide(c.gate, eff)
          record(led, w, ledger.Reviewed(turn, verdict_record(verdict)))
          apply_verdict(c, m, w, led, until, turn, new_cost, eff, verdict)
        }
      }
    }
  }
}

fn apply_verdict(
  c: Conductor,
  m: Mind,
  w: World,
  led: Ledger,
  until: Until,
  turn: Int,
  cost: Float,
  eff: effect.Effect,
  verdict: Verdict,
) -> Result(Outcome, Halted) {
  case verdict {
    Allow -> perform_and_continue(c, m, w, led, until, turn, cost, eff)
    Transform(rewritten) ->
      perform_and_continue(c, m, w, led, until, turn, cost, rewritten)
    Deny(reason) -> {
      let w =
        world.with_tool_result(
          w,
          ToolResult(effect.capability(eff), "denied by gate: " <> reason, True),
        )
      record(led, w, ledger.Denied(turn, reason))
      drive(c, m, w, led, until, turn + 1, cost)
    }
    Escalate(to) -> {
      record(
        led,
        w,
        ledger.Quarantined(turn, "effect requires approval from " <> to),
      )
      let resolution = "no approver available in autonomous run"
      record(led, w, ledger.Escalated(turn, to, resolution))
      let reason =
        "halted: "
        <> effect.summary(eff)
        <> " escalated to "
        <> to
        <> " ("
        <> resolution
        <> ")"
      record(led, w, ledger.LoopHalted(turn, reason))
      Error(halted(led, reason, turn))
    }
  }
}

fn perform_and_continue(
  c: Conductor,
  m: Mind,
  w: World,
  led: Ledger,
  until: Until,
  turn: Int,
  cost: Float,
  eff: effect.Effect,
) -> Result(Outcome, Halted) {
  case world.perform(w, eff) {
    Error(world_error) -> {
      let detail = world.error_to_string(world_error)
      let w =
        world.with_tool_result(
          w,
          ToolResult(effect.capability(eff), detail, True),
        )
      record(
        led,
        w,
        ledger.Executed(turn, effect.capability(eff), detail, True),
      )
      drive(c, m, w, led, until, turn + 1, cost)
    }
    Ok(#(result, w)) -> {
      record(
        led,
        w,
        ledger.Executed(turn, result.tool, result.output, result.is_error),
      )
      drive(c, m, w, led, until, turn + 1, cost)
    }
  }
}

// --- ledgering helpers ------------------------------------------------------

fn record(led: Ledger, w: World, event: ledger.LedgerEvent) -> Nil {
  let _ = ledger.append(led, event, context.now(world.context(w)))
  Nil
}

fn snapshot_context(m: Mind, w: World) -> ledger.ContextSnapshot {
  let messages =
    list.map(world.history(w), fn(msg) {
      #(message.role_to_string(msg.role), msg.content)
    })
  ledger.ContextSnapshot(prompt.text(mind.system(m)), messages)
}

fn run_evaluators(
  c: Conductor,
  led: Ledger,
  w: World,
  turn: Int,
  cumulative: Float,
  last: Float,
) -> Nil {
  let reading = Reading(cumulative, last, turn)
  list.each(c.evaluators, fn(evaluator) {
    let signal = eval.run(evaluator, reading)
    record(
      led,
      w,
      ledger.Evaluated(
        turn,
        signal.name,
        signal.score,
        signal.flagged,
        signal.note,
      ),
    )
  })
}

fn check_guardrails(
  guardrails: List(Guardrail),
  eff: effect.Effect,
  led: Ledger,
  w: World,
  turn: Int,
) -> Result(Nil, String) {
  case guardrails {
    [] -> Ok(Nil)
    [g, ..rest] ->
      case guardrail.assess(g, eff) {
        Ok(Nil) -> {
          record(
            led,
            w,
            ledger.GuardrailChecked(
              turn,
              guardrail.category_to_string(guardrail.category(g)),
              guardrail.description(g),
              True,
              "ok",
            ),
          )
          check_guardrails(rest, eff, led, w, turn)
        }
        Error(reason) -> {
          record(
            led,
            w,
            ledger.GuardrailChecked(
              turn,
              guardrail.category_to_string(guardrail.category(g)),
              guardrail.description(g),
              False,
              reason,
            ),
          )
          Error(reason)
        }
      }
  }
}

fn conclude_record(answer: String, cost: Float) -> ledger.ProposalRecord {
  ledger.ProposalRecord(
    kind: "conclude",
    summary: answer,
    detail: json.object([#("cost_usd", json.float(cost))]),
  )
}

fn effect_record(
  eff: effect.Effect,
  rationale: String,
  cost: Float,
) -> ledger.ProposalRecord {
  ledger.ProposalRecord(
    kind: "effect:" <> effect.kind_to_string(effect.kind(eff)),
    summary: effect.summary(eff),
    detail: json.object([
      #("rationale", json.string(rationale)),
      #("cost_usd", json.float(cost)),
      #("effect", effect.to_json(eff)),
    ]),
  )
}

fn verdict_record(verdict: Verdict) -> ledger.VerdictRecord {
  ledger.VerdictRecord(
    gate.verdict_to_string(verdict),
    gate.verdict_detail(verdict),
  )
}

fn halted(led: Ledger, reason: String, turn: Int) -> Halted {
  Halted(
    reason: reason,
    turns_used: turn + 1,
    ledger: ledger.snapshot(led),
    ledger_root: ledger.head(led),
  )
}

fn start_error_to_string(error: actor.StartError) -> String {
  case error {
    actor.InitTimeout -> "init timeout"
    actor.InitFailed(reason) -> "init failed: " <> reason
    actor.InitExited(_) -> "init exited"
  }
}
