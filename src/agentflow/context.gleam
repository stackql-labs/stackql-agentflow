//// Context - provenance and the ambient capabilities a (sub)agent is born with.
////
//// Invariant 6: outside contact happens only through capabilities. The clock is
//// one such capability; it is held here so the ledger can stamp entries without
//// any module reaching for wall-clock time directly. In tests the clock is a
//// deterministic fake so whole runs are reproducible.
////
//// Tool capabilities live in the World (see `world.new`); the Context carries
//// provenance and the clock, and is the seam a parent will narrow when scoping a
//// subagent (session two).

pub opaque type Clock {
  Clock(now: fn() -> Int)
}

/// A deterministic clock that always reports the same instant. Used in tests so
/// ledger timestamps are reproducible.
pub fn fixed_clock(at at: Int) -> Clock {
  Clock(fn() { at })
}

/// The real clock, reading BEAM system time. The only non-deterministic source
/// in the core, and it is reached only through this capability.
pub fn system_clock() -> Clock {
  Clock(erlang_system_time)
}

@external(erlang, "erlang", "system_time")
fn erlang_system_time() -> Int

pub opaque type Context {
  Context(provenance: String, clock: Clock)
}

pub fn new(provenance provenance: String, clock clock: Clock) -> Context {
  Context(provenance, clock)
}

/// A root context for a top-level run, using the real system clock.
pub fn root(provenance provenance: String) -> Context {
  Context(provenance, system_clock())
}

pub fn provenance(context: Context) -> String {
  context.provenance
}

/// Read the current instant via the context's clock capability.
pub fn now(context: Context) -> Int {
  let Clock(read) = context.clock
  read()
}
