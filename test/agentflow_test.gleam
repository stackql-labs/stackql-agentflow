//// Tests for the MWC skeleton. Every invariant gets at least one test:
////  - an Allowed read performs and is logged;
////  - a mutation Escalates and the unresolved escalation halts the loop, logged;
////  - the ledger hash-chain verifies and detects tampering (altered entry and
////    broken link);
////  - the per-turn context shown to the Mind appears in the ledger;
////  - the loop terminates on the `until` condition;
////  - a Tier-2 custom gate (prod_gate) governs through the same gate+ledger path;
////  - `agentflow.run` is effect-composable (the delegation seam).
////
//// The model is the deterministic scripted fake, so every run is reproducible.

import agentflow
import agentflow/agent
import agentflow/capability/stackql
import agentflow/conductor
import agentflow/context
import agentflow/effect
import agentflow/eval
import agentflow/example
import agentflow/gate
import agentflow/ledger
import agentflow/loop
import agentflow/mind
import agentflow/model
import agentflow/prompt
import agentflow/world
import gleam/list
import gleam/string
import gleeunit
import gleeunit/should

pub fn main() -> Nil {
  gleeunit.main()
}

// --- shared fixtures --------------------------------------------------------

fn test_context() -> context.Context {
  context.new(
    provenance: "test-run",
    clock: context.fixed_clock(at: 1_700_000_000),
  )
}

fn scripted_mind(script: List(model.Proposal)) -> mind.Mind {
  mind.new(
    model: model.scripted("test", script),
    system: prompt.system("test system prompt"),
    tools: [stackql.read_tool(), stackql.mutate_tool()],
  )
}

fn read_proposal() -> model.Proposal {
  model.ProposeEffect(
    stackql.read(
      provider: "cloudflare",
      query: "select requests_per_min from traffic",
      tags: [],
    ),
    "checking traffic",
    0.1,
  )
}

fn mutate_proposal(tags: List(String)) -> model.Proposal {
  model.ProposeEffect(
    stackql.mutate(
      provider: "cloudflare",
      statement: "update rate_limit set rpm = 100",
      tags: tags,
    ),
    "tightening rate limit",
    0.2,
  )
}

fn conclude(answer: String) -> model.Proposal {
  model.Conclude(answer, 0.0)
}

fn read_then_escalate_conductor() -> conductor.Conductor {
  conductor.new(
    gate: gate.all_of([
      gate.when(effect.is_read, gate.allow()),
      gate.when(effect.is_mutation, gate.require_approval(to: "edge-oncall")),
    ]),
    guardrails: [],
    evaluators: [eval.cost(usd: 5.0)],
    ledger: ledger.hash_chained(),
  )
}

fn any_event(
  entries: List(ledger.Entry),
  predicate: fn(ledger.LedgerEvent) -> Bool,
) -> Bool {
  list.any(entries, fn(entry) { predicate(entry.event) })
}

// --- an Allowed read performs and is logged ---------------------------------

pub fn allowed_read_performs_and_is_logged_test() {
  let result =
    agentflow.run(
      conductor: read_then_escalate_conductor(),
      mind: scripted_mind([read_proposal(), conclude("done")]),
      world: world.new(test_context(), [stackql.cloudflare()]),
      goal: "observe traffic",
      until: loop.goal_met_or(turns: 6),
    )

  let outcome = should.be_ok(result)
  outcome.answer |> should.equal("done")
  outcome.goal_met |> should.be_true

  // the read was reviewed Allow and executed with the canned row
  any_event(outcome.ledger, fn(event) {
    case event {
      ledger.Reviewed(_, record) -> record.verdict == "allow"
      _ -> False
    }
  })
  |> should.be_true

  any_event(outcome.ledger, fn(event) {
    case event {
      ledger.Executed(_, "stackql", output, False) ->
        string.contains(output, "elevated")
      _ -> False
    }
  })
  |> should.be_true

  // the chain is intact
  ledger.verify(outcome.ledger) |> should.equal(Ok(Nil))
}

// --- a mutation Escalates and the halt is logged ----------------------------

pub fn mutation_escalates_and_halts_test() {
  let result =
    agentflow.run(
      conductor: read_then_escalate_conductor(),
      mind: scripted_mind([mutate_proposal([])]),
      world: world.new(test_context(), [stackql.cloudflare()]),
      goal: "tighten the rate limit",
      until: loop.goal_met_or(turns: 6),
    )

  let halted = should.be_error(result)
  string.contains(halted.reason, "escalated") |> should.be_true
  string.contains(halted.reason, "edge-oncall") |> should.be_true

  // the escalation and the halt are both in the ledger
  any_event(halted.ledger, fn(event) {
    case event {
      ledger.Escalated(_, "edge-oncall", _) -> True
      _ -> False
    }
  })
  |> should.be_true

  any_event(halted.ledger, fn(event) {
    case event {
      ledger.LoopHalted(_, _) -> True
      _ -> False
    }
  })
  |> should.be_true

  // nothing was executed
  any_event(halted.ledger, fn(event) {
    case event {
      ledger.Executed(..) -> True
      _ -> False
    }
  })
  |> should.be_false

  ledger.verify(halted.ledger) |> should.equal(Ok(Nil))
}

// --- the hash-chain verifies and detects tampering --------------------------

fn sample_ledger() -> List(ledger.Entry) {
  let result =
    agentflow.run(
      conductor: read_then_escalate_conductor(),
      mind: scripted_mind([read_proposal(), read_proposal(), conclude("ok")]),
      world: world.new(test_context(), [stackql.cloudflare()]),
      goal: "observe",
      until: loop.goal_met_or(turns: 6),
    )
  let outcome = should.be_ok(result)
  outcome.ledger
}

pub fn ledger_chain_verifies_test() {
  ledger.verify(sample_ledger()) |> should.equal(Ok(Nil))
}

pub fn ledger_detects_altered_entry_test() {
  let tampered =
    list.map(sample_ledger(), fn(entry) {
      case entry.event {
        ledger.Executed(turn, tool, _output, is_error) ->
          ledger.Entry(
            ..entry,
            event: ledger.Executed(turn, tool, "TAMPERED", is_error),
          )
        _ -> entry
      }
    })

  let detected = case ledger.verify(tampered) {
    Error(ledger.HashMismatch(_)) -> True
    _ -> False
  }
  detected |> should.be_true
}

pub fn ledger_detects_broken_link_test() {
  let tampered =
    list.index_map(sample_ledger(), fn(entry, index) {
      case index == 1 {
        True -> ledger.Entry(..entry, previous_hash: "0000")
        False -> entry
      }
    })

  let detected = case ledger.verify(tampered) {
    Error(ledger.BrokenLink(_)) -> True
    _ -> False
  }
  detected |> should.be_true
}

// --- the per-turn context appears in the ledger -----------------------------

pub fn per_turn_context_is_ledgered_test() {
  let result =
    agentflow.run(
      conductor: read_then_escalate_conductor(),
      mind: scripted_mind([read_proposal(), conclude("done")]),
      world: world.new(test_context(), [stackql.cloudflare()]),
      goal: "observe the cloudflare traffic",
      until: loop.goal_met_or(turns: 6),
    )
  let outcome = should.be_ok(result)

  let snapshot =
    list.find_map(outcome.ledger, fn(entry) {
      case entry.event {
        ledger.ContextAssembled(_, snapshot) -> Ok(snapshot)
        _ -> Error(Nil)
      }
    })
  let snapshot = should.be_ok(snapshot)

  // the system prompt the Mind was shown is in the ledger
  snapshot.system_prompt |> should.equal("test system prompt")

  // the user goal the Mind was shown is in the ledger
  list.any(snapshot.messages, fn(pair) {
    let #(role, content) = pair
    role == "user" && string.contains(content, "cloudflare traffic")
  })
  |> should.be_true
}

// --- the loop terminates on `until` -----------------------------------------

pub fn loop_terminates_on_until_test() {
  // a Mind that never concludes; the turn budget must stop the loop
  let result =
    agentflow.run(
      conductor: read_then_escalate_conductor(),
      mind: scripted_mind(list.repeat(read_proposal(), 8)),
      world: world.new(test_context(), [stackql.cloudflare()]),
      goal: "observe forever",
      until: loop.goal_met_or(turns: 3),
    )
  let outcome = should.be_ok(result)
  outcome.turns_used |> should.equal(3)
  outcome.goal_met |> should.be_false
}

// --- a Tier-2 custom gate governs through the same path ----------------------

pub fn tier2_custom_gate_governs_test() {
  // example.governed_change composes the passed-in prod_gate; a production
  // mutation must escalate to the change board through the same gate+ledger.
  let generation = model.scripted("changer", [mutate_proposal(["env:prod"])])

  let result = example.governed_change(test_context(), generation)

  let halted = should.be_error(result)
  string.contains(halted.reason, "change-board") |> should.be_true

  any_event(halted.ledger, fn(event) {
    case event {
      ledger.Escalated(_, "change-board", _) -> True
      _ -> False
    }
  })
  |> should.be_true

  ledger.verify(halted.ledger) |> should.equal(Ok(Nil))
}

// also prove the Tier-1 declarative example runs end to end
pub fn tier1_edgepilot_runs_test() {
  let generation =
    model.scripted("edge", [read_proposal(), conclude("rate limit tightened")])

  let result = example.edgepilot(test_context(), generation)
  let outcome = should.be_ok(result)
  outcome.goal_met |> should.be_true
}

// --- model failover ---------------------------------------------------------

pub fn model_failover_survives_primary_loss_test() {
  // an unwired frontier model fails over to a working scripted model
  let failover_model =
    model.with_failover([
      model.frontier("claude-opus-4-8"),
      model.scripted("backup", [conclude("served by backup")]),
    ])
  let m =
    mind.new(model: failover_model, system: prompt.system("test"), tools: [])

  let result =
    agentflow.run(
      conductor: read_then_escalate_conductor(),
      mind: m,
      world: world.new(test_context(), [stackql.cloudflare()]),
      goal: "answer",
      until: loop.goal_met_or(turns: 2),
    )
  let outcome = should.be_ok(result)
  outcome.answer |> should.equal("served by backup")
}

// --- `agentflow.run` is effect-composable (the delegation seam) --------------

pub fn run_is_effect_composable_test() {
  // a child MWC, run as a Capability behind a delegation effect
  let child_mind = scripted_mind([conclude("child done")])
  let child_conductor =
    conductor.new(
      gate: gate.allow(),
      guardrails: [],
      evaluators: [],
      ledger: ledger.hash_chained(),
    )
  let child_world = world.new(test_context(), [stackql.cloudflare()])

  let subagent =
    agent.subagent_capability(
      name: "subagent",
      conductor: child_conductor,
      mind: child_mind,
      world: child_world,
      goal: "child goal",
      until: loop.goal_met_or(turns: 2),
    )

  // the parent proposes a delegation effect, the parent gate allows delegations,
  // and the parent performs it - running the child through the effect path
  let delegation =
    agent.delegation(
      mind: child_mind,
      world: child_world,
      goal: "child goal",
      until: loop.goal_met_or(turns: 2),
    )
  let parent_mind =
    mind.new(
      model: model.scripted("parent", [
        model.ProposeEffect(delegation, "delegate to subagent", 0.0),
        conclude("parent done"),
      ]),
      system: prompt.system("orchestrator"),
      tools: [],
    )
  let parent_conductor =
    conductor.new(
      gate: gate.when(effect.is_delegation, gate.allow()),
      guardrails: [],
      evaluators: [],
      ledger: ledger.hash_chained(),
    )
  let parent_world = world.new(test_context(), [subagent])

  let result =
    agentflow.run(
      conductor: parent_conductor,
      mind: parent_mind,
      world: parent_world,
      goal: "coordinate one subagent",
      until: loop.goal_met_or(turns: 4),
    )

  let outcome = should.be_ok(result)
  outcome.answer |> should.equal("parent done")

  // the child ran via the effect path: the parent ledger records the delegation
  // executing, carrying the child's answer and a reference to its ledger root
  any_event(outcome.ledger, fn(event) {
    case event {
      ledger.Executed(_, "subagent", output, False) ->
        string.contains(output, "child done")
        && string.contains(output, "child_ledger_root=")
      _ -> False
    }
  })
  |> should.be_true

  ledger.verify(outcome.ledger) |> should.equal(Ok(Nil))
}

/// PENDING (session two): full subagent delegation - the parent Mind proposing
/// a delegation, the parent gate governing dispatch (which subagents, depth,
/// fanout, budget), the child running with a least-privilege World and its own
/// ledger, and the parent ledger entry referencing the child ledger root. This
/// function is intentionally not collected (no `_test` suffix); it documents the
/// seam that `run_is_effect_composable_test` already exercises the foundation of.
pub fn pending_full_delegation_scenario() -> Nil {
  let eff =
    agent.delegation(
      mind: scripted_mind([conclude("noop")]),
      world: world.new(test_context(), []),
      goal: "sub-goal",
      until: loop.goal_met_or(turns: 1),
    )
  let _ = effect.is_delegation(eff)
  Nil
}
