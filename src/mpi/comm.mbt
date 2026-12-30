///|
/// MPI communicator bound to a rank and world-rank mapping.
pub struct Comm {
  fabric : &Fabric
  my_rank : Int32
  world_ranks : Array[Int32]
  tag_base : Int32
}

///|
/// Construct a single rank communicator handle bound to a local `Fabric`.
pub fn Comm::of_rank(
  fabric : &Fabric,
  rank : Int32,
  size : Int32,
  tag_base~ : Int32 = 0,
) -> Comm {
  let n = if size < 1 { 1 } else { size }
  let ranks : Array[Int32] = []
  for r in 0..<n {
    ranks.push(r)
  }
  { fabric, my_rank: rank, world_ranks: ranks, tag_base, }
}

///|
/// Construct the `COMM_WORLD` communicator handles for `0..<size`.
pub fn Comm::world(fabric : &Fabric, size : Int32) -> Array[Comm] {
  let n = if size < 1 { 1 } else { size }
  let ranks : Array[Int32] = []
  for r in 0..<n {
    ranks.push(r)
  }
  let out : Array[Comm] = []
  for r in 0..<n {
    out.push({ fabric, my_rank: r, world_ranks: ranks, tag_base: 0, })
  }
  out
}

///|
pub fn Comm::rank(self : Comm) -> Int32 {
  self.my_rank
}

///|
pub fn Comm::size(self : Comm) -> Int32 {
  self.world_ranks.length()
}

///|
pub async fn Comm::send(
  self : Comm,
  dst : Int32,
  payload : Bytes,
  tag~ : Int32 = 0,
) -> Unit {
  if dst < 0 || dst >= self.size() {
    raise @moondask.Refused::Unknown(name="comm-rank:\{dst}")
  }
  self.fabric.send({
    src: self.world_ranks[self.my_rank],
    dst: self.world_ranks[dst],
    tag: self.tag_base + tag,
    payload,
  })
}

///|
pub async fn Comm::recv(self : Comm, src? : Int32, tag? : Int32) -> Envelope {
  let world_src = match src {
    Some(r) =>
      if r < 0 || r >= self.size() {
        raise @moondask.Refused::Unknown(name="comm-rank:\{r}")
      } else {
        Some(self.world_ranks[r])
      }
    None => None
  }
  let world_tag = match tag {
    Some(t) => Some(self.tag_base + t)
    None => None
  }
  self.fabric.recv(
    self.world_ranks[self.my_rank],
    src?=world_src,
    tag?=world_tag,
  )
}

///|
pub async fn Comm::sendrecv(
  self : Comm,
  dst : Int32,
  payload : Bytes,
  src? : Int32,
  send_tag~ : Int32 = 0,
  recv_tag? : Int32,
) -> Envelope {
  self.send(dst, payload, tag=send_tag)
  self.recv(src?, tag?=recv_tag)
}

///|
pub async fn Comm::barrier(self : Comm) -> Unit {
  ignore(self.allgather(b""))
}

///|
pub async fn Comm::bcast(self : Comm, root : Int32, payload : Bytes) -> Bytes {
  let tag = 9001
  if self.my_rank == root {
    for r in 0..<self.size() {
      if r != root {
        self.send(r, payload, tag~)
      }
    }
    payload
  } else {
    self.recv(src=root, tag~).payload
  }
}

///|
pub async fn Comm::scatter(
  self : Comm,
  root : Int32,
  chunks : Array[Bytes],
) -> Bytes {
  let tag = 9002
  if self.my_rank == root {
    if chunks.length() != self.size() {
      raise @moondask.Broken::Failed(
        key="mpi.scatter",
        reason="expected \{self.size()} chunks, got \{chunks.length()}",
      )
    }
    for r in 0..<self.size() {
      if r != root {
        self.send(r, chunks[r], tag~)
      }
    }
    chunks[root]
  } else {
    self.recv(src=root, tag~).payload
  }
}

///|
pub async fn Comm::gather(
  self : Comm,
  root : Int32,
  payload : Bytes,
) -> Array[Bytes] {
  let tag = 9003
  if self.my_rank == root {
    let out : Array[Bytes] = Array::make(self.size(), b"")
    out[root] = payload
    for r in 0..<self.size() {
      if r != root {
        out[r] = self.recv(src=r, tag~).payload
      }
    }
    out
  } else {
    self.send(root, payload, tag~)
    []
  }
}

///|
pub async fn Comm::allgather(self : Comm, payload : Bytes) -> Array[Bytes] {
  let tag = 9004
  for r in 0..<self.size() {
    if r != self.my_rank {
      self.send(r, payload, tag~)
    }
  }
  let out : Array[Bytes] = Array::make(self.size(), b"")
  out[self.my_rank] = payload
  for r in 0..<self.size() {
    if r != self.my_rank {
      out[r] = self.recv(src=r, tag~).payload
    }
  }
  out
}

///|
pub async fn Comm::alltoall(self : Comm, chunks : Array[Bytes]) -> Array[Bytes] {
  if chunks.length() != self.size() {
    raise @moondask.Broken::Failed(
      key="mpi.alltoall",
      reason="expected \{self.size()} chunks, got \{chunks.length()}",
    )
  }
  let tag = 9005
  for r in 0..<self.size() {
    if r != self.my_rank {
      self.send(r, chunks[r], tag~)
    }
  }
  let out : Array[Bytes] = Array::make(self.size(), b"")
  out[self.my_rank] = chunks[self.my_rank]
  for r in 0..<self.size() {
    if r != self.my_rank {
      out[r] = self.recv(src=r, tag~).payload
    }
  }
  out
}

///|
pub async fn Comm::reduce_f64(
  self : Comm,
  root : Int32,
  values : Array[Double],
  op : ReduceOp,
) -> Array[Double] {
  let gathered = self.gather(root, encode_f64(values))
  if self.my_rank != root {
    return []
  }
  let mut acc = decode_f64(gathered[0])
  for r in 1..<gathered.length() {
    acc = apply_reduce(op, acc, decode_f64(gathered[r]))
  }
  acc
}

///|
pub async fn Comm::allreduce_f64(
  self : Comm,
  values : Array[Double],
  op : ReduceOp,
) -> Array[Double] {
  let gathered = self.allgather(encode_f64(values))
  let mut acc = decode_f64(gathered[0])
  for r in 1..<gathered.length() {
    acc = apply_reduce(op, acc, decode_f64(gathered[r]))
  }
  acc
}

///|
pub async fn Comm::scan_f64(
  self : Comm,
  values : Array[Double],
  op : ReduceOp,
) -> Array[Double] {
  let gathered = self.allgather(encode_f64(values))
  let mut acc = decode_f64(gathered[0])
  for r in 1..<=self.my_rank {
    acc = apply_reduce(op, acc, decode_f64(gathered[r]))
  }
  acc
}

///|
/// Partition `self` into disjoint sub-communicators by `color` (negative `color`
/// excludes the rank and returns `None`), ordered by `(key, orig_rank)`.
pub async fn Comm::split(self : Comm, color : Int32, key~ : Int32 = 0) -> Comm? {
  let all = self.allgather(encode_i32_pair(color, key))
  if color < 0 {
    return None
  }
  let members : Array[(Int32, Int32, Int32)] = []
  for r in 0..<all.length() {
    let (c, k) = decode_i32_pair(all[r])
    if c == color {
      members.push((k, r, self.world_ranks[r]))
    }
  }
  members.sort_by(fn(a, b) { if a.0 != b.0 { a.0 - b.0 } else { a.1 - b.1 } })
  let sub_world : Array[Int32] = []
  let mut new_rank = 0
  for idx, m in members {
    sub_world.push(m.2)
    if m.1 == self.my_rank {
      new_rank = idx
    }
  }
  Some({
    fabric: self.fabric,
    my_rank: new_rank,
    world_ranks: sub_world,
    tag_base: self.tag_base + 1000,
  })
}
