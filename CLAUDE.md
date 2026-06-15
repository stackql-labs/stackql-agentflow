# CLAUDE.md - agentflow

Build guidance for Claude Code. Read this and SURFACE.md before writing code. The "Invariants" section is binding.

## Mental model: MWC

agentflow is a functional agentic harness on Gleam/BEAM, organised as Mind-World-Conductor.

Mind is reasoning: a generation model, a system prompt, prompt templates, and inference over the running message history. The Mind proposes; it never actuates.

World is context and actuation: messages, data reads, MCP tools, control-plane targets, and the tool results that flow back into the transcript. What the Mind perceives and what gets acted on.

Conductor is control: the gate, guardrails, evaluators, the cognitive-loop driver, and the Cognitive Ledger. It takes the Mind's proposals, gates and logs them, actuates the approved ones in the World, and drives the loop.

The cognitive loop is observe -> reason -> gate -> act -> reflect, until a declared termination condition.

Multi-agent is recursive MWC. A subagent is a full Mind-World-Conductor instance with its own gate and ledger, dispatched by the parent's Conductor as a gated effect, given a World scoped to a subset of capabilities. Coordination is concurrent gathering of subagent results; synthesis is the parent Mind reasoning over them.

## Invariants (binding)

1. Mind proposes, Conductor disposes, World actuates only through approved effects. No path from reasoning to the world skips the Conductor's gate.
2. Every proposed effect produces a Verdict (Allow, Deny, Transform, Escalate) and a ledger entry, whether performed or refused.
3. Context is a ledgered surface. What the Mind is shown each turn - system prompt, history, tool results, retrieved data, subagent output - is recorded alongside the proposal it produced.
4. The Cognitive Ledger is append-only and hash-chained: each entry carries the sha256 of the previous. Never log selectively.
5. Effects are data before they are actions. Reify, inspect, gate, log, then perform.
6. Capability passing for all outside contact: model, network, clock, storage, tools. No module reaches the world except through a capability.
7. Delegation is a gated effect. Dispatching a subagent passes the same gate and ledger as any actuation; the subagent's World is scoped to a subset of the parent's capabilities (least privilege); and the parent's ledger entry references the child's ledger root, so the agent tree is one walkable audit trail.

## Surface: easy to learn, difficult to master

Two tiers; the full contract is in SURFACE.md.

Tier 1, scaffold: declare a Mind, a World, a Conductor, and a goal using built-in gates, guardrails, and tools, then run the loop. No custom code.

Tier 2, extend: supply custom gates, guardrails, evaluators, effects, capabilities, and subagents - including foreign functions in any language, sandboxed - as values. Extension never bypasses an invariant.

Keep Tier 1 trivial and Tier 2 unrestricted. A change that makes the simple case harder, or lets an extension skip the gate or the ledger, is wrong.

## Framework primitives

Mind: `model.frontier(id)`, `model.sovereign(id)`, `model.with_failover([..])`, `prompt.system(text)`, `prompt.template(text, vars)`, `mind.new(model, system, tools)`.

World: `world.new(ctx, capabilities)`, `history` (Conductor-maintained transcript of user / assistant / tool_result), `tool_result`.

Conductor: `gate` and `Verdict` (Allow, Deny, Transform, Escalate); `guardrail.ethical|policy|operational|semantic|epistemic(rule)`; `eval.faithfulness|safety|cost(...)`; `ledger.hash_chained()`; `conductor.new(gate, guardrails, evaluators, ledger)`; `loop.goal_met_or(turns)`; `agentflow.run(conductor, mind, world, goal, until)`.

Multi-agent: `agent.delegate(mind, world, goal, until)` returns an `Effect(Outcome)` - a gated subagent dispatch; `agentflow.all([effect, ..])` and `agentflow.race([effect, ..])` coordinate concurrent effects (including delegations) over supervised processes; `guardrail.max_depth(n)`, `guardrail.max_fanout(n)`, `guardrail.tree_budget(usd)` bound the agent tree.

`agentflow.run` is effect-composable: running a Mind under a Conductor is itself expressible as an Effect, so `agent.delegate` is "run a child MWC as a gated effect," not a special path.

Verdict path: Proposed -> Reviewing -> { Approved -> Executed } or { Violation -> Quarantined -> Escalated | Denied }. Every transition is a ledger entry.

## Gleam conventions

Errors are values via `Result`; no `panic`, no `todo` in shipped paths. Sequence with `use`. Make `Effect`, `Ledger`, `Context`, `Mind`, and `Conductor` opaque so the invariants cannot be constructed around. Polymorphism is capability records, not typeclasses. Long-lived things (the ledger, running loops, subagents) are `gleam_otp` actors under a supervisor. Core types serialise to JSON. `gleam format` clean, `gleam test` green, no warnings.

## Repository layout

```
src/
  agentflow.gleam            public API: run, done, all, race; re-exports
  agentflow/
    mind.gleam               Mind: model, system prompt, tools
    world.gleam              World: context, capabilities, messages
    conductor.gleam          Conductor: gate, guardrails, evaluators, loop, ledger wiring
    agent.gleam              delegation (subagent dispatch) and coordination
    effect.gleam             Effect (opaque), Plane, descriptor, constructors
    gate.gleam               Gate, Verdict, policy combinators
    guardrail.gleam          guardrail categories, tree bounds
    eval.gleam               evaluators
    ledger.gleam             Cognitive Ledger (hash-chained, supervised actor)
    loop.gleam               cognitive-loop terminators / drivers
    prompt.gleam             system prompts, templates
    model.gleam              generation capability, failover
    message.gleam            Message, Role, History, ToolResult
    context.gleam            Context: provenance, capabilities, gate
    capability/
      stackql.gleam          StackQL read/mutate tools (World)
      mcp.gleam              vendored MCP tool capability
      foreign.gleam          Tier-2 sandboxed any-language (WASM) effect
test/
  agentflow_test.gleam
gleam.toml
README.md
CLAUDE.md
SURFACE.md
DESIGN.md
```

## Build and test

Target erlang/BEAM, not JavaScript. Commands: `gleam build`, `gleam test`, `gleam format`, `gleam run`. Deps: `gleam_stdlib`, `gleam_otp`, `gleam_erlang`, `gleam_json`, `gleam_crypto` (ledger chain), and `gleeunit` (dev). The model capability is faked deterministically in tests; StackQL, MCP, and other capabilities are stubs behind their interfaces until wired.

## What not to do

No GUI - this is a library, a DSL, and a CLI. No hardcoded model or provider. No execution path that skips the gate, the ledger, or the context-ledgering. No `gleam/dynamic` except at the JSON boundary. Do not make Tier 1 require custom code, do not give Tier 2 a way around the invariants, and do not let a subagent inherit the parent's full capability set by default.
