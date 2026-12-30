// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
using @spec {
  trait Codec,
  type AsyncHandler,
  type Cancel,
  type Handler,
  type Inputs,
  type Key,
  type Outcome,
  type Payload,
  type Refused,
  type Task,
  json_to_payload,
  payload_to_json,
}

///|
/// Something that can run a graph: the one thing every back end provides.
pub(open) trait Executor {
  /// Run every node of `graph` and return what each produced.
  async fn run(Self, graph : Graph, cancel? : Cancel) -> Outcome
  /// A short name for timing tables and logs.
  fn label(Self) -> String
  /// Apply one named task to each value and return the results in order.
  async fn map(Self, values : Array[Json], name~ : String) -> Array[Json] = _
  /// Run `graph` and read the values of `keys`.
  async fn gather(Self, Graph, keys~ : Array[Key]) -> Array[Json] = _
}

///|
impl Executor with fn map(self, values, name~) {
  let graph = Graph::new()
  let keys = []
  for index, value in values {
    let key = "map-\{index}"
    graph.call(key, [], name~, args=value)
    keys.push(key)
  }
  let outcome = self.run(graph)
  outcome.gather(keys)
}

///|
impl Executor with fn gather(self, graph, keys~) {
  let outcome = self.run(graph)
  outcome.gather(keys)
}

///|
/// One hand-off of a graph to an executor: the plan, the stop flag, and the
/// outcome once it has been waited for.
pub struct Run {
  executor : &Executor
  graph : Graph
  cancel : Cancel
  outcome : Ref[Outcome?]
}

///|
/// Hand `graph` to `executor`. Nothing runs yet.
pub fn submit(executor : &Executor, graph : Graph) -> Run {
  { executor, graph, cancel: Cancel::new(), outcome: Ref(None), }
}

///|
/// Run the plan and return its outcome. Asking twice returns the first outcome.
pub async fn Run::wait(self : Run) -> Outcome {
  match self.outcome.val {
    Some(outcome) => outcome
    None => {
      let outcome = self.executor.run(self.graph, cancel=self.cancel)
      self.outcome.val = Some(outcome)
      outcome
    }
  }
}

///|
/// Stop the plan: nodes not started are not run.
pub fn Run::cancel(self : Run) -> Unit {
  self.cancel.stop()
}

///|
/// Wait for the plan and read the values of `keys`.
pub async fn Run::gather(self : Run, keys : Array[Key]) -> Array[Json] {
  let outcome = self.wait()
  outcome.gather(keys)
}

///|
/// The plan being assembled, so more nodes can be added before it runs.
pub fn Run::graph(self : Run) -> Graph {
  self.graph
}

///|
/// The stop flag, for an executor that wants to watch it while running.
pub fn Run::cancel_flag(self : Run) -> Cancel {
  self.cancel
}
