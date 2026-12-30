// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Collect the minimal ancestor keys required to produce `targets`, returned
/// in topological execution order.
pub fn Graph::ancestors(
  self : Graph,
  targets : Array[Key],
) -> Array[Key] raise Refused {
  let needed : Map[Key, Bool] = Map([])
  let stack : Array[Key] = []
  for target in targets {
    if !self.nodes.contains(target) {
      raise Refused::Unknown(name=target)
    }
    stack.push(target)
  }
  while !stack.is_empty() {
    let key = stack.pop().unwrap()
    if needed.contains(key) {
      continue
    }
    needed[key] = true
    let task = self.nodes.get(key).unwrap()
    for dep in task.deps {
      if !self.nodes.contains(dep) {
        raise Refused::Missing(key~, dep~)
      }
      if !needed.contains(dep) {
        stack.push(dep)
      }
    }
  }
  let full_order = self.topological()
  let out : Array[Key] = []
  for key in full_order {
    if needed.contains(key) {
      out.push(key)
    }
  }
  out
}

///|
/// Extract the minimal lineage subgraph needed to recompute `targets`,
/// stopping traversal at any dependency already present in `available` and
/// substituting a constant stub node for those cached boundary keys.
pub fn Graph::lineage_subgraph(
  self : Graph,
  targets : Array[Key],
  available~ : Map[Key, Json] = Map([]),
) -> Graph raise Refused {
  let sub_keys : Map[Key, Bool] = Map([])
  let cached_boundary : Map[Key, Bool] = Map([])
  let stack : Array[Key] = []
  for target in targets {
    if !self.nodes.contains(target) {
      raise Refused::Unknown(name=target)
    }
    stack.push(target)
  }
  while !stack.is_empty() {
    let key = stack.pop().unwrap()
    if sub_keys.contains(key) || cached_boundary.contains(key) {
      continue
    }
    if available.contains(key) {
      cached_boundary[key] = true
      continue
    }
    sub_keys[key] = true
    let task = self.nodes.get(key).unwrap()
    for dep in task.deps {
      if !self.nodes.contains(dep) {
        raise Refused::Missing(key~, dep~)
      }
      if available.contains(dep) {
        cached_boundary[dep] = true
      } else if !sub_keys.contains(dep) {
        stack.push(dep)
      }
    }
  }
  let sub = Graph::new()
  for key in self.order {
    if cached_boundary.contains(key) {
      let cached = available.get(key).unwrap()
      sub.closure(key, [], fn(_inputs) { cached })
    } else if sub_keys.contains(key) {
      sub.add(self.nodes.get(key).unwrap())
    }
  }
  sub
}

///|
/// In-memory checkpoint store supporting lazy lineage fault recovery by
/// remembering computed task outputs (native `Payload` or JSON) and tracking
/// cache hits vs recomputes.
struct CheckpointCache {
  values : Map[Key, Json]
  payloads : Map[Key, Payload]
  mut hits : Int32
  mut recomputes : Int32
}

///|
/// Create an empty checkpoint cache.
pub fn CheckpointCache::new() -> CheckpointCache {
  { values: Map([]), payloads: Map([]), hits: 0, recomputes: 0, }
}

///|
/// Store or overwrite the cached result for `key`.
pub fn CheckpointCache::put(
  self : CheckpointCache,
  key : Key,
  val : Json,
) -> Unit {
  self.values[key] = val
  self.payloads.remove(key)
}

///|
/// Store or overwrite a native `Payload` for `key` without JSON serialization.
pub fn CheckpointCache::put_payload(
  self : CheckpointCache,
  key : Key,
  val : Payload,
) -> Unit {
  self.payloads[key] = val
  match val {
    Json(j) => self.values[key] = j
    _ => self.values.remove(key)
  }
}

///|
/// Fetch the cached result for `key` if present.
pub fn CheckpointCache::get(self : CheckpointCache, key : Key) -> Json? {
  self.values.get(key)
}

///|
/// Fetch the cached `Payload` for `key`, preferring native `Payload` storage
/// and wrapping JSON entries when present.
pub fn CheckpointCache::get_payload(
  self : CheckpointCache,
  key : Key,
) -> Payload? {
  match self.payloads.get(key) {
    Some(p) => Some(p)
    None =>
      match self.values.get(key) {
        Some(j) => Some(json_to_payload(j))
        None => None
      }
  }
}

///|
/// Whether `key` is currently present in the cache.
pub fn CheckpointCache::has(self : CheckpointCache, key : Key) -> Bool {
  self.values.contains(key)
}

///|
/// Whether `key` is currently present as a native `Payload` or JSON entry.
pub fn CheckpointCache::has_payload(self : CheckpointCache, key : Key) -> Bool {
  self.payloads.contains(key) || self.values.contains(key)
}

///|
/// Evict `key` from the cache so downstream queries recompute only its minimal
/// lineage chain.
pub fn CheckpointCache::evict(self : CheckpointCache, key : Key) -> Unit {
  self.values.remove(key)
  self.payloads.remove(key)
}

///|
/// Evict `key` from both native `Payload` and JSON cache maps.
pub fn CheckpointCache::evict_payload(
  self : CheckpointCache,
  key : Key,
) -> Unit {
  self.payloads.remove(key)
  self.values.remove(key)
}

///|
/// Number of target/dependency cache hits recorded so far.
pub fn CheckpointCache::hits(self : CheckpointCache) -> Int32 {
  self.hits
}

///|
/// Number of task nodes recomputed across `recompute_lineage` calls.
pub fn CheckpointCache::recomputes(self : CheckpointCache) -> Int32 {
  self.recomputes
}

///|
/// Populate the cache with every successful result from `outcome`.
pub fn CheckpointCache::seed_from(
  self : CheckpointCache,
  outcome : Outcome,
) -> Unit {
  for key in outcome.keys() {
    match outcome.results.get(key) {
      Some(v) => self.values[key] = v
      None => ()
    }
  }
}

///|
/// Populate native `Payload` cache entries from every successful result in
/// `outcome`.
pub fn CheckpointCache::seed_payloads_from(
  self : CheckpointCache,
  outcome : Outcome,
) -> Unit {
  for key in outcome.keys() {
    match outcome.results.get(key) {
      Some(v) => {
        self.values[key] = v
        self.payloads[key] = json_to_payload(v)
      }
      None => ()
    }
  }
}

///|
/// Recompute only the uncached minimal lineage subgraph required for `targets`
/// using `executor`, merging results back into `cache` and tracking
/// `cache.hits()` / `cache.recomputes()`.
pub async fn recompute_lineage(
  graph : Graph,
  targets : Array[Key],
  cache : CheckpointCache,
  executor : &Executor,
  cancel~ : Cancel = Cancel::new(),
) -> Outcome {
  let sub = graph.lineage_subgraph(targets, available=cache.values)
  let mut cached_nodes = 0
  let mut missing_nodes = 0
  for key in sub.keys() {
    if cache.has(key) {
      cached_nodes = cached_nodes + 1
    } else {
      missing_nodes = missing_nodes + 1
    }
  }
  cache.hits = cache.hits + cached_nodes
  if missing_nodes == 0 {
    let outcome = Outcome::new()
    for target in targets {
      match cache.get(target) {
        Some(v) => outcome.results[target] = v
        None => ()
      }
    }
    return outcome
  }
  cache.recomputes = cache.recomputes + missing_nodes
  let outcome = executor.run(sub, cancel~)
  cache.seed_from(outcome)
  outcome
}
