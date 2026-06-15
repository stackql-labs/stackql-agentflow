//// A small, self-contained canonical JSON encoder.
////
//// agentflow encodes core types to JSON for two reasons: to export the ledger,
//// and - critically - to produce the canonical byte string the hash chain signs.
//// We deliberately do not depend on an external JSON library for this: the
//// encoding the chain depends on must be fully under our control and stable
//// across BEAM versions. `gleam_json` 3.x, for instance, requires the native
//// `json` module from Erlang/OTP 27, which would force a minimum OTP on every
//// deployment for nothing more than this trivial encoding.
////
//// This is an internal module (encoding only; no decoding). The public API
//// mirrors the subset of `gleam/json` agentflow uses, so call sites are
//// unchanged. Output is deterministic: object keys are emitted in insertion
//// order, so the same value always serialises to the same string.

import gleam/float
import gleam/int
import gleam/list
import gleam/string

pub opaque type Json {
  JString(String)
  JInt(Int)
  JFloat(Float)
  JBool(Bool)
  JArray(List(Json))
  JObject(List(#(String, Json)))
}

pub fn string(value: String) -> Json {
  JString(value)
}

pub fn int(value: Int) -> Json {
  JInt(value)
}

pub fn float(value: Float) -> Json {
  JFloat(value)
}

pub fn bool(value: Bool) -> Json {
  JBool(value)
}

pub fn array(from items: List(a), of encode: fn(a) -> Json) -> Json {
  JArray(list.map(items, encode))
}

pub fn object(entries: List(#(String, Json))) -> Json {
  JObject(entries)
}

pub fn to_string(json: Json) -> String {
  encode(json)
}

fn encode(json: Json) -> String {
  case json {
    JString(value) -> encode_string(value)
    JInt(value) -> int.to_string(value)
    JFloat(value) -> float.to_string(value)
    JBool(True) -> "true"
    JBool(False) -> "false"
    JArray(items) -> "[" <> string.join(list.map(items, encode), ",") <> "]"
    JObject(entries) ->
      "{" <> string.join(list.map(entries, encode_entry), ",") <> "}"
  }
}

fn encode_entry(entry: #(String, Json)) -> String {
  let #(key, value) = entry
  encode_string(key) <> ":" <> encode(value)
}

fn encode_string(value: String) -> String {
  "\"" <> escape(value) <> "\""
}

// Escape the characters JSON requires. Backslash must be replaced first so the
// backslashes introduced by the other replacements are not doubled.
fn escape(value: String) -> String {
  value
  |> string.replace("\\", "\\\\")
  |> string.replace("\"", "\\\"")
  |> string.replace("\n", "\\n")
  |> string.replace("\r", "\\r")
  |> string.replace("\t", "\\t")
}
