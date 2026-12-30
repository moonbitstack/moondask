// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A 1D array partitioned into fixed-size `@moonvec.NDArray` chunks for
/// parallel and distributed graph execution.
pub struct ChunkedArray {
  chunks : Array[@moonvec.NDArray]
  chunk_size : Int32
  total_len : Int32
  dtype : @moonvec.DType
}

///|
fn vec_fault(op : String, err : Error) -> Error {
  @moondask.Broken::Failed(key=op, reason=@moondask.describe(err))
}

///|
fn encode_doubles_json(values : Array[Double]) -> Json {
  Json::array(values.map(fn(v) { Json::number(v) }))
}

///|
fn decode_doubles_json(json : Json) -> Array[Double] raise {
  let fixed = @moondask.doubles(json)
  let out : Array[Double] = []
  for v in fixed {
    out.push(v)
  }
  out
}

///|
pub fn ChunkedArray::from_array(
  values : Array[Double],
  chunk_size~ : Int32,
  dtype~ : @moonvec.DType = @moonvec.F64,
) -> ChunkedArray raise {
  let cs = if chunk_size < 1 { 1 } else { chunk_size }
  let total = values.length()
  let chunks : Array[@moonvec.NDArray] = []
  let mut offset = 0
  while offset < total {
    let end = if offset + cs < total { offset + cs } else { total }
    let slice : Array[Double] = []
    for i in offset..<end {
      slice.push(values[i])
    }
    let arr = @moonvec.array(slice, dtype~) catch {
      err => raise vec_fault("chunked.from_array", err)
    }
    chunks.push(arr)
    offset = end
  }
  { chunks, chunk_size: cs, total_len: total, dtype, }
}

///|
pub fn ChunkedArray::from_ndarray(
  nd : @moonvec.NDArray,
  chunk_size~ : Int32,
) -> ChunkedArray raise {
  let vals = nd.to_doubles() catch {
    err => raise vec_fault("chunked.from_ndarray", err)
  }
  ChunkedArray::from_array(vals, chunk_size~, dtype=nd.dtype())
}

///|
pub fn ChunkedArray::zeros(
  len : Int32,
  chunk_size~ : Int32,
  dtype~ : @moonvec.DType = @moonvec.F64,
) -> ChunkedArray raise {
  let n = if len < 0 { 0 } else { len }
  let cs = if chunk_size < 1 { 1 } else { chunk_size }
  let chunks : Array[@moonvec.NDArray] = []
  let mut remaining = n
  while remaining > 0 {
    let take = if remaining < cs { remaining } else { cs }
    let arr = @moonvec.zeros([take], dtype~) catch {
      err => raise vec_fault("chunked.zeros", err)
    }
    chunks.push(arr)
    remaining = remaining - take
  }
  { chunks, chunk_size: cs, total_len: n, dtype, }
}

///|
pub fn ChunkedArray::ones(
  len : Int32,
  chunk_size~ : Int32,
  dtype~ : @moonvec.DType = @moonvec.F64,
) -> ChunkedArray raise {
  let n = if len < 0 { 0 } else { len }
  let cs = if chunk_size < 1 { 1 } else { chunk_size }
  let chunks : Array[@moonvec.NDArray] = []
  let mut remaining = n
  while remaining > 0 {
    let take = if remaining < cs { remaining } else { cs }
    let arr = @moonvec.ones([take], dtype~) catch {
      err => raise vec_fault("chunked.ones", err)
    }
    chunks.push(arr)
    remaining = remaining - take
  }
  { chunks, chunk_size: cs, total_len: n, dtype, }
}

///|
pub fn ChunkedArray::arange(
  start~ : Double,
  stop~ : Double,
  step~ : Double = 1.0,
  chunk_size~ : Int32,
  dtype~ : @moonvec.DType = @moonvec.F64,
) -> ChunkedArray raise {
  let nd = @moonvec.arange(start~, stop~, step~, dtype~) catch {
    err => raise vec_fault("chunked.arange", err)
  }
  ChunkedArray::from_ndarray(nd, chunk_size~)
}

///|
pub fn ChunkedArray::num_chunks(self : ChunkedArray) -> Int32 {
  self.chunks.length()
}

///|
pub fn ChunkedArray::len(self : ChunkedArray) -> Int32 {
  self.total_len
}

///|
pub fn ChunkedArray::chunk(
  self : ChunkedArray,
  index : Int32,
) -> @moonvec.NDArray? {
  if index < 0 || index >= self.chunks.length() {
    None
  } else {
    Some(self.chunks[index])
  }
}

///|
pub fn ChunkedArray::to_ndarray(self : ChunkedArray) -> @moonvec.NDArray raise {
  if self.chunks.is_empty() {
    return @moonvec.zeros([0], dtype=self.dtype) catch {
      err => raise vec_fault("chunked.to_ndarray", err)
    }
  }
  if self.chunks.length() == 1 {
    return self.chunks[0]
  }
  @moonvec.concatenate(self.chunks, axis=0) catch {
    err => raise vec_fault("chunked.to_ndarray", err)
  }
}

///|
pub fn ChunkedArray::rechunk(
  self : ChunkedArray,
  chunk_size : Int32,
) -> ChunkedArray raise {
  let nd = self.to_ndarray()
  ChunkedArray::from_ndarray(nd, chunk_size~)
}
