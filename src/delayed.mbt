// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct DelayedCounter {
  mut n : Int64
}

///|
let delayed_counter : DelayedCounter = { n: 0L, }

///|
fn next_delayed_key(prefix : String) -> Key {
  let id = delayed_counter.n
  delayed_counter.n = id + 1L
  "\{prefix}-\{id}"
}

///|
/// Strongly typed lazy computation backed by a `Graph` and `Codec`.
pub struct DaskDelayed[T] {
  graph : Graph
  output_key : Key
  decode : (Json) -> T raise Error
}

///|
/// Lift a concrete value into a `DaskDelayed[T]` node.
pub fn[T : Codec] DaskDelayed::pure(
  value : T,
  key? : Key,
) -> DaskDelayed[T] raise {
  let k = match key {
    Some(k) => k
    None => next_delayed_key("pure")
  }
  let g = Graph::new()
  let encoded = payload_to_json(value.to_payload())
  g.closure(k, [], fn(_inputs) { encoded })
  {
    graph: g,
    output_key: k,
    decode: fn(j) raise Error { T::from_payload(json_to_payload(j)) },
  }
}

///|
/// Transform the output of a `DaskDelayed[T]` lazily.
pub fn[T, U : Codec] DaskDelayed::map(
  self : DaskDelayed[T],
  f : (T) -> U raise Error,
  key? : Key,
) -> DaskDelayed[U] raise Refused {
  let k = match key {
    Some(k) => k
    None => next_delayed_key("map")
  }
  let g = self.graph.copy()
  let parent_key = self.output_key
  let parent_decode = self.decode
  g.closure(k, [parent_key], fn(inputs) raise Error {
    let val = parent_decode(inputs.dep(parent_key))
    let mapped = f(val)
    payload_to_json(mapped.to_payload())
  })
  {
    graph: g,
    output_key: k,
    decode: fn(j) raise Error { U::from_payload(json_to_payload(j)) },
  }
}

///|
/// Combine two independent `DaskDelayed` computations into one.
pub fn[T, U, V : Codec] DaskDelayed::zip(
  self : DaskDelayed[T],
  other : DaskDelayed[U],
  f : (T, U) -> V raise Error,
  key? : Key,
) -> DaskDelayed[V] raise Refused {
  let k = match key {
    Some(k) => k
    None => next_delayed_key("zip")
  }
  let g = self.graph.copy()
  for ok in other.graph.keys() {
    if !g.contains(ok) {
      g.add(other.graph.get(ok).unwrap())
    }
  }
  let lk = self.output_key
  let rk = other.output_key
  let ld = self.decode
  let rd = other.decode
  g.closure(k, [lk, rk], fn(inputs) raise Error {
    let lv = ld(inputs.dep(lk))
    let rv = rd(inputs.dep(rk))
    let out = f(lv, rv)
    payload_to_json(out.to_payload())
  })
  {
    graph: g,
    output_key: k,
    decode: fn(j) raise Error { V::from_payload(json_to_payload(j)) },
  }
}

///|
/// Monadic bind over `DaskDelayed`.
pub fn[T, U : Codec] DaskDelayed::flat_map(
  self : DaskDelayed[T],
  f : (T) -> DaskDelayed[U] raise Error,
  key? : Key,
) -> DaskDelayed[U] raise Refused {
  let k = match key {
    Some(k) => k
    None => next_delayed_key("bind")
  }
  let g = self.graph.copy()
  let parent_key = self.output_key
  let parent_decode = self.decode
  g.closure(k, [parent_key], fn(inputs) raise Error {
    let val = parent_decode(inputs.dep(parent_key))
    let inner = f(val)
    let sub_vals : Map[Key, Json] = Map([])
    for ik in inner.graph.topological() {
      let task = inner.graph.get(ik).unwrap()
      match task.body {
        Fn(h) => {
          let dep_map : Map[Key, Json] = Map([])
          for dk in task.deps {
            dep_map[dk] = sub_vals.get(dk).unwrap()
          }
          sub_vals[ik] = h(Inputs::new(deps=dep_map))
        }
        _ => raise Refused::Invalid(reason="flat_map inner graph must be Fn")
      }
    }
    sub_vals.get(inner.output_key).unwrap()
  })
  {
    graph: g,
    output_key: k,
    decode: fn(j) raise Error { U::from_payload(json_to_payload(j)) },
  }
}

///|
/// Underlying DAG built by this delayed computation.
pub fn[T] DaskDelayed::graph(self : DaskDelayed[T]) -> Graph {
  self.graph
}

///|
/// Output key of this delayed node in its graph.
pub fn[T] DaskDelayed::key(self : DaskDelayed[T]) -> Key {
  self.output_key
}

///|
/// Execute the delayed computation on `executor` and decode its typed result.
pub async fn[T] DaskDelayed::compute(
  self : DaskDelayed[T],
  executor : &Executor,
) -> T {
  let outcome = executor.run(self.graph)
  let raw = outcome.get(self.output_key)
  (self.decode)(raw)
}

///|
fn payload_to_json(payload : Payload) -> Json {
  match payload {
    Json(j) => j
    InMemory(b) | Fory(b) => {
      let bytes_arr : Array[Json] = []
      for i in 0..<b.length() {
        bytes_arr.push(Json::number(b[i].to_int().to_double()))
      }
      Json::object({ "__md_bytes": Json::array(bytes_arr) })
    }
    BufferRef(h) => {
      let bytes_arr : Array[Json] = []
      for i in 0..<h.data.length() {
        bytes_arr.push(Json::number(h.data[i].to_int().to_double()))
      }
      Json::object({
        "__md_bytes": Json::array(bytes_arr),
        "__md_id": Json::string(h.id),
      })
    }
  }
}

///|
fn json_to_payload(j : Json) -> Payload {
  match j {
    Object(fields) =>
      match fields.get("__md_bytes") {
        Some(Array(arr)) => {
          let buf : Array[Byte] = Array::make(arr.length(), Byte::default())
          for i, item in arr {
            match item {
              Number(n, ..) => buf[i] = n.to_int().to_byte()
              _ => ()
            }
          }
          Payload::Fory(Bytes::from_array(buf))
        }
        _ => Payload::Json(j)
      }
    _ => Payload::Json(j)
  }
}
