///|
/// What a task is handed when it runs: its own arguments, and the values of the
/// dependencies it declared, keyed by their names.
///
/// Values are JSON because that is what crosses a worker boundary, so a task
/// written against this struct runs unchanged under every executor.
pub(all) struct Inputs {
  ///
  /// The task's own arguments.
  args : Json
  ///
  /// The values of its dependencies, by key.
  deps : Map[Key, Json]
  ///
  /// Which attempt this is, counting from one. An executor that retries a task
  /// after a worker died runs it again with a larger attempt, so a task can tell
  /// the first try from a repeat — which is all it takes to make a retry safe.
  attempt : Int32
}

///|
/// Inputs for a task that has no arguments and no dependencies, or for one built
/// by hand in a test.
pub fn Inputs::new(
  args~ : Json = Json::null(),
  deps~ : Map[Key, Json] = Map([]),
  attempt~ : Int32 = 1,
) -> Inputs {
  { args, deps, attempt, }
}

///|
/// The value a dependency produced.
pub fn Inputs::dep(self : Inputs, key : Key) -> Json raise {
  match self.deps.get(key) {
    Some(value) => value
    None => raise Broken::MissingResult(key~)
  }
}

///|
/// A field of the task's own arguments.
pub fn Inputs::arg(self : Inputs, name : String) -> Json raise Refused {
  match self.args {
    Object(fields) =>
      match fields.get(name) {
        Some(value) => value
        None => raise Refused::Unknown(name~)
      }
    _ => raise Refused::Unknown(name~)
  }
}

///|
/// A field of the task's own arguments, as a number.
pub fn Inputs::number(self : Inputs, name : String) -> Double raise Refused {
  match self.arg(name) {
    Number(value, ..) => value
    _ => raise Refused::Unknown(name~)
  }
}

///|
/// A field of the task's own arguments, as a whole number. Arguments are JSON
/// numbers, so counts above 2^53 arrive rounded; sample counts and ranges stay
/// far below that.
pub fn Inputs::integer(self : Inputs, name : String) -> Int64 raise Refused {
  self.number(name).to_int64()
}

///|
/// A field of the task's own arguments, as text.
pub fn Inputs::text(self : Inputs, name : String) -> String raise Refused {
  match self.arg(name) {
    String(value) => value
    _ => raise Refused::Unknown(name~)
  }
}

///|
/// The value a dependency produced, decoded as a `Payload`.
pub fn Inputs::dep_payload(self : Inputs, key : Key) -> Payload raise {
  json_to_payload(self.dep(key))
}

///|
/// A field of the task's own arguments, decoded as a `Payload`.
pub fn Inputs::arg_payload(
  self : Inputs,
  name : String,
) -> Payload raise Refused {
  json_to_payload(self.arg(name))
}
