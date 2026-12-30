// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Prune all nodes unreachable from `targets`, preserving original insertion
/// order and dependency relationships.
pub fn cull_graph(graph : Graph, targets : Array[Key]) -> Graph raise Refused {
  let keep_keys = graph.ancestors(targets)
  let keep : Map[Key, Bool] = Map([])
  for key in keep_keys {
    keep[key] = true
  }
  let out = Graph::new()
  for key in graph.keys() {
    if keep.contains(key) {
      out.add(graph.get(key).unwrap())
    }
  }
  out
}

///|
/// Fuse single-consumer linear chains of closure nodes into a single composite
/// closure node, eliminating intermediate task scheduling and storage overhead.
/// Keys listed in `targets` are always retained as observable outputs.
pub fn fuse_linear_chains(
  graph : Graph,
  targets~ : Array[Key] = [],
) -> Graph raise Refused {
  let order = graph.topological()
  let consumers : Map[Key, Array[Key]] = Map([])
  for key in order {
    let task = graph.get(key).unwrap()
    for dep in task.deps {
      match consumers.get(dep) {
        Some(list) => list.push(key)
        None => consumers[dep] = [key]
      }
    }
  }
  let pinned : Map[Key, Bool] = Map([])
  for t in targets {
    pinned[t] = true
  }
  let is_fusible_fn = fn(key : Key) -> Handler? {
    match graph.get(key) {
      Some(task) =>
        match task.body {
          Fn(h) => Some(h)
          _ => None
        }
      None => None
    }
  }
  // Track nodes absorbed into a downstream fused chain.
  let absorbed : Map[Key, Bool] = Map([])
  let fused_nodes : Map[Key, Task] = Map([])
  for key in order {
    let task = graph.get(key).unwrap()
    let body_fn = match task.body {
      Fn(h) => h
      _ => {
        fused_nodes[key] = task
        continue
      }
    }
    if task.deps.length() != 1 {
      fused_nodes[key] = Task::closure(key, task.deps, body_fn)
      continue
    }
    let parent_key = task.deps[0]
    let parent_consumers = consumers.get(parent_key).unwrap_or([])
    let can_fuse = parent_consumers.length() == 1 &&
      !pinned.contains(parent_key) &&
      !absorbed.contains(parent_key)
    if !can_fuse {
      fused_nodes[key] = Task::closure(key, task.deps, body_fn)
      continue
    }
    match fused_nodes.get(parent_key) {
      Some(parent_task) =>
        match parent_task.body {
          Fn(parent_fn) => {
            let new_deps = parent_task.deps
            let p_key = parent_key
            let cur_fn = body_fn
            let combined : Handler = fn(inputs) raise Error {
              let mid = parent_fn(inputs)
              let next_deps : Map[Key, Json] = Map([])
              next_deps[p_key] = mid
              let next_inputs = Inputs::new(
                deps=next_deps,
                attempt=inputs.attempt,
              )
              cur_fn(next_inputs)
            }
            absorbed[parent_key] = true
            fused_nodes.remove(parent_key)
            fused_nodes[key] = Task::closure(key, new_deps, combined)
          }
          _ => fused_nodes[key] = Task::closure(key, task.deps, body_fn)
        }
      None =>
        match is_fusible_fn(parent_key) {
          Some(_) => fused_nodes[key] = Task::closure(key, task.deps, body_fn)
          None => fused_nodes[key] = Task::closure(key, task.deps, body_fn)
        }
    }
  }
  let out = Graph::new()
  for key in graph.keys() {
    if !absorbed.contains(key) {
      match fused_nodes.get(key) {
        Some(task) => out.add(task)
        None => ()
      }
    }
  }
  out
}

///|
/// Optimize a `Graph` for `targets` by pruning unreachable dead nodes and
/// fusing single-consumer linear chains of closure tasks.
pub fn optimize_graph(
  graph : Graph,
  targets : Array[Key],
) -> Graph raise Refused {
  let culled = cull_graph(graph, targets)
  fuse_linear_chains(culled, targets~)
}
