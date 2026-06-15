//// The Cognitive Ledger - append-only, hash-chained, run as a supervised
//// gleam_otp actor.
////
//// Invariant 4: every entry carries the sha256 of the previous, so the chain is
//// tamper-evident. `verify` recomputes the chain and reports the first broken
//// link or altered entry. The ledger records discrete events - the context
//// shown to the Mind, the proposal, the verdict, the outcome, guardrail and
//// evaluator results - so each Verdict-path transition is its own entry and
//// nothing is logged selectively.

import agentflow/internal/json.{type Json}
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision

/// The base of the chain - the previous-hash of the first entry.
pub const genesis_hash: String = "GENESIS"

/// A snapshot of exactly what the Mind was shown on a turn. This is the
/// context-as-ledgered-surface invariant made concrete.
pub type ContextSnapshot {
  ContextSnapshot(system_prompt: String, messages: List(#(String, String)))
}

pub type ProposalRecord {
  ProposalRecord(kind: String, summary: String, detail: Json)
}

pub type VerdictRecord {
  VerdictRecord(verdict: String, detail: String)
}

/// The events the ledger records. Each maps to a transition in the Verdict path
/// (Proposed -> Reviewing -> {Approved -> Executed} | {Quarantined ->
/// Escalated | Denied}) plus the context that produced the proposal.
pub type LedgerEvent {
  ContextAssembled(turn: Int, snapshot: ContextSnapshot)
  Proposed(turn: Int, proposal: ProposalRecord)
  Reviewed(turn: Int, verdict: VerdictRecord)
  GuardrailChecked(
    turn: Int,
    category: String,
    description: String,
    passed: Bool,
    detail: String,
  )
  Evaluated(turn: Int, name: String, score: Float, flagged: Bool, note: String)
  Executed(turn: Int, tool: String, output: String, is_error: Bool)
  Quarantined(turn: Int, reason: String)
  Escalated(turn: Int, to: String, resolution: String)
  Denied(turn: Int, reason: String)
  Concluded(turn: Int, answer: String)
  LoopHalted(turn: Int, reason: String)
}

pub type Entry {
  Entry(
    index: Int,
    previous_hash: String,
    timestamp: Int,
    event: LedgerEvent,
    hash: String,
  )
}

pub type ChainError {
  HashMismatch(index: Int)
  BrokenLink(index: Int)
}

/// Configuration for a ledger. Today there is one kind; the indirection keeps
/// `conductor.new` a pure declaration and lets `agentflow.run` start the actor.
pub type LedgerSpec {
  HashChained
}

pub fn hash_chained() -> LedgerSpec {
  HashChained
}

// --- the running ledger: a supervised actor ---------------------------------

pub opaque type Ledger {
  Ledger(subject: Subject(Message))
}

type State {
  State(entries: List(Entry), head: String, next_index: Int)
}

type Message {
  Append(event: LedgerEvent, timestamp: Int, reply: Subject(Entry))
  Snapshot(reply: Subject(List(Entry)))
  Head(reply: Subject(String))
  Size(reply: Subject(Int))
}

/// Start the ledger under a one-for-one supervisor and return a handle. The
/// actor is named, so the handle is a named subject that survives a restart of
/// the supervised process.
pub fn start(spec: LedgerSpec) -> Result(Ledger, actor.StartError) {
  case spec {
    HashChained -> start_hash_chained()
  }
}

fn start_hash_chained() -> Result(Ledger, actor.StartError) {
  let name = process.new_name("agentflow_ledger")
  let child = supervision.worker(fn() { start_actor(name) })
  case
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(child)
    |> supervisor.start
  {
    Ok(_) -> Ok(Ledger(process.named_subject(name)))
    Error(error) -> Error(error)
  }
}

fn start_actor(
  name: process.Name(Message),
) -> Result(actor.Started(Subject(Message)), actor.StartError) {
  actor.new(State([], genesis_hash, 0))
  |> actor.on_message(handle)
  |> actor.named(name)
  |> actor.start
}

fn handle(state: State, message: Message) -> actor.Next(State, Message) {
  case message {
    Append(event, timestamp, reply) -> {
      let hash = compute_hash(state.next_index, state.head, timestamp, event)
      let entry = Entry(state.next_index, state.head, timestamp, event, hash)
      process.send(reply, entry)
      actor.continue(State(
        entries: [entry, ..state.entries],
        head: hash,
        next_index: state.next_index + 1,
      ))
    }
    Snapshot(reply) -> {
      process.send(reply, list.reverse(state.entries))
      actor.continue(state)
    }
    Head(reply) -> {
      process.send(reply, state.head)
      actor.continue(state)
    }
    Size(reply) -> {
      process.send(reply, state.next_index)
      actor.continue(state)
    }
  }
}

/// Append an event, returning the sealed entry (with its computed hash).
pub fn append(ledger: Ledger, event: LedgerEvent, timestamp: Int) -> Entry {
  process.call(ledger.subject, 1000, fn(reply) {
    Append(event, timestamp, reply)
  })
}

/// The full chain, oldest entry first.
pub fn snapshot(ledger: Ledger) -> List(Entry) {
  process.call(ledger.subject, 1000, Snapshot)
}

/// The current head hash - what a parent ledger would reference for a child.
pub fn head(ledger: Ledger) -> String {
  process.call(ledger.subject, 1000, Head)
}

pub fn size(ledger: Ledger) -> Int {
  process.call(ledger.subject, 1000, Size)
}

// --- hashing and verification (pure) ----------------------------------------

fn compute_hash(
  index: Int,
  previous_hash: String,
  timestamp: Int,
  event: LedgerEvent,
) -> String {
  let canonical =
    json.to_string(
      json.object([
        #("index", json.int(index)),
        #("previous_hash", json.string(previous_hash)),
        #("timestamp", json.int(timestamp)),
        #("event", event_to_json(event)),
      ]),
    )
  crypto.hash(crypto.Sha256, bit_array.from_string(canonical))
  |> bit_array.base16_encode
}

/// Verify the chain: each entry must link to the prior hash and its own stored
/// hash must match a recomputation. Returns the first fault found.
pub fn verify(entries: List(Entry)) -> Result(Nil, ChainError) {
  verify_from(entries, genesis_hash, 0)
}

fn verify_from(
  entries: List(Entry),
  expected_prev: String,
  position: Int,
) -> Result(Nil, ChainError) {
  case entries {
    [] -> Ok(Nil)
    [entry, ..rest] ->
      case entry.previous_hash == expected_prev {
        False -> Error(BrokenLink(position))
        True -> {
          let recomputed =
            compute_hash(
              entry.index,
              entry.previous_hash,
              entry.timestamp,
              entry.event,
            )
          case recomputed == entry.hash {
            False -> Error(HashMismatch(position))
            True -> verify_from(rest, entry.hash, position + 1)
          }
        }
      }
  }
}

// --- JSON encoding ----------------------------------------------------------

pub fn entry_to_json(entry: Entry) -> Json {
  json.object([
    #("index", json.int(entry.index)),
    #("previous_hash", json.string(entry.previous_hash)),
    #("timestamp", json.int(entry.timestamp)),
    #("event", event_to_json(entry.event)),
    #("hash", json.string(entry.hash)),
  ])
}

pub fn event_to_json(event: LedgerEvent) -> Json {
  case event {
    ContextAssembled(turn, snapshot) ->
      tagged("context_assembled", turn, [
        #("system_prompt", json.string(snapshot.system_prompt)),
        #(
          "messages",
          json.array(snapshot.messages, fn(pair) {
            let #(role, content) = pair
            json.object([
              #("role", json.string(role)),
              #("content", json.string(content)),
            ])
          }),
        ),
      ])
    Proposed(turn, proposal) ->
      tagged("proposed", turn, [
        #("kind", json.string(proposal.kind)),
        #("summary", json.string(proposal.summary)),
        #("detail", proposal.detail),
      ])
    Reviewed(turn, verdict) ->
      tagged("reviewed", turn, [
        #("verdict", json.string(verdict.verdict)),
        #("detail", json.string(verdict.detail)),
      ])
    GuardrailChecked(turn, category, description, passed, detail) ->
      tagged("guardrail_checked", turn, [
        #("category", json.string(category)),
        #("description", json.string(description)),
        #("passed", json.bool(passed)),
        #("detail", json.string(detail)),
      ])
    Evaluated(turn, name, score, flagged, note) ->
      tagged("evaluated", turn, [
        #("name", json.string(name)),
        #("score", json.float(score)),
        #("flagged", json.bool(flagged)),
        #("note", json.string(note)),
      ])
    Executed(turn, tool, output, is_error) ->
      tagged("executed", turn, [
        #("tool", json.string(tool)),
        #("output", json.string(output)),
        #("is_error", json.bool(is_error)),
      ])
    Quarantined(turn, reason) ->
      tagged("quarantined", turn, [#("reason", json.string(reason))])
    Escalated(turn, to, resolution) ->
      tagged("escalated", turn, [
        #("to", json.string(to)),
        #("resolution", json.string(resolution)),
      ])
    Denied(turn, reason) ->
      tagged("denied", turn, [#("reason", json.string(reason))])
    Concluded(turn, answer) ->
      tagged("concluded", turn, [#("answer", json.string(answer))])
    LoopHalted(turn, reason) ->
      tagged("loop_halted", turn, [#("reason", json.string(reason))])
  }
}

fn tagged(
  event_type: String,
  turn: Int,
  fields: List(#(String, Json)),
) -> Json {
  json.object([
    #("event", json.string(event_type)),
    #("turn", json.int(turn)),
    ..fields
  ])
}

pub fn event_type(event: LedgerEvent) -> String {
  case event {
    ContextAssembled(..) -> "context_assembled"
    Proposed(..) -> "proposed"
    Reviewed(..) -> "reviewed"
    GuardrailChecked(..) -> "guardrail_checked"
    Evaluated(..) -> "evaluated"
    Executed(..) -> "executed"
    Quarantined(..) -> "quarantined"
    Escalated(..) -> "escalated"
    Denied(..) -> "denied"
    Concluded(..) -> "concluded"
    LoopHalted(..) -> "loop_halted"
  }
}
