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
