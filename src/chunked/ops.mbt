// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Register portable chunk kernels for `Local`, `Process`, and `Cluster`.
pub fn register(registry : @moondask.Registry) -> Unit {
  registry.add("chunk.add", fn(inputs) raise {
    let a = decode_doubles_json(inputs.arg("a"))
    let b = decode_doubles_json(inputs.arg("b"))
    let out = @moonvec.add(@moonvec.array(a), @moonvec.array(b))
    encode_doubles_json(out.to_doubles())
  })
  registry.add("chunk.sub", fn(inputs) raise {
    let a = decode_doubles_json(inputs.arg("a"))
    let b = decode_doubles_json(inputs.arg("b"))
    let out : Array[Double] = []
    for i in 0..<a.length() {
      out.push(a[i] - b[i])
    }
    encode_doubles_json(out)
  })
  registry.add("chunk.mul", fn(inputs) raise {
    let a = decode_doubles_json(inputs.arg("a"))
    let b = decode_doubles_json(inputs.arg("b"))
    let out : Array[Double] = []
    for i in 0..<a.length() {
      out.push(a[i] * b[i])
    }
    encode_doubles_json(out)
  })
  registry.add("chunk.scale", fn(inputs) raise {
    let a = decode_doubles_json(inputs.arg("a"))
    let alpha = inputs.number("alpha")
    encode_doubles_json(a.map(fn(v) { v * alpha }))
  })
  registry.add("chunk.sum", fn(inputs) raise {
    let a = decode_doubles_json(inputs.arg("a"))
    if a.is_empty() {
      return Json::number(0.0)
    }
    let s = @moonvec.sum(@moonvec.array(a)).to_doubles()
    Json::number(s[0])
  })
  registry.add("chunk.min", fn(inputs) raise {
    let a = decode_doubles_json(inputs.arg("a"))
    let m = @moonvec.min(@moonvec.array(a)).to_doubles()
    Json::number(m[0])
  })
  registry.add("chunk.max", fn(inputs) raise {
    let a = decode_doubles_json(inputs.arg("a"))
    let m = @moonvec.max(@moonvec.array(a)).to_doubles()
    Json::number(m[0])
  })
  registry.add("chunk.dot", fn(inputs) raise {
    let a = decode_doubles_json(inputs.arg("a"))
    let b = decode_doubles_json(inputs.arg("b"))
    if a.is_empty() {
      return Json::number(0.0)
    }
    let d = @moonvec.dot(@moonvec.array(a), @moonvec.array(b)).to_doubles()
    Json::number(d[0])
  })
  registry.add("chunk.reduce_sum", fn(inputs) raise {
    let mut total = 0.0
    for key in inputs.deps.keys() {
      match inputs.dep(key) {
        Number(v, ..) => total = total + v
        _ => ()
      }
    }
    Json::number(total)
  })
  registry.add("chunk.reduce_min", fn(inputs) raise {
    let mut best = 0.0
    let mut has = false
    for key in inputs.deps.keys() {
      match inputs.dep(key) {
        Number(v, ..) =>
          if !has || v < best {
            best = v
            has = true
          }
        _ => ()
      }
    }
    Json::number(best)
  })
  registry.add("chunk.reduce_max", fn(inputs) raise {
    let mut best = 0.0
    let mut has = false
    for key in inputs.deps.keys() {
      match inputs.dep(key) {
        Number(v, ..) =>
          if !has || v > best {
            best = v
            has = true
          }
        _ => ()
      }
    }
    Json::number(best)
  })
}

///|
fn check_compatible(
  a : ChunkedArray,
  b : ChunkedArray,
  op : String,
) -> Unit raise {
  if a.total_len != b.total_len || a.chunks.length() != b.chunks.length() {
    raise @moondask.Broken::Failed(
      key=op,
      reason="shape mismatch: \{a.total_len} (\{a.chunks.length()} chunks) vs \{b.total_len} (\{b.chunks.length()} chunks)",
    )
  }
}

///|
async fn binary_chunk_op(
  a : ChunkedArray,
  b : ChunkedArray,
  op : String,
  executor : &@moondask.Executor,
) -> ChunkedArray {
  check_compatible(a, b, op)
  let graph = @moondask.Graph::new()
  let keys : Array[@moondask.Key] = []
  for i in 0..<a.chunks.length() {
    let va = a.chunks[i].to_doubles() catch { err => raise vec_fault(op, err) }
    let vb = b.chunks[i].to_doubles() catch { err => raise vec_fault(op, err) }
    let key = "c-\{i}"
    graph.call(
      key,
      [],
      name=op,
      args=Json::object({
        "a": encode_doubles_json(va),
        "b": encode_doubles_json(vb),
      }),
    )
    keys.push(key)
  }
  let outcome = executor.run(graph)
  let out_chunks : Array[@moonvec.NDArray] = []
  for key in keys {
    let vals = decode_doubles_json(outcome.get(key))
    let nd = @moonvec.array(vals, dtype=a.dtype) catch {
      err => raise vec_fault(op, err)
    }
    out_chunks.push(nd)
  }
  {
    chunks: out_chunks,
    chunk_size: a.chunk_size,
    total_len: a.total_len,
    dtype: a.dtype,
  }
}

///|
pub async fn ChunkedArray::add(
  self : ChunkedArray,
  other : ChunkedArray,
  executor : &@moondask.Executor,
) -> ChunkedArray {
  binary_chunk_op(self, other, "chunk.add", executor)
}

///|
pub async fn ChunkedArray::sub(
  self : ChunkedArray,
  other : ChunkedArray,
  executor : &@moondask.Executor,
) -> ChunkedArray {
  binary_chunk_op(self, other, "chunk.sub", executor)
}

///|
pub async fn ChunkedArray::mul(
  self : ChunkedArray,
  other : ChunkedArray,
  executor : &@moondask.Executor,
) -> ChunkedArray {
  binary_chunk_op(self, other, "chunk.mul", executor)
}

///|
pub async fn ChunkedArray::scale(
  self : ChunkedArray,
  alpha : Double,
  executor : &@moondask.Executor,
) -> ChunkedArray {
  self.map_blocks(
    "chunk.scale",
    executor,
    extra_args=Json::object({ "alpha": Json::number(alpha) }),
  )
}

///|
pub async fn ChunkedArray::map_blocks(
  self : ChunkedArray,
  task_name : String,
  executor : &@moondask.Executor,
  extra_args~ : Json = Json::null(),
) -> ChunkedArray {
  let graph = @moondask.Graph::new()
  let keys : Array[@moondask.Key] = []
  for i in 0..<self.chunks.length() {
    let vals = self.chunks[i].to_doubles() catch {
      err => raise vec_fault(task_name, err)
    }
    let fields : Map[String, Json] = Map([])
    fields["a"] = encode_doubles_json(vals)
    match extra_args {
      Object(extra) =>
        for k in extra.keys() {
          fields[k] = extra.get(k).unwrap()
        }
      _ => ()
    }
    let key = "m-\{i}"
    graph.call(key, [], name=task_name, args=Json::object(fields))
    keys.push(key)
  }
  let outcome = executor.run(graph)
  let out_chunks : Array[@moonvec.NDArray] = []
  for key in keys {
    let vals = decode_doubles_json(outcome.get(key))
    let nd = @moonvec.array(vals, dtype=self.dtype) catch {
      err => raise vec_fault(task_name, err)
    }
    out_chunks.push(nd)
  }
  {
    chunks: out_chunks,
    chunk_size: self.chunk_size,
    total_len: self.total_len,
    dtype: self.dtype,
  }
}

///|
async fn reduce_scalar(
  arr : ChunkedArray,
  map_op : String,
  reduce_op : String,
  executor : &@moondask.Executor,
) -> Double {
  if arr.total_len == 0 {
    return 0.0
  }
  let graph = @moondask.Graph::new()
  let keys : Array[@moondask.Key] = []
  for i in 0..<arr.chunks.length() {
    let vals = arr.chunks[i].to_doubles() catch {
      err => raise vec_fault(map_op, err)
    }
    let key = "p-\{i}"
    graph.call(
      key,
      [],
      name=map_op,
      args=Json::object({ "a": encode_doubles_json(vals) }),
    )
    keys.push(key)
  }
  graph.call("total", keys, name=reduce_op)
  let outcome = executor.run(graph)
  match outcome.get("total") {
    Number(v, ..) => v
    _ => raise @moondask.Broken::Failed(key=reduce_op, reason="expected number")
  }
}

///|
pub async fn ChunkedArray::sum(
  self : ChunkedArray,
  executor : &@moondask.Executor,
) -> Double {
  reduce_scalar(self, "chunk.sum", "chunk.reduce_sum", executor)
}

///|
pub async fn ChunkedArray::mean(
  self : ChunkedArray,
  executor : &@moondask.Executor,
) -> Double {
  if self.total_len == 0 {
    return 0.0
  }
  self.sum(executor) / self.total_len.to_double()
}

///|
pub async fn ChunkedArray::min(
  self : ChunkedArray,
  executor : &@moondask.Executor,
) -> Double {
  reduce_scalar(self, "chunk.min", "chunk.reduce_min", executor)
}

///|
pub async fn ChunkedArray::max(
  self : ChunkedArray,
  executor : &@moondask.Executor,
) -> Double {
  reduce_scalar(self, "chunk.max", "chunk.reduce_max", executor)
}

///|
pub async fn ChunkedArray::dot(
  self : ChunkedArray,
  other : ChunkedArray,
  executor : &@moondask.Executor,
) -> Double {
  check_compatible(self, other, "chunk.dot")
  if self.total_len == 0 {
    return 0.0
  }
  let graph = @moondask.Graph::new()
  let keys : Array[@moondask.Key] = []
  for i in 0..<self.chunks.length() {
    let va = self.chunks[i].to_doubles() catch {
      err => raise vec_fault("chunk.dot", err)
    }
    let vb = other.chunks[i].to_doubles() catch {
      err => raise vec_fault("chunk.dot", err)
    }
    let key = "d-\{i}"
    graph.call(
      key,
      [],
      name="chunk.dot",
      args=Json::object({
        "a": encode_doubles_json(va),
        "b": encode_doubles_json(vb),
      }),
    )
    keys.push(key)
  }
  graph.call("total", keys, name="chunk.reduce_sum")
  let outcome = executor.run(graph)
  match outcome.get("total") {
    Number(v, ..) => v
    _ =>
      raise @moondask.Broken::Failed(key="chunk.dot", reason="expected number")
  }
}
