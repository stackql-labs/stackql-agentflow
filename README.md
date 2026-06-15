# stackql-agentflow

A functional agentic harness for Gleam/BEAM. Agents follow the MWC
(Mind-World-Conductor) model. Typed effects, policy gates, a tamper-evident
ledger. Single and multi-agent.

The Mind proposes, the Conductor disposes, the World actuates only approved
effects. The cognitive loop is observe -> reason -> gate -> act -> reflect, and
every step is recorded in an append-only, hash-chained Cognitive Ledger.

## Status

Session one: the single-agent MWC core, end to end. A real cognitive loop with a
gate, guardrails, evaluators, and the ledger; two worked examples; a typed seam
proving `agentflow.run` is effect-composable so subagent delegation lands as a
gated effect, not a rewrite. `gleam test` is green, `gleam format --check` clean,
zero warnings.

See CLAUDE.md for the invariants, SURFACE.md for the developer contract, and
DESIGN.md for the encoding decisions and deviations.

## Build and test

Targets erlang/BEAM. Needs Gleam and Erlang/OTP. On WSL:

```sh
# one-time: Erlang/OTP plus the Gleam binary
sudo apt-get update && sudo apt-get install -y erlang
# (Gleam binary: download the latest x86_64-unknown-linux-musl release from
#  https://github.com/gleam-lang/gleam/releases into ~/.local/bin)

gleam deps download
gleam test       # build and run the test suite
gleam check      # type-check only
gleam format     # format in place
```

## Module map

```
agentflow              public API: run (effect-composable)
agentflow/mind         Mind: model, system prompt, tools
agentflow/world        World: context, capabilities, transcript, perform
agentflow/conductor    Conductor: gate, guardrails, evaluators, loop driver
agentflow/effect       Effect: opaque, reified, JSON-encodable descriptor
agentflow/capability   Capability: the only interpreter of an effect
agentflow/gate         Gate and Verdict (Allow, Deny, Transform, Escalate)
agentflow/guardrail    guardrail categories and tree bounds
agentflow/eval         evaluators (cost is functional; others declarative)
agentflow/ledger       hash-chained Cognitive Ledger, a supervised actor
agentflow/loop         loop terminators
agentflow/prompt       system prompts and templates
agentflow/model        generation capability, failover, scripted fake
agentflow/message      Message, Role, History, ToolResult
agentflow/context      provenance and ambient capabilities (the clock)
agentflow/agent        delegation seam: reify a delegation, run-as-effect
agentflow/example      Tier-1 edgepilot and Tier-2 prod_gate
agentflow/capability/stackql   fake StackQL read/mutate
agentflow/capability/mcp       MCP tool capability placeholder
agentflow/capability/foreign   sandboxed foreign-effect placeholder
```
