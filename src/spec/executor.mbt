// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A stop flag shared between the code running a graph and the code that wants
/// it stopped.
pub struct Cancel {
  stopped : Ref[Bool]
}

///|
/// A flag that nothing has raised.
pub fn Cancel::new() -> Cancel {
  { stopped: Ref(false), }
}

///|
/// Ask the run to stop. Nodes already running finish; nodes not started do not.
pub fn Cancel::stop(self : Cancel) -> Unit {
  self.stopped.val = true
}

///|
/// Whether the run was asked to stop.
pub fn Cancel::is_stopped(self : Cancel) -> Bool {
  self.stopped.val
}

///|
/// What a task is handed when it runs: its own arguments, and the values of the
/// dependencies it declared, keyed by their names.
pub(all) struct Inputs {
  /// The task's own arguments.
  args : Json
  /// The values of its dependencies, by key.
  deps : Map[Key, Json]
  /// Which attempt this is, counting from one.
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
/// A field of the task's own arguments, as a whole number.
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

///|
/// A task body that runs to completion without suspending.
pub type Handler = (Inputs) -> Json raise Error

///|
/// A task body that may suspend, for work that waits on something.
pub type AsyncHandler = async (Inputs) -> Json raise Error

///|
/// What a node does when it runs.
pub(all) enum Body {
  /// A call by name: travels across a process boundary.
  Call(name~ : String, args~ : Json)
  /// A closure held in this process.
  Fn(Handler)
  /// A closure that may suspend between steps.
  Async(AsyncHandler)
}

///|
/// One node: a key, the keys it reads before it runs, and what it does.
pub(all) struct Task {
  key : Key
  deps : Array[Key]
  body : Body
}

///|
/// A node that calls a named task.
pub fn Task::call(
  key : Key,
  deps : Array[Key],
  name~ : String,
  args~ : Json = Json::null(),
) -> Task {
  { key, deps: unique(deps), body: Call(name~, args~), }
}

///|
/// A node that runs a closure in the process holding the graph.
pub fn Task::closure(key : Key, deps : Array[Key], body : Handler) -> Task {
  { key, deps: unique(deps), body: Fn(body), }
}

///|
/// A node that runs a closure that may suspend, in the process holding the graph.
pub fn Task::async_closure(
  key : Key,
  deps : Array[Key],
  body : AsyncHandler,
) -> Task {
  { key, deps: unique(deps), body: Async(body), }
}

///|
/// The dependencies in the order they were given, each once.
fn unique(keys : Array[Key]) -> Array[Key] {
  let seen : Map[Key, Unit] = Map([])
  let out : Array[Key] = []
  for key in keys {
    if !seen.contains(key) {
      seen[key] = ()
      out.push(key)
    }
  }
  out
}

///|
/// The tasks a worker can be asked to run, by name.
pub struct Registry {
  table : Map[String, Handler]
}

///|
/// A registry with nothing in it.
pub fn Registry::new() -> Registry {
  { table: Map([]), }
}

///|
/// Give a name to a task body.
pub fn Registry::add(self : Registry, name : String, handler : Handler) -> Unit {
  self.table[name] = handler
}

///|
/// Whether a name is taken.
pub fn Registry::contains(self : Registry, name : String) -> Bool {
  self.table.contains(name)
}

///|
/// The names in the registry, in the order they were added.
pub fn Registry::names(self : Registry) -> Array[String] {
  self.table.keys().collect()
}

///|
/// Run the task under `name`.
pub fn Registry::run(
  self : Registry,
  name : String,
  inputs : Inputs,
) -> Json raise Error {
  match self.table.get(name) {
    Some(handler) => handler(inputs)
    None => raise Refused::Unknown(name~)
  }
}

///|
/// A registry of one.
pub fn Registry::of(name : String, handler : Handler) -> Registry {
  let registry = Registry::new()
  registry.add(name, handler)
  registry
}

///|
/// What a node carries as its own arguments, whatever its body is.
pub fn args_of(body : Body) -> Json {
  match body {
    Call(args~, ..) => args
    Fn(_) | Async(_) => Json::null()
  }
}

///|
/// The values a node reads, keyed by dependency name.
pub fn deps_of(task : Task, values : Map[Key, Json]) -> Map[Key, Json] {
  let deps : Map[Key, Json] = Map([])
  for dep in task.deps {
    match values.get(dep) {
      Some(value) => deps[dep] = value
      None => ()
    }
  }
  deps
}

///|
/// Run one node's body with the inputs it was given.
pub async fn apply(
  registry : Registry,
  body : Body,
  inputs : Inputs,
) -> Json raise Error {
  match body {
    Call(name~, ..) => registry.run(name, inputs)
    Fn(handler) => handler(inputs)
    Async(handler) => handler(inputs)
  }
}

///|
/// Whether a body can be sent to another process: only a name and its arguments.
pub fn portable(body : Body) -> Bool {
  match body {
    Call(_) => true
    Fn(_) | Async(_) => false
  }
}
