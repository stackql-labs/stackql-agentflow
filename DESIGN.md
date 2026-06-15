# DESIGN.md - agentflow skeleton

This records the decisions behind the session-one skeleton: the Effect encoding,
the effect-composable `run` seam, the deterministic-model approach, the ledger
event model, and the deliberate deviations from SURFACE.md. CLAUDE.md's
invariants and SURFACE.md's contract are the spec; this is how the skeleton
realises them.

## What this session built

The Mind-World-Conductor core, end to end, for a single agent:

- Mind: model capability, system prompt, declared tools (`mind`, `model`,
  `prompt`).
- World: context, capabilities, and the running transcript, with `perform`
  resolving an approved effect to a capability (`world`, `context`, `capability`,
  `message`).
- Conductor: gate and Verdict, guardrails, evaluators, the loop driver, and the
  hash-chained Cognitive Ledger as a supervised actor (`conductor`, `gate`,
  `guardrail`, `eval`, `loop`, `ledger`).
- Effect as reified data (`effect`), the public entry point (`agentflow`), the
  delegation seam (`agent`), fake/stub capabilities (`capability/stackql`,
  `capability/mcp`, `capability/foreign`), and the two worked examples
  (`example`).

`gleam test` is green (11 tests), `gleam format --check` is clean, zero warnings.

## Effect encoding: descriptor + interpreter + capability passing

An `Effect` is an opaque record carrying only data:

```
Effect(kind, capability, action, summary, tags, payload: Json)
```

- `kind` is `Read | Mutation | Delegation | Custom(label)`. The gate predicates
  (`is_read`, `is_mutation`, `is_delegation`, `touches(tag)`) read it.
- `capability` is the name of the interpreter that will perform the effect.
- `action`, `summary`, `tags`, `payload` describe the effect for gating and
  logging. `to_json` serialises the whole descriptor.

The descriptor holds no function. The interpreter lives elsewhere, in a
`Capability`:

```
Capability(name, perform: fn(Effect) -> Result(ToolResult, CapabilityError))
```

`world.perform(world, effect)` resolves `effect.capability` against the World's
capability set by name, calls that capability's `perform`, and folds the
`ToolResult` back into the transcript. This is the "tagged descriptor +
interpreter + capability passing" design:

- The tag is the descriptor (data).
- The interpreter is a capability the World was explicitly given.
- An effect reaches the world only by name resolution, and only after the gate
  has approved the descriptor.

Why separate them. Invariant 5 says effects are data before they are actions, and
invariant 1 says no path from reasoning to the world skips the gate. Because an
Effect cannot carry a live closure, a Mind cannot smuggle actuation past the
Conductor: the only way to act is to be approved and then resolved against a
capability in the World. The descriptor is reified, inspected, gated, and logged;
only then is it performed.

JSON boundary. Only encoding is needed this session (the ledger serialises
proposals and effects), so `effect.to_json` and the ledger encoders are present
and `gleam/dynamic` is not used anywhere. A real model's tool-call JSON would be
decoded into an Effect at that boundary in a later session; the descriptor shape
is already the decode target.

## The effect-composable run seam

`agentflow.run(conductor, mind, world, goal, until) -> Result(Outcome, Halted)`
is an ordinary function. It is effect-composable because running a child MWC can
be wrapped inside a `Capability.perform`. `agent.subagent_capability` is exactly
that wrapper: a capability whose `perform` calls `agentflow.run` on a child and
returns the child's answer plus its ledger root (head hash).

So a delegation is "a capability whose perform runs a child run", reached through
the same gated, name-resolved path as any actuation. The pieces shipped:

- `agent.delegation(mind, world, goal, until) -> Effect` reifies a delegation as
  an inspectable, gateable descriptor (sub-goal, child model, turn budget, and
  the names of the capabilities the child World is scoped to). Pure data.
- `agent.subagent_capability(...)` is the run-as-effect interpreter, proven by
  `run_is_effect_composable_test`: the parent proposes a delegation effect, the
  parent gate allows delegations, the parent performs it, the child runs, and the
  child's answer and ledger root flow back into the parent transcript and ledger.

The `Outcome` returns `ledger_root`, so a parent ledger entry referencing a child
root (invariant 7) is a string away. Session two adds the ergonomic dispatch on
top of this seam: a parent-Mind delegate tool, least-privilege World scoping,
`agentflow.all` / `race` coordination, and enforcement of the tree-bound
guardrails. None of that requires changing the loop, which is the point of the
seam. The pending scenario is documented in `pending_full_delegation_scenario`
(not collected as a test).

## Deterministic model

The only working generator is `model.scripted(id, [Proposal])`, clearly marked as
a fake. It returns proposals keyed by the number of `Assistant` messages already
in the history. The Conductor appends exactly one `Assistant` message per turn
(the proposal's rationale or answer), so turn N reads `script[N]`. Tool results
are `Tool`-role messages and do not advance the counter. The function is
stateless and reproducible: no actor, no RNG, no clock read. Running off the end
of the script yields `GenerationExhausted`.

`model.frontier(id)` and `model.sovereign(id)` are deliberately unwired: they
return `ModelUnavailable`, so nothing is hardcoded. `model.with_failover([..])`
tries the chain in order, which lets `model_failover_survives_primary_loss_test`
pair an unwired frontier with a scripted backup and prove failover.

The clock is also a capability and is faked deterministically in tests
(`context.fixed_clock`), so ledger timestamps - and therefore the hash chain - are
identical across runs given the same script. `context.system_clock` reads BEAM
time and is the only non-deterministic source, reached only through the clock
capability.

## Ledger event model and the verdict path

The ledger records discrete events, each its own hash-chained `Entry`, so every
Verdict-path transition is logged and nothing is logged selectively:

- `ContextAssembled` - the system prompt and full transcript shown to the Mind
  this turn (context-as-ledgered-surface, invariant 3).
- `Proposed` - the proposal (effect descriptor or conclusion) with rationale and
  cost.
- `Evaluated`, `GuardrailChecked` - per-turn assessments.
- `Reviewed` - the Verdict.
- `Executed` | `Denied` | (`Quarantined` then `Escalated` then `LoopHalted`) |
  `Concluded` - the outcome.

`compute_hash = base16(sha256(canonical_json(index, previous_hash, timestamp,
event)))`. Entry 0's `previous_hash` is `"GENESIS"`. `verify` walks the chain
checking both the link (each `previous_hash` equals the prior entry's `hash`) and
the integrity (a recomputation matches the stored `hash`), returning the first
`BrokenLink` or `HashMismatch`. The actor is opaque and append-only, so tampering
is only reachable on an exported snapshot, which is what the tamper tests do.

The ledger is a `gleam_otp` actor started under a `static_supervisor`, named so
the handle is a named subject. Note: an in-memory ledger that restarts loses its
chain, so supervision here is structural (the ledger is a supervised process in
the tree); durable, restart-safe persistence is later work, not a property
claimed now.

## Loop behaviour

`drive` runs observe -> reason -> gate -> act -> reflect. Terminal conditions:

- The Mind concludes -> `Ok(Outcome(goal_met: True))`.
- `turn` reaches `loop.max_turns(until)` -> `Ok(Outcome(goal_met: False))`.
- An escalation with no approver in an autonomous run -> `Quarantined` then
  `Escalated` then `LoopHalted` -> `Error(Halted)`.
- A model failure or a ledger that fails to start -> `Error(Halted)`.

A plain gate `Deny` does not halt: the denial is fed back as a tool result and
the loop adapts (agentic). Only an unresolvable escalation halts, which is the
distinction the tests exercise. An approver capability that turns an `Escalate`
into an approved actuation is a clean later addition (the World already resolves
capabilities by name).

## Deviations from SURFACE.md, and why

SURFACE's listings are the target shape; a few are illustrative and could not be
realised verbatim in compiling Gleam. Each deviation is intentional and minimal.

- `gate.allow()` is a function call, not a bare value `gate.allow`. The
  combinators return `Gate`; a bare opaque value is not ergonomic in Gleam.
- `agent.delegation`, not `agent.delegate`. `delegate` is a Gleam
  reserved-for-future word, so the function that reifies a delegation effect is
  named `delegation`.
- The examples take the generation model as a parameter rather than hardcoding
  `model.with_failover([..])` in the body. This honours capability passing
  (invariant 6): production passes the failover model, tests pass the scripted
  model. SURFACE hardcodes it only to keep the listing short.
- `Context` carries provenance and the clock. Tool capabilities live in the World
  (per `world.new`), and the gate lives in the Conductor. The layout note
  "Context: provenance, capabilities, gate" is read as the scoping seam a parent
  will narrow for a subagent; the single-agent skeleton keeps the gate in the
  Conductor and the tool capabilities in the World.
- `agentflow.all`, `agentflow.race`, and `agentflow.done` are not present this
  session. They coordinate delegations and arrive with delegation in session two.
- `src/agentflow/capability.gleam` was added (the `Capability` type and `new`),
  which SURFACE references via `capability.new` but the layout omitted.
- `src/agentflow/example.gleam` holds the worked examples.
- `Until` currently bounds maximum turns; `goal_met_or` and `turns` differ in
  intent only. Richer goal predicates (goal evaluators) are later work.

## Guardrails and evaluators in the skeleton

Prose guardrails (`policy`, `ethical`, and so on) are declarative: they record
the rule in the ledger but always pass, because prose cannot be enforced
mechanically here. `guardrail.enforce(category, description, check)` supplies a
real predicate that raises a violation, which the Conductor quarantines and
denies. The tree-bound guardrails (`max_depth`, `max_fanout`, `tree_budget`) are
declared and logged now, enforced when delegation lands.

`eval.cost(usd)` is functional: it accumulates model-reported cost and flags a
budget breach. `eval.faithfulness` and `eval.safety` are declarative placeholders
that emit a neutral, logged signal until scored for real. Evaluator signals are
recorded per turn; they do not halt the loop in the skeleton.

## JSON encoding and portability

agentflow does not depend on an external JSON library. `agentflow/internal/json`
is a small, self-contained canonical encoder (encoding only) covering the subset
agentflow uses: `object`, `string`, `int`, `float`, `bool`, `array`, `to_string`.

This is a deliberate portability choice. The hash chain signs the canonical JSON
of each entry, so that encoding must be fully under our control and stable across
BEAM versions - an external encoder changing its output would silently break
every chain. It also removes a hard floor on the runtime: `gleam_json` 3.x calls
the native `json` module introduced in Erlang/OTP 27, which would force OTP 27+ on
every deployment for nothing more than this trivial encoding, while the 2.x line
no longer compiles against `gleam_stdlib` 1.x. With the internal encoder the
harness runs on any current BEAM (tested on OTP 25). This is the one deviation
from CLAUDE.md's listed dependencies, taken for deployment portability.

Output is deterministic (object keys in insertion order), and strings are escaped
for the JSON-required characters (`\`, `"`, newline, carriage return, tab); the
data agentflow encodes does not contain other control characters.

## Toolchain note

Development used `gleam check` / `gleam test` against gleam 1.17. The suite is
green on Erlang/OTP 25 and later.
