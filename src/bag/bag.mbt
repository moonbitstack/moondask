// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Partitioned collection for unstructured MapReduce and corpus preprocessing,
/// modeled on `dask.bag`. Transformations execute partition-wise across any
/// `@moondask.Executor`.
pub struct DaskBag[T] {
  partitions : Array[Array[T]]
}

///|
/// Partition `items` into contiguous slices of at most `partition_size`.
pub fn[T] DaskBag::from_array(
  items : Array[T],
  partition_size~ : Int32 = 16,
) -> DaskBag[T] {
  let ps = if partition_size < 1 { 1 } else { partition_size }
  let parts : Array[Array[T]] = []
  let mut i = 0
  while i < items.length() {
    let end = if i + ps < items.length() { i + ps } else { items.length() }
    let part : Array[T] = []
    for j in i..<end {
      part.push(items[j])
    }
    parts.push(part)
    i = end
  }
  { partitions: parts, }
}

///|
/// Construct a `DaskBag` from pre-split partitions.
pub fn[T] DaskBag::from_partitions(partitions : Array[Array[T]]) -> DaskBag[T] {
  { partitions, }
}

///|
/// Number of partitions in this bag.
pub fn[T] DaskBag::num_partitions(self : DaskBag[T]) -> Int32 {
  self.partitions.length()
}

///|
/// Total number of elements across all partitions.
pub fn[T] DaskBag::len(self : DaskBag[T]) -> Int32 {
  let mut total = 0
  for p in self.partitions {
    total = total + p.length()
  }
  total
}

///|
/// Apply `f` to every element in every partition.
pub fn[T, U] DaskBag::map(self : DaskBag[T], f : (T) -> U) -> DaskBag[U] {
  let out : Array[Array[U]] = []
  for p in self.partitions {
    out.push(p.map(f))
  }
  { partitions: out, }
}

///|
/// Retain only elements satisfying `pred`.
pub fn[T] DaskBag::filter(self : DaskBag[T], pred : (T) -> Bool) -> DaskBag[T] {
  let out : Array[Array[T]] = []
  for p in self.partitions {
    let kept : Array[T] = []
    for item in p {
      if pred(item) {
        kept.push(item)
      }
    }
    out.push(kept)
  }
  { partitions: out, }
}

///|
/// Map each element to an array and flatten within each partition.
pub fn[T, U] DaskBag::flat_map(
  self : DaskBag[T],
  f : (T) -> Array[U],
) -> DaskBag[U] {
  let out : Array[Array[U]] = []
  for p in self.partitions {
    let acc : Array[U] = []
    for item in p {
      for sub in f(item) {
        acc.push(sub)
      }
    }
    out.push(acc)
  }
  { partitions: out, }
}

///|
/// Take up to the first `n` elements across partitions in order.
pub fn[T] DaskBag::take(self : DaskBag[T], n : Int32) -> Array[T] {
  if n <= 0 {
    return []
  }
  let out : Array[T] = []
  for p in self.partitions {
    for item in p {
      out.push(item)
      if out.length() >= n {
        return out
      }
    }
  }
  out
}

///|
/// Collect all elements from all partitions into a flat `Array[T]`.
pub fn[T] DaskBag::collect(self : DaskBag[T]) -> Array[T] {
  let out : Array[T] = []
  for p in self.partitions {
    for item in p {
      out.push(item)
    }
  }
  out
}

///|
/// Deduplicate elements globally while preserving first-seen order.
pub fn[T : Eq + Hash] DaskBag::distinct(self : DaskBag[T]) -> DaskBag[T] {
  let seen : Map[T, Bool] = Map([])
  let out : Array[Array[T]] = []
  for p in self.partitions {
    let uniq : Array[T] = []
    for item in p {
      if !seen.contains(item) {
        seen[item] = true
        uniq.push(item)
      }
    }
    if !uniq.is_empty() {
      out.push(uniq)
    }
  }
  { partitions: out, }
}

///|
/// Partition-parallel fold grouped by key, orchestrated through `executor`.
pub async fn[T, K : Eq + Hash, V] DaskBag::fold_by_key(
  self : DaskBag[T],
  key_fn : (T) -> K,
  val_fn : (T) -> V,
  combine : (V, V) -> V,
  executor : &@moondask.Executor,
) -> Map[K, V] {
  let graph = @moondask.Graph::new()
  let locals : Array[Map[K, V]] = Array::make(self.partitions.length(), Map([]))
  let keys : Array[@moondask.Key] = []
  for idx in 0..<self.partitions.length() {
    let part = self.partitions[idx]
    let slot = idx
    let node_key = "bag-fold-\{idx}"
    graph.closure(node_key, [], fn(_inputs) {
      let acc : Map[K, V] = Map([])
      for item in part {
        let k = key_fn(item)
        let v = val_fn(item)
        match acc.get(k) {
          Some(prev) => acc[k] = combine(prev, v)
          None => acc[k] = v
        }
      }
      locals[slot] = acc
      Json::number(acc.length().to_double())
    })
    keys.push(node_key)
  }
  ignore(executor.run(graph))
  let merged : Map[K, V] = Map([])
  for part_map in locals {
    for k, v in part_map {
      match merged.get(k) {
        Some(prev) => merged[k] = combine(prev, v)
        None => merged[k] = v
      }
    }
  }
  merged
}

///|
/// Count element frequencies in parallel across partitions via `executor`.
pub async fn[T : Eq + Hash] DaskBag::frequencies(
  self : DaskBag[T],
  executor : &@moondask.Executor,
) -> Map[T, Int32] {
  self.fold_by_key(fn(x) { x }, fn(_x) { 1 }, fn(a, b) { a + b }, executor)
}

///|
/// Convert the flattened bag into a `DaskDelayed[Json]` node.
pub fn[T : ToJson] DaskBag::to_delayed(
  self : DaskBag[T],
  key? : @moondask.Key,
) -> @moondask.DaskDelayed[Json] raise {
  let flat = Json::array(self.collect().map(fn(x) { x.to_json() }))
  @moondask.DaskDelayed::pure(flat, key?)
}
