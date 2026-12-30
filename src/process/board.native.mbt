///|
using @moondask {type Broken, type Key}

///|
/// Shared in-flight task board coordinating dependency readiness, downstream
/// failure skipping, retry attempts, and outcome assembly for `Process`.
priv struct Board {
  graph : Graph
  waiting : Map[Key, Int32]
  children : Map[Key, Array[Key]]
  results : Map[Key, Json]
  failures : Map[Key, String]
  skipped : Array[Key]
  timings : Map[Key, Int64]
  attempts : Map[Key, Int32]
  mut unresolved : Int32
  mut cancelled : Bool
  mut fatal : String?
  mut last_id : Int32
}

///|
fn Board::new(graph : Graph) -> Board {
  let waiting : Map[Key, Int32] = Map([])
  let children : Map[Key, Array[Key]] = Map([])
  for key in graph.keys() {
    let task = graph.get(key).unwrap()
    waiting[key] = task.deps.length()
    for dep in task.deps {
      match children.get(dep) {
        Some(list) => list.push(key)
        None => children[dep] = [key]
      }
    }
  }
  {
    graph,
    waiting,
    children,
    results: Map([]),
    failures: Map([]),
    skipped: [],
    timings: Map([]),
    attempts: Map([]),
    unresolved: graph.size(),
    cancelled: false,
    fatal: None,
    last_id: 0,
  }
}

///|
fn Board::take_id(self : Board) -> Int32 {
  self.last_id = self.last_id + 1
  self.last_id
}

///|
fn Board::seed(self : Board, queue : @aqueue.Queue[Task]) -> Unit {
  for key in self.graph.keys() {
    if self.waiting.get(key).unwrap() == 0 {
      self.put(queue, self.graph.get(key).unwrap())
    }
  }
}

///|
fn Board::put(_self : Board, queue : @aqueue.Queue[Task], task : Task) -> Unit {
  try queue.try_put(task) |> ignore catch {
    _ => ()
  }
}

///|
fn Board::resolve(
  self : Board,
  queue : @aqueue.Queue[Task],
  key : Key,
  result : Result[Json, String],
  micros : Int64,
) -> Unit {
  self.timings[key] = micros
  match result {
    Ok(value) => self.results[key] = value
    Err(reason) => self.failures[key] = reason
  }
  self.unresolved = self.unresolved - 1
  match self.children.get(key) {
    Some(list) =>
      for child in list {
        let left = self.waiting.get(child).unwrap() - 1
        self.waiting[child] = left
        if result is Err(_) {
          self.skip(queue, child, key)
        } else if left == 0 {
          self.put(queue, self.graph.get(child).unwrap())
        }
      }
    None => ()
  }
  self.finish(queue)
}

///|
fn Board::skip(
  self : Board,
  queue : @aqueue.Queue[Task],
  key : Key,
  cause : Key,
) -> Unit {
  if self.results.contains(key) || self.failures.contains(key) {
    return
  }
  self.failures[key] = "skipped: \"\{cause}\" produced no value"
  self.skipped.push(key)
  self.unresolved = self.unresolved - 1
  match self.children.get(key) {
    Some(list) =>
      for child in list {
        let left = self.waiting.get(child).unwrap() - 1
        self.waiting[child] = left
        self.skip(queue, child, key)
      }
    None => ()
  }
  self.finish(queue)
}

///|
fn Board::finish(self : Board, queue : @aqueue.Queue[Task]) -> Unit {
  if self.unresolved <= 0 {
    self.close(queue)
  }
}

///|
fn Board::close(_self : Board, queue : @aqueue.Queue[Task]) -> Unit {
  queue.close(error=Broken::Stopped)
}

///|
fn Board::to_outcome(self : Board) -> Outcome {
  let outcome = Outcome::new()
  for key in self.results.keys() {
    outcome.results[key] = self.results.get(key).unwrap()
  }
  for key in self.failures.keys() {
    outcome.failures[key] = self.failures.get(key).unwrap()
  }
  for key in self.timings.keys() {
    outcome.timings[key] = self.timings.get(key).unwrap()
  }
  for key in self.skipped {
    outcome.skipped.push(key)
  }
  outcome.cancelled = self.cancelled
  outcome
}
