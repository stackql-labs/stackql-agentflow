# SURFACE.md - application contract and developer surface

Defines what an agentflow application provides, what the runtime guarantees, and the surface. This is the design target; the implementation must satisfy it.

## Application contract

An application provides a Mind (a model, a system prompt, and the tools it may propose), a World (the capabilities and context it perceives and acts on), a Conductor (a gate, guardrails, evaluators, and a ledger), a goal, and a termination condition.

The runtime guarantees the following. The Mind never actuates; only the Conductor actuates, and only Approved effects. Every proposed effect yields a Verdict and a ledger entry. The per-turn context shown to the Mind is in the ledger. The ledger is append-only and hash-chained. The loop terminates per the declared condition. Provider or model loss is survived when failover is declared.

The application may extend at Tier 2 with custom gates, guardrails, evaluators, effects, capabilities, and subagents, without bypassing any guarantee above.

## Tier 1 - scaffold (easy to learn)

The whole program is a declaration. No custom gate, effect, or capability is written.

```gleam
import agentflow
import agentflow/mind
import agentflow/conductor
import agentflow/world
import agentflow/model
import agentflow/prompt
import agentflow/gate
import agentflow/guardrail
import agentflow/effect
import agentflow/loop
import agentflow/capability/stackql

pub fn edgepilot(ctx: Context) -> Result(Outcome, Halted) {
  let m =
    mind.new(
      model: model.with_failover([
        model.frontier("claude-opus-4-8"),
        model.sovereign("llama-on-prem"),
      ]),
      system: prompt.system(
        "You are an edge SRE agent. Observe Cloudflare traffic. If it is elevated, "
        <> "propose a tighter rate limit and a log of the decision. Read freely; "
        <> "propose, never execute.",
      ),
      tools: [stackql.read_tool(), stackql.mutate_tool()],
    )

  let c =
    conductor.new(
      gate: gate.all_of([
        gate.when(effect.is_read, gate.allow),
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
    goal: "Tighten the Cloudflare rate limit if traffic is elevated, and log the decision.",
    until: loop.goal_met_or(turns: 6),
  )
}
```

## Tier 2 - extend (difficult to master)

Extension is supplying values, not editing the framework. Each extension passes through the same gate and ledger.

A custom gate or guardrail is a function over the effect descriptor returning a Verdict:

```gleam
let prod_gate =
  gate.when(
    fn(e) { effect.is_mutation(e) && effect.touches(e, tag: "env:prod") },
    gate.require_approval(to: "change-board"),
  )
```

A custom effect or capability is a typed descriptor plus an interpreter behind a capability:

```gleam
pub fn pagerduty() -> Capability {
  capability.new(name: "pagerduty", perform: fn(descriptor) {
    // interpret the descriptor; return a typed ToolResult or an error
  })
}
```

A foreign function is any language, sandboxed via WASM, exposed as a gated effect - never inline:

```gleam
let risk = foreign.call(lang: foreign.Wasm, module: "risk_score.wasm", input: resource_json)
```

## Multi-agent

A subagent is a full MWC instance, not a special object: its own Mind, its own Conductor (own gate and ledger), and a World the parent scopes to a subset of capabilities. Dispatch, coordination, and synthesis use primitives already defined.

Dispatch is a gated effect. The parent Mind proposes a delegation via `agent.delegate`; the parent Conductor gates it (which subagents are permitted, depth, fan-out, budget) and, on Approve, runs the child MWC as a supervised process. Coordination is `agentflow.all` or `agentflow.race` over those delegations - concurrent, isolated, gathered. Synthesis is the parent Mind reasoning over the gathered results, which enter its context as tool results and are themselves governed context.

```gleam
pub fn fleet_review(ctx: Context) -> Result(Report, Halted) {
  let orchestrator =
    mind.new(
      model: model.frontier("claude-opus-4-8"),
      system: prompt.system(
        "Coordinate one review subagent per cloud, then synthesise their findings. "
        <> "Propose remediations for review; do not execute them yourself.",
      ),
      tools: [agent.delegate_tool()],
    )

  let c =
    conductor.new(
      gate: gate.when(effect.is_delegation, gate.allow_subagents(["aws", "gcp"])),
      guardrails: [
        guardrail.max_depth(2),
        guardrail.max_fanout(3),
        guardrail.tree_budget(usd: 10.0),
      ],
      evaluators: [],
      ledger: ledger.hash_chained(),
    )

  // orchestrator reads only; each subagent receives a World scoped to one cloud's
  // read and mutate capabilities - least privilege by construction.
  let w = world.new(ctx, capabilities: [stackql.read_only()])

  agentflow.run(
    conductor: c,
    mind: orchestrator,
    world: w,
    goal: "Review every connected cloud for idle spend and over-permissioned roles; propose gated remediations.",
    until: loop.goal_met_or(turns: 8),
  )
}
```

Governance composes with the tree: each subagent cannot exceed what its own Conductor allows, the parent gates whether it was dispatched and what it may do with the result, and the parent ledger references each child ledger so the whole run is one walkable audit trail. A subagent's output is treated as governed context, since a manipulated subagent is an injection vector into the parent.

## The line

Tier 1 is configuration. Tier 2 is values you pass in, including subagents. Neither edits framework internals, and neither can skip the Conductor. The easy path is declarative, the hard path is open, and both are governed - single agent or whole tree. That is the contract.
