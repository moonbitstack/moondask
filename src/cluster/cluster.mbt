///|
/// Transport contract for dispatching a serialized task request to a discovered
/// worker endpoint.
pub(open) trait Transport {
  async fn call(Self, endpoint : @moonsd.Endpoint, request : @moondask.Request) -> @moondask.Reply raise @moondask.Fault
}

///|
/// In-process transport for deterministic multi-worker cluster tests.
pub struct InProcessTransport {
  registries : Map[String, @moondask.Registry]
  failed : Map[String, Bool]
  delays_ms : Map[String, Int32]
}

///|
pub fn InProcessTransport::new() -> InProcessTransport {
  { registries: Map([]), failed: Map([]), delays_ms: Map([]), }
}

///|
pub fn InProcessTransport::register(
  self : InProcessTransport,
  endpoint_id : String,
  registry : @moondask.Registry,
) -> Unit {
  self.registries[endpoint_id] = registry
}

///|
pub fn InProcessTransport::set_failed(
  self : InProcessTransport,
  endpoint_id : String,
  failed : Bool,
) -> Unit {
  self.failed[endpoint_id] = failed
}

///|
pub fn InProcessTransport::set_delay(
  self : InProcessTransport,
  endpoint_id : String,
  delay_ms : Int32,
) -> Unit {
  self.delays_ms[endpoint_id] = delay_ms
}

///|
async fn sleep_ms(ms : Int32) -> Unit {
  @async.sleep(ms)
}

///|
pub impl Transport for InProcessTransport with fn call(
  self,
  endpoint : @moonsd.Endpoint,
  request : @moondask.Request,
) -> @moondask.Reply raise @moondask.Fault {
  if self.failed.get(endpoint.id).unwrap_or(false) {
    raise @moondask.Fault::Aborted(
      reason="endpoint \"\{endpoint.id}\" unreachable",
    )
  }
  let delay = self.delays_ms.get(endpoint.id).unwrap_or(0)
  if delay > 0 {
    sleep_ms(delay) catch {
      error => raise @moondask.Fault::Aborted(reason=@moondask.describe(error))
    }
  }
  match self.registries.get(endpoint.id) {
    None =>
      raise @moondask.Fault::Aborted(reason="no worker for \"\{endpoint.id}\"")
    Some(registry) => {
      let outcome = Ok(registry.run(request.name, request.inputs())) catch {
        @moondask.Aborted(reason~) => raise @moondask.Fault::Aborted(reason~)
        error => Err(@moondask.describe(error))
      }
      { id: request.id, outcome, }
    }
  }
}

///|
/// Execution counters from the most recent `Cluster::run`.
#derive(Eq, Debug)
pub(all) struct ClusterStats {
  dispatches : Int32
  steals : Int32
  retries : Int32
  per_worker : Map[String, Int32]
}

///|
pub fn ClusterStats::empty() -> ClusterStats {
  { dispatches: 0, steals: 0, retries: 0, per_worker: Map([]), }
}

///|
/// Work-stealing cluster executor backed by `@moonsd.Discovery`.
pub struct Cluster {
  discovery : &@moonsd.Discovery
  service : String
  transport : &Transport
  retries : Int32
  mut last_stats : ClusterStats
}

///|
pub fn Cluster::new(
  discovery : &@moonsd.Discovery,
  service~ : String,
  transport~ : &Transport,
  retries~ : Int32 = 2,
) -> Cluster {
  {
    discovery,
    service,
    transport,
    retries: if retries < 0 {
      0
    } else {
      retries
    },
    last_stats: ClusterStats::empty(),
  }
}

///|
pub fn Cluster::stats(self : Cluster) -> ClusterStats {
  self.last_stats
}

///|
pub impl @moondask.Executor for Cluster with fn label(_self) {
  "cluster"
}

///|
pub extend Cluster with @moondask.Executor::{label, run, map, gather}

///|
priv struct ClusterBoard {
  graph : @moondask.Graph
  keys : Array[@moondask.Key]
  remaining : Map[@moondask.Key, Int32]
  dependents : Map[@moondask.Key, Array[@moondask.Key]]
  attempts : Map[@moondask.Key, Int32]
  outcome : @moondask.Outcome
  mut pending : Int32
  mut next_id : Int32
}

///|
fn ClusterBoard::new(graph : @moondask.Graph) -> ClusterBoard {
  let keys = graph.keys()
  let remaining : Map[@moondask.Key, Int32] = Map([])
  let dependents : Map[@moondask.Key, Array[@moondask.Key]] = Map([])
  let attempts : Map[@moondask.Key, Int32] = Map([])
  for key in keys {
    dependents[key] = []
    attempts[key] = 0
  }
  for key in keys {
    let task = graph.get(key).unwrap()
    remaining[key] = task.deps.length()
    for dep in task.deps {
      dependents.get(dep).unwrap().push(key)
    }
  }
  {
    graph,
    keys,
    remaining,
    dependents,
    attempts,
    outcome: @moondask.Outcome::new(),
    pending: keys.length(),
    next_id: 1,
  }
}

///|
fn ClusterBoard::seed_ready(self : ClusterBoard) -> Array[@moondask.Key] {
  let ready : Array[@moondask.Key] = []
  for key in self.keys {
    if self.remaining.get(key).unwrap() == 0 {
      ready.push(key)
    }
  }
  ready
}

///|
fn ClusterBoard::skip_subtree(
  self : ClusterBoard,
  root : @moondask.Key,
  cause : @moondask.Key,
) -> Unit {
  let stack = [root]
  while !stack.is_empty() {
    let key = stack.pop().unwrap()
    for dep in self.dependents.get(key).unwrap() {
      if !self.outcome.failures.contains(dep) &&
        !self.outcome.results.contains(dep) {
        self.outcome.skipped.push(dep)
        self.outcome.failures[dep] = "skipped: \"\{cause}\" produced no value"
        self.pending = self.pending - 1
        stack.push(dep)
      }
    }
  }
}

///|
fn ClusterBoard::complete_ok(
  self : ClusterBoard,
  key : @moondask.Key,
  value : Json,
  micros : Int64,
  queues : Map[String, Array[@moondask.Key]],
  rr_order : Array[String],
  rr_idx : Ref[Int32],
) -> Unit {
  self.outcome.results[key] = value
  self.outcome.timings[key] = micros
  self.pending = self.pending - 1
  for dep in self.dependents.get(key).unwrap() {
    let left = self.remaining.get(dep).unwrap() - 1
    self.remaining[dep] = left
    if left == 0 && !rr_order.is_empty() {
      let target = rr_order[rr_idx.val % rr_order.length()]
      rr_idx.val = rr_idx.val + 1
      queues.get(target).unwrap().push(dep)
    }
  }
}

///|
fn steal_from_busiest(
  thief : String,
  queues : Map[String, Array[@moondask.Key]],
) -> @moondask.Key? {
  let mut best_id = ""
  let mut best_len = 0
  for id in queues.keys() {
    if id == thief {
      continue
    }
    let q = queues.get(id).unwrap()
    if q.length() > best_len {
      best_len = q.length()
      best_id = id
    }
  }
  if best_len > 0 {
    let q = queues.get(best_id).unwrap()
    Some(q.remove(0))
  } else {
    None
  }
}

///|
pub impl @moondask.Executor for Cluster with fn run(self, graph, cancel?) -> @moondask.Outcome raise @moondask.Fault {
  let cancel = cancel.unwrap_or(@moondask.Cancel::new())
  for key in graph.keys() {
    if !@moondask.portable(graph.get(key).unwrap().body) {
      raise @moondask.Fault::NotPortable(key~)
    }
  }
  let endpoints = self.discovery.resolve(self.service) catch {
    error => raise @moondask.Fault::Aborted(reason=@moondask.describe(error))
  }
  if endpoints.is_empty() {
    raise @moondask.Fault::Unknown(name="service:\{self.service}")
  }
  let started = @bench.monotonic_clock_start()
  let board = ClusterBoard::new(graph)
  let queues : Map[String, Array[@moondask.Key]] = Map([])
  let rr_order : Array[String] = []
  let unhealthy : Map[String, Bool] = Map([])
  let per_worker : Map[String, Int32] = Map([])
  for ep in endpoints {
    queues[ep.id] = []
    rr_order.push(ep.id)
    per_worker[ep.id] = 0
  }
  let rr_idx = Ref(0)
  for key in board.seed_ready() {
    let target = rr_order[rr_idx.val % rr_order.length()]
    rr_idx.val = rr_idx.val + 1
    queues.get(target).unwrap().push(key)
  }
  let mut dispatches = 0
  let mut steals = 0
  let mut retries = 0

  let _ = @async.with_task_group(group => {
    for ep in endpoints {
      group.spawn_bg(async fn() {
        let current = ep
        for ;; {
          if cancel.is_stopped() {
            board.outcome.cancelled = true
            break
          }
          if unhealthy.get(current.id).unwrap_or(false) {
            break
          }
          let local_q = queues.get(current.id).unwrap()
          let next_key : @moondask.Key? = if !local_q.is_empty() {
            Some(local_q.pop().unwrap())
          } else {
            match steal_from_busiest(current.id, queues) {
              Some(stolen) => {
                steals = steals + 1
                Some(stolen)
              }
              None => None
            }
          }
          match next_key {
            None => {
              if board.pending <= 0 {
                break
              }
              @async.sleep(1)
            }
            Some(key) => {
              let task = board.graph.get(key).unwrap()
              let attempt = board.attempts.get(key).unwrap() + 1
              board.attempts[key] = attempt
              let id = board.next_id
              board.next_id = id + 1
              let req = @moondask.Request::of(
                id,
                attempt,
                task,
                board.outcome.results,
              )
              dispatches = dispatches + 1
              per_worker[current.id] = per_worker.get(current.id).unwrap_or(0) +
                1
              let t0 = @bench.monotonic_clock_start()
              let res = Ok(self.transport.call(current, req)) catch {
                error => Err(@moondask.describe(error))
              }
              let micros = @bench.monotonic_clock_end(t0).to_int64()
              match res {
                Ok(reply) =>
                  match reply.outcome {
                    Ok(val) =>
                      board.complete_ok(
                        key, val, micros, queues, rr_order, rr_idx,
                      )
                    Err(reason) => {
                      board.outcome.failures[key] = reason
                      board.outcome.timings[key] = micros
                      board.pending = board.pending - 1
                      board.skip_subtree(key, key)
                    }
                  }
                Err(reason) => {
                  unhealthy[current.id] = true
                  let remaining_q = queues.get(current.id).unwrap()
                  let mut reassigned = false
                  let fresh = self.discovery.resolve(self.service)
                  for cand in fresh {
                    if !unhealthy.get(cand.id).unwrap_or(false) &&
                      queues.contains(cand.id) {
                      if attempt <= self.retries {
                        retries = retries + 1
                        queues.get(cand.id).unwrap().push(key)
                        while !remaining_q.is_empty() {
                          queues
                          .get(cand.id)
                          .unwrap()
                          .push(remaining_q.pop().unwrap())
                        }
                        reassigned = true
                      }
                      break
                    }
                  }
                  if !reassigned {
                    board.outcome.failures[key] = reason
                    board.outcome.timings[key] = micros
                    board.pending = board.pending - 1
                    board.skip_subtree(key, key)
                    while !remaining_q.is_empty() {
                      let orphan = remaining_q.pop().unwrap()
                      board.outcome.failures[orphan] = reason
                      board.pending = board.pending - 1
                      board.skip_subtree(orphan, orphan)
                    }
                  }
                  break
                }
              }
            }
          }
        }
      })
    }
  }) catch {
    error => raise @moondask.Fault::Aborted(reason=@moondask.describe(error))
  }
  board.outcome.elapsed_us = @bench.monotonic_clock_end(started).to_int64()
  self.last_stats = { dispatches, steals, retries, per_worker, }
  board.outcome
}
