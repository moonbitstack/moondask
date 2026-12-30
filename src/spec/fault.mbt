// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Why a plan, request, or argument was rejected before or during execution.
#derive(Eq, Debug)
pub(all) suberror Refused {
  /// A node with this key is already in the graph.
  Duplicate(key~ : Key)
  /// A node depends on a key no node of the graph provides.
  Missing(key~ : Key, dep~ : Key)
  /// The dependencies form a cycle, so no order runs them.
  Cycle(keys~ : Array[Key])
  /// No handler, actor, rank, or field is registered under that name.
  Unknown(name~ : String)
  /// The body cannot cross a process boundary: only named tasks travel.
  NotPortable(key~ : Key)
  /// An argument, payload, or shape failed validation.
  Invalid(reason~ : String)
}

///|
/// A sentence saying why the input or plan was refused.
pub fn Refused::message(self : Refused) -> String {
  match self {
    Duplicate(key~) => "node \"\{key}\" is already in the graph"
    Missing(key~, dep~) =>
      "node \"\{key}\" depends on \"\{dep}\", which no node provides"
    Cycle(keys~) => "the dependencies form a cycle through \{keys.join(", ")}"
    Unknown(name~) => "unknown name \"\{name}\""
    NotPortable(key~) =>
      "node \"\{key}\" carries a closure, which an out-of-process executor cannot send"
    Invalid(reason~) => "invalid request: \{reason}"
  }
}

///|
/// Map `Refused` to the unified `@moonward.ErrorClass::Refused`.
pub fn Refused::error_class(_self : Refused) -> @moonward.ErrorClass {
  @moonward.ErrorClass::Refused
}

///|
pub impl @moonward.ErrorClassified for Refused with fn error_class(self) {
  self.error_class()
}

///|
/// Why an operation exceeded a configured runtime bound.
#derive(Eq, Debug)
pub(all) suberror Exceeded {
  /// A task or RPC exceeded its wall-clock timeout.
  Timeout(key~ : Key, millis~ : Int32)
  /// A task exhausted its retry budget.
  Retries(key~ : Key, attempts~ : Int32)
  /// A buffer, queue, or grid exceeded its capacity.
  Capacity(limit~ : Int32, got~ : Int32)
  /// Active working set exceeded the configured memory budget.
  MemoryLimit(limit_bytes~ : Int64, got_bytes~ : Int64)
}

///|
/// A sentence saying which limit was exceeded.
pub fn Exceeded::message(self : Exceeded) -> String {
  match self {
    Timeout(key~, millis~) => "node \"\{key}\" timed out after \{millis} ms"
    Retries(key~, attempts~) => "node \"\{key}\" exceeded \{attempts} attempts"
    Capacity(limit~, got~) => "capacity \{limit} exceeded (got \{got})"
    MemoryLimit(limit_bytes~, got_bytes~) =>
      "memory limit \{limit_bytes} bytes exceeded (got \{got_bytes} bytes)"
  }
}

///|
/// Map `Exceeded` to the unified `@moonward.ErrorClass::Exceeded`.
pub fn Exceeded::error_class(_self : Exceeded) -> @moonward.ErrorClass {
  @moonward.ErrorClass::Exceeded
}

///|
pub impl @moonward.ErrorClassified for Exceeded with fn error_class(self) {
  self.error_class()
}

///|
/// Why a running execution or transport failed.
#derive(Eq, Debug)
pub(all) suberror Broken {
  /// The key has no value: the task failed or was skipped.
  MissingResult(key~ : Key)
  /// The task under this key raised, and the reason is what it said.
  Failed(key~ : Key, reason~ : String)
  /// A task or transport aborted.
  Aborted(reason~ : String)
  /// The run or actor was stopped before it finished.
  Stopped
}

///|
/// A sentence saying what broke during execution.
pub fn Broken::message(self : Broken) -> String {
  match self {
    MissingResult(key~) => "node \"\{key}\" produced no value"
    Failed(key~, reason~) => "node \"\{key}\" failed: \{reason}"
    Aborted(reason~) => "aborted: \{reason}"
    Stopped => "stopped before completion"
  }
}

///|
/// Map `Broken` to the unified `@moonward.ErrorClass::Broken`.
pub fn Broken::error_class(_self : Broken) -> @moonward.ErrorClass {
  @moonward.ErrorClass::Broken
}

///|
pub impl @moonward.ErrorClassified for Broken with fn error_class(self) {
  self.error_class()
}

///|
/// A sentence saying what went wrong for any error, including the ones raised by
/// task bodies, whose own rendering carries no field values.
pub fn describe(error : Error) -> String {
  match error {
    Duplicate(key~) => Refused::Duplicate(key~).message()
    Missing(key~, dep~) => Refused::Missing(key~, dep~).message()
    Cycle(keys~) => Refused::Cycle(keys~).message()
    Unknown(name~) => Refused::Unknown(name~).message()
    NotPortable(key~) => Refused::NotPortable(key~).message()
    Invalid(reason~) => Refused::Invalid(reason~).message()
    Timeout(key~, millis~) => Exceeded::Timeout(key~, millis~).message()
    Retries(key~, attempts~) => Exceeded::Retries(key~, attempts~).message()
    Capacity(limit~, got~) => Exceeded::Capacity(limit~, got~).message()
    MemoryLimit(limit_bytes~, got_bytes~) =>
      Exceeded::MemoryLimit(limit_bytes~, got_bytes~).message()
    MissingResult(key~) => Broken::MissingResult(key~).message()
    Failed(key~, reason~) => Broken::Failed(key~, reason~).message()
    Aborted(reason~) => Broken::Aborted(reason~).message()
    Stopped => Broken::Stopped.message()
    _ => error.to_string()
  }
}

///|
/// What a run produced: a value per key that ran, a reason per key that failed,
/// and the keys that were skipped because something they read failed.
///
/// A run does not stop at the first failure. A node whose dependency failed is
/// skipped, and the branches that do not read it still run, so one bad chunk
/// costs its own branch and no more.
pub(all) struct Outcome {
  /// The value every key that ran produced.
  results : Map[Key, Json]
  /// The reason every key that did not produce a value gave.
  failures : Map[Key, String]
  /// The keys not run because something they read produced nothing.
  skipped : Array[Key]
  /// Whether the run stopped because it was asked to.
  mut cancelled : Bool
  /// How long the whole run took, in microseconds.
  mut elapsed_us : Int64
  /// How long each key took, in microseconds.
  timings : Map[Key, Int64]
}

///|
/// An empty outcome, which is also what a run of an empty graph gives.
pub fn Outcome::new(elapsed_us~ : Int64 = 0) -> Outcome {
  {
    results: Map([]),
    failures: Map([]),
    skipped: [],
    cancelled: false,
    elapsed_us,
    timings: Map([]),
  }
}

///|
/// The value a key produced.
pub fn Outcome::get(self : Outcome, key : Key) -> Json raise {
  match self.results.get(key) {
    Some(value) => value
    None =>
      match self.failures.get(key) {
        Some(reason) => raise Broken::Failed(key~, reason~)
        None => raise Broken::MissingResult(key~)
      }
  }
}

///|
/// The values for the given keys, in the order asked for. A key that did not
/// produce a value raises, so a partial run is never mistaken for a whole one.
pub fn Outcome::gather(self : Outcome, keys : Array[Key]) -> Array[Json] raise {
  let values = []
  for key in keys {
    values.push(self.get(key))
  }
  values
}

///|
/// Whether a key has a value.
pub fn Outcome::has(self : Outcome, key : Key) -> Bool {
  self.results.contains(key)
}

///|
/// The keys that produced a value, in the order they ran.
pub fn Outcome::keys(self : Outcome) -> Array[Key] {
  self.results.keys().collect()
}

///|
/// The keys that failed, with the reason each gave.
pub fn Outcome::failures(self : Outcome) -> Map[Key, String] {
  self.failures.copy()
}

///|
/// The keys that were skipped because a dependency failed.
pub fn Outcome::skipped(self : Outcome) -> Array[Key] {
  self.skipped.copy()
}

///|
/// Whether every node ran and produced a value.
pub fn Outcome::is_ok(self : Outcome) -> Bool {
  self.failures.is_empty() && self.skipped.is_empty() && !self.cancelled
}

///|
/// How long the run took, in microseconds.
pub fn Outcome::elapsed_us(self : Outcome) -> Int64 {
  self.elapsed_us
}

///|
/// How long one node took, in microseconds, as `None` when it did not run.
pub fn Outcome::timing_us(self : Outcome, key : Key) -> Int64? {
  self.timings.get(key)
}

///|
/// The value a key produced, decoded as a `Payload`.
pub fn Outcome::get_payload(self : Outcome, key : Key) -> Payload raise {
  json_to_payload(self.get(key))
}

///|
/// Store a `Payload` result for `key`.
pub fn Outcome::put_payload(self : Outcome, key : Key, value : Payload) -> Unit {
  self.results[key] = payload_to_json(value)
}

///|
/// The `Payload` values for the given keys, in the order asked for.
pub fn Outcome::gather_payloads(
  self : Outcome,
  keys : Array[Key],
) -> Array[Payload] raise {
  let values = []
  for key in keys {
    values.push(self.get_payload(key))
  }
  values
}

///|
/// The whole run as one JSON value: the values, the failures and the skipped
/// keys. Two runs of the same graph produce the same value, which is how an
/// executor swap is checked.
pub fn Outcome::to_json(self : Outcome) -> Json {
  let results : Map[String, Json] = Map([])
  for key in self.results.keys() {
    results[key] = self.results.get(key).unwrap()
  }
  let failures : Map[String, Json] = Map([])
  for key in self.failures.keys() {
    failures[key] = Json::string(self.failures.get(key).unwrap())
  }
  Json::object({
    "results": Json::object(results),
    "failures": Json::object(failures),
    "skipped": Json::array(self.skipped.map(fn(key) { Json::string(key) })),
    "cancelled": Json::boolean(self.cancelled),
  })
}
