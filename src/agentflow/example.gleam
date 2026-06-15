//// Worked examples from SURFACE.md.
////
//// `edgepilot` is the Tier-1 scaffold: a whole program as a declaration, using
//// only built-in gates, guardrails, evaluators, and tools. `prod_gate` and
//// `governed_change` are the Tier-2 extension: a custom gate passed in as a
//// value that still routes through the same gate and ledger.
////
//// The one refinement over SURFACE's listing: the generation model is passed in
//// as a capability rather than hardcoded, honouring capability-passing
//// (invariant 6). Production passes `model.with_failover([frontier, sovereign])`;
//// tests pass a deterministic scripted model, so the loop is reproducible.

import agentflow
import agentflow/capability/stackql
import agentflow/conductor.{type Halted, type Outcome}
import agentflow/context.{type Context}
import agentflow/effect
import agentflow/eval
import agentflow/gate.{type Gate}
import agentflow/guardrail
import agentflow/ledger
import agentflow/loop
import agentflow/mind
import agentflow/model.{type Model}
import agentflow/prompt
import agentflow/world

/// Tier 1 - scaffold. No custom gate, effect, or capability is written.
pub fn edgepilot(ctx: Context, generation: Model) -> Result(Outcome, Halted) {
  let m =
    mind.new(
      model: generation,
      system: prompt.system(
        "You are an edge SRE agent. Observe Cloudflare traffic. If it is "
        <> "elevated, propose a tighter rate limit and a log of the decision. "
        <> "Read freely; propose, never execute.",
      ),
      tools: [stackql.read_tool(), stackql.mutate_tool()],
    )

  let c =
    conductor.new(
      gate: gate.all_of([
        gate.when(effect.is_read, gate.allow()),
        gate.when(effect.is_mutation, gate.require_approval(to: "edge-oncall")),
      ]),
      guardrails: [guardrail.policy("never widen a rate limit, only tighten")],
      evaluators: [eval.cost(usd: 2.0)],
      ledger: ledger.hash_chained(),
    )

  let w = world.new(ctx, capabilities: [stackql.cloudflare()])

  agentflow.run(
    conductor: c,
    mind: m,
    world: w,
    goal: "Tighten the Cloudflare rate limit if traffic is elevated, and log "
      <> "the decision.",
    until: loop.goal_met_or(turns: 6),
  )
}

/// Tier 2 - a custom gate as a value: production mutations require approval.
pub fn prod_gate() -> Gate {
  gate.when(
    fn(e) { effect.is_mutation(e) && effect.touches(e, tag: "env:prod") },
    gate.require_approval(to: "change-board"),
  )
}

/// Tier 2 - the same scaffold, governed by the passed-in custom gate. A
/// production mutation escalates; a non-production mutation is allowed. The
/// custom gate routes through the identical gate-and-ledger path.
pub fn governed_change(
  ctx: Context,
  generation: Model,
) -> Result(Outcome, Halted) {
  let m =
    mind.new(
      model: generation,
      system: prompt.system(
        "You are a change agent. Propose infrastructure changes; production "
        <> "changes must be approved.",
      ),
      tools: [stackql.mutate_tool()],
    )

  let c =
    conductor.new(
      gate: gate.all_of([
        gate.when(effect.is_read, gate.allow()),
        prod_gate(),
        gate.when(effect.is_mutation, gate.allow()),
      ]),
      guardrails: [guardrail.operational("changes must be reversible")],
      evaluators: [eval.safety()],
      ledger: ledger.hash_chained(),
    )

  let w = world.new(ctx, capabilities: [stackql.cloudflare()])

  agentflow.run(
    conductor: c,
    mind: m,
    world: w,
    goal: "Apply the requested change, escalating production changes.",
    until: loop.goal_met_or(turns: 4),
  )
}
