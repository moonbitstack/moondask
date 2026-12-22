///|
#derive(Eq, Debug)
pub(all) enum ReduceOp {
  Sum
  Prod
  Min
  Max
}

///|
#derive(Eq, Debug)
pub(all) struct Envelope {
  src : Int32
  dst : Int32
  tag : Int32
  payload : Bytes
}

///|
/// Transport fabric for MPI-style rank-to-rank message passing.
pub(open) trait Fabric {
  async fn send(Self, env : Envelope) -> Unit
  async fn recv(Self, dst : Int32, src? : Int32, tag? : Int32) -> Envelope
}

///|
/// In-memory multi-rank fabric supporting out-of-order selective `(src, tag)` receive.
pub struct MemoryFabric {
  priv mailboxes : Map[Int32, @aqueue.Queue[Envelope]]
  priv stash : Map[Int32, Array[Envelope]]
}

///|
pub fn MemoryFabric::new(size : Int32) -> MemoryFabric {
  let mailboxes : Map[Int32, @aqueue.Queue[Envelope]] = Map([])
  let stash : Map[Int32, Array[Envelope]] = Map([])
  let n = if size < 1 { 1 } else { size }
  for r in 0..<n {
    mailboxes[r] = @aqueue.Queue::Queue(kind=@aqueue.Unbounded)
    stash[r] = []
  }
  { mailboxes, stash, }
}

///|
fn matches_filter(env : Envelope, src : Int32?, tag : Int32?) -> Bool {
  let src_ok = match src {
    Some(s) => env.src == s
    None => true
  }
  let tag_ok = match tag {
    Some(t) => env.tag == t
    None => true
  }
  src_ok && tag_ok
}

///|
pub impl Fabric for MemoryFabric with fn send(self, env : Envelope) -> Unit raise {
  match self.mailboxes.get(env.dst) {
    Some(q) =>
      q.put(env) catch {
        error =>
          raise @moondask.Broken::Aborted(reason=@moondask.describe(error))
      }
    None => raise @moondask.Refused::Unknown(name="rank:\{env.dst}")
  }
}

///|
pub impl Fabric for MemoryFabric with fn recv(
  self,
  dst : Int32,
  src? : Int32,
  tag? : Int32,
) -> Envelope raise {
  let stash = match self.stash.get(dst) {
    Some(s) => s
    None => raise @moondask.Refused::Unknown(name="rank:\{dst}")
  }
  for i in 0..<stash.length() {
    if matches_filter(stash[i], src, tag) {
      return stash.remove(i)
    }
  }
  let q = self.mailboxes.get(dst).unwrap()
  for ;; {
    let env = q.get() catch {
      error => raise @moondask.Broken::Aborted(reason=@moondask.describe(error))
    }
    if matches_filter(env, src, tag) {
      return env
    }
    stash.push(env)
  }
}

///|
/// Encode `Array[Double]` to IEEE-754 little-endian `Bytes`.
pub fn encode_f64(values : Array[Double]) -> Bytes {
  let buf = Array::make(values.length() * 8, Byte::default())
  for i, v in values {
    let bits = v.reinterpret_as_uint64()
    let base = i * 8
    for b in 0..<8 {
      buf[base + b] = ((bits >> (b * 8)) & 0xffUL).to_byte()
    }
  }
  Bytes::from_array(buf)
}

///|
/// Decode IEEE-754 little-endian `Bytes` to `Array[Double]`.
pub fn decode_f64(bytes : Bytes) -> Array[Double] raise {
  if bytes.length() % 8 != 0 {
    raise @moondask.Broken::Failed(
      key="mpi.decode_f64",
      reason="byte length \{bytes.length()} is not a multiple of 8",
    )
  }
  let count = bytes.length() / 8
  let out : Array[Double] = Array::make(count, 0.0)
  for i in 0..<count {
    let base = i * 8
    let mut bits = 0UL
    for b in 0..<8 {
      bits = bits | (bytes[base + b].to_uint64() << (b * 8))
    }
    out[i] = bits.reinterpret_as_double()
  }
  out
}

///|
/// Elementwise reduction across two `Array[Double]` slices.
pub fn apply_reduce(
  op : ReduceOp,
  a : Array[Double],
  b : Array[Double],
) -> Array[Double] raise {
  if a.length() != b.length() {
    raise @moondask.Broken::Failed(
      key="mpi.reduce",
      reason="length mismatch \{a.length()} vs \{b.length()}",
    )
  }
  let out : Array[Double] = Array::make(a.length(), 0.0)
  for i in 0..<a.length() {
    out[i] = match op {
      Sum => a[i] + b[i]
      Prod => a[i] * b[i]
      Min => if a[i] < b[i] { a[i] } else { b[i] }
      Max => if a[i] > b[i] { a[i] } else { b[i] }
    }
  }
  out
}

///|
/// MPI communicator bound to a rank and world-rank mapping.
pub struct Comm {
  fabric : &Fabric
  my_rank : Int32
  world_ranks : Array[Int32]
  tag_base : Int32
}

///|
/// Construct a single rank communicator handle bound to a local `Fabric`
/// (used by multi-process/TCP ranks where each node owns its own `TcpFabric`).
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
fn encode_i32_pair(a : Int32, b : Int32) -> Bytes {
  let buf = Array::make(8, Byte::default())
  let ua = a.reinterpret_as_uint()
  let ub = b.reinterpret_as_uint()
  for i in 0..<4 {
    buf[i] = ((ua >> (i * 8)) & 0xffU).to_byte()
    buf[4 + i] = ((ub >> (i * 8)) & 0xffU).to_byte()
  }
  Bytes::from_array(buf)
}

///|
fn decode_i32_pair(bytes : Bytes) -> (Int32, Int32) {
  let mut ua = 0U
  let mut ub = 0U
  for i in 0..<4 {
    ua = ua | (bytes[i].to_uint() << (i * 8))
    ub = ub | (bytes[4 + i].to_uint() << (i * 8))
  }
  (ua.reinterpret_as_int(), ub.reinterpret_as_int())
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

///|
fn reduce_f64_val(op : ReduceOp, a : Double, b : Double) -> Double {
  match op {
    Sum => a + b
    Prod => a * b
    Min => if a < b { a } else { b }
    Max => if a > b { a } else { b }
  }
}

///|
fn reduce_f32_val(op : ReduceOp, a : Float, b : Float) -> Float {
  match op {
    Sum => a + b
    Prod => a * b
    Min => if a < b { a } else { b }
    Max => if a > b { a } else { b }
  }
}

///|
fn reduce_i64_val(op : ReduceOp, a : Int64, b : Int64) -> Int64 {
  match op {
    Sum => a + b
    Prod => a * b
    Min => if a < b { a } else { b }
    Max => if a > b { a } else { b }
  }
}

///|
fn reduce_i32_val(op : ReduceOp, a : Int32, b : Int32) -> Int32 {
  match op {
    Sum => a + b
    Prod => a * b
    Min => if a < b { a } else { b }
    Max => if a > b { a } else { b }
  }
}

///|
fn reduce_u64_val(op : ReduceOp, a : UInt64, b : UInt64) -> UInt64 {
  match op {
    Sum => a + b
    Prod => a * b
    Min => if a < b { a } else { b }
    Max => if a > b { a } else { b }
  }
}

///|
fn reduce_u32_val(op : ReduceOp, a : UInt32, b : UInt32) -> UInt32 {
  match op {
    Sum => a + b
    Prod => a * b
    Min => if a < b { a } else { b }
    Max => if a > b { a } else { b }
  }
}

///|
/// Elementwise in-place reduction directly on `acc` from `incoming` bytes for `dtype`.
pub fn apply_reduce_slice(
  op : ReduceOp,
  dtype : @moonvec.DType,
  acc : @slice.MutByteSlice,
  incoming : BytesView,
) -> Unit raise {
  let nbytes = acc.length()
  if nbytes != incoming.length() {
    raise @moondask.Refused::Invalid(
      reason="slice byte length mismatch: \{nbytes} vs \{incoming.length()}",
    )
  }
  let elem_size = dtype.item_size()
  if elem_size <= 0 || nbytes % elem_size != 0 {
    raise @moondask.Refused::Invalid(
      reason="slice length \{nbytes} not aligned to dtype \{dtype.name()}",
    )
  }
  let count = nbytes / elem_size
  let cur = @slice.Cursor::of(incoming)
  match dtype {
    @moonvec.F64 =>
      for i in 0..<count {
        let off = i * 8
        let a = acc.get_f64(off)
        let b = cur.read_f64()
        acc.put_f64(off, reduce_f64_val(op, a, b))
      }
    @moonvec.F32 =>
      for i in 0..<count {
        let off = i * 4
        let a = acc.get_f32(off)
        let b = cur.read_f32()
        acc.put_f32(off, reduce_f32_val(op, a, b))
      }
    @moonvec.I64 =>
      for i in 0..<count {
        let off = i * 8
        let a = acc.get_i64(off)
        let b = cur.read_i64()
        acc.put_i64(off, reduce_i64_val(op, a, b))
      }
    @moonvec.I32 =>
      for i in 0..<count {
        let off = i * 4
        let a = acc.get_i32(off)
        let b = cur.read_i32()
        acc.put_i32(off, reduce_i32_val(op, a, b))
      }
    @moonvec.I16 =>
      for i in 0..<count {
        let off = i * 2
        let a = acc.get_i16(off)
        let b = cur.read_i16()
        acc.put_i16(off, reduce_i32_val(op, a, b))
      }
    @moonvec.I8 =>
      for i in 0..<count {
        let a = acc.get_i8(i)
        let b = cur.read_i8()
        acc.put_i8(i, reduce_i32_val(op, a, b))
      }
    @moonvec.U64 =>
      for i in 0..<count {
        let off = i * 8
        let a = acc.get_u64(off)
        let b = cur.read_u64()
        acc.put_u64(off, reduce_u64_val(op, a, b))
      }
    @moonvec.U32 =>
      for i in 0..<count {
        let off = i * 4
        let a = acc.get_u32(off)
        let b = cur.read_u32()
        acc.put_u32(off, reduce_u32_val(op, a, b))
      }
    @moonvec.U16 =>
      for i in 0..<count {
        let off = i * 2
        let a = acc.get_u16(off).reinterpret_as_uint()
        let b = cur.read_u16().reinterpret_as_uint()
        acc.put_u16(off, reduce_u32_val(op, a, b).reinterpret_as_int())
      }
    @moonvec.U8 =>
      for i in 0..<count {
        let a = acc.get_u8(i).reinterpret_as_uint()
        let b = cur.read_u8().reinterpret_as_uint()
        acc.put_u8(i, reduce_u32_val(op, a, b).reinterpret_as_int())
      }
    _ =>
      raise @moondask.Refused::Invalid(
        reason="unsupported reduce dtype: \{dtype.name()}",
      )
  }
}

///|
/// Zero-copy broadcast directly into `buf` from `root`.
pub async fn Comm::bcast_slice(
  self : Comm,
  root : Int32,
  buf : @slice.MutByteSlice,
) -> Unit {
  let tag = 9010
  if self.my_rank == root {
    let payload = buf.to_bytes()
    for r in 0..<self.size() {
      if r != root {
        self.send(r, payload, tag~)
      }
    }
  } else {
    let env = self.recv(src=root, tag~)
    if env.payload.length() != buf.length() {
      raise @moondask.Refused::Invalid(
        reason="bcast_slice length mismatch: \{env.payload.length()} vs \{buf.length()}",
      )
    }
    buf.copy_from(env.payload[:])
  }
}

///|
/// Ring reduce-scatter across `P` ranks: `send_buf` (`P * seg_bytes`) -> `recv_buf` (`seg_bytes`).
pub async fn Comm::reduce_scatter(
  self : Comm,
  send_buf : @slice.MutByteSlice,
  recv_buf : @slice.MutByteSlice,
  dtype : @moonvec.DType,
  op : ReduceOp,
) -> Unit {
  let world = self.size()
  let seg_bytes = recv_buf.length()
  if send_buf.length() != seg_bytes * world {
    raise @moondask.Refused::Invalid(
      reason="reduce_scatter send_buf must be \{seg_bytes * world} bytes, got \{send_buf.length()}",
    )
  }
  let elem_size = dtype.item_size()
  if elem_size <= 0 || seg_bytes % elem_size != 0 {
    raise @moondask.Refused::Invalid(
      reason="reduce_scatter segment \{seg_bytes} not aligned to \{dtype.name()}",
    )
  }
  if world == 1 || seg_bytes == 0 {
    recv_buf.copy_from_slice(send_buf)
    return
  }
  let work = @slice.MutByteSlice::alloc(send_buf.length())
  work.copy_from_slice(send_buf)
  let next = (self.my_rank + 1) % world
  let prev = (self.my_rank - 1 + world) % world
  for step in 0..<(world - 1) {
    let send_seg = (self.my_rank - 1 - step + world * 2) % world
    let recv_seg = (self.my_rank - 2 - step + world * 2) % world
    let tag = 9100 + step
    let s_off = send_seg * seg_bytes
    let r_off = recv_seg * seg_bytes
    let payload = work.sub(s_off, end=s_off + seg_bytes).to_bytes()
    self.send(next, payload, tag~)
    let env = self.recv(src=prev, tag~)
    apply_reduce_slice(
      op,
      dtype,
      work.sub(r_off, end=r_off + seg_bytes),
      env.payload[:],
    )
  }
  let my_off = self.my_rank * seg_bytes
  recv_buf.copy_from_slice(work.sub(my_off, end=my_off + seg_bytes))
}

///|
/// Bandwidth-optimal Ring segmented allreduce in-place over `buf` for any element count.
pub async fn Comm::allreduce_ring(
  self : Comm,
  buf : @slice.MutByteSlice,
  dtype : @moonvec.DType,
  op : ReduceOp,
) -> Unit {
  let world = self.size()
  let nbytes = buf.length()
  let elem_size = dtype.item_size()
  if elem_size <= 0 || nbytes % elem_size != 0 {
    raise @moondask.Refused::Invalid(
      reason="allreduce_ring length \{nbytes} not aligned to \{dtype.name()}",
    )
  }
  if world <= 1 || nbytes == 0 {
    return
  }
  let total_elems = nbytes / elem_size
  let seg_bounds = fn(seg : Int32) -> (Int32, Int32) {
    let s = total_elems * seg / world * elem_size
    let e = total_elems * (seg + 1) / world * elem_size
    (s, e)
  }
  let next = (self.my_rank + 1) % world
  let prev = (self.my_rank - 1 + world) % world
  // Phase 1: Reduce-Scatter
  for step in 0..<(world - 1) {
    let send_seg = (self.my_rank - step + world) % world
    let recv_seg = (self.my_rank - step - 1 + world) % world
    let (s0, s1) = seg_bounds(send_seg)
    let (r0, r1) = seg_bounds(recv_seg)
    let tag = 9200 + step
    let payload = if s1 > s0 { buf.sub(s0, end=s1).to_bytes() } else { b"" }
    self.send(next, payload, tag~)
    let env = self.recv(src=prev, tag~)
    if r1 > r0 {
      apply_reduce_slice(op, dtype, buf.sub(r0, end=r1), env.payload[:])
    }
  }
  // Phase 2: Allgather
  for step in 0..<(world - 1) {
    let send_seg = (self.my_rank + 1 - step + world) % world
    let recv_seg = (self.my_rank - step + world) % world
    let (s0, s1) = seg_bounds(send_seg)
    let (r0, r1) = seg_bounds(recv_seg)
    let tag = 9300 + step
    let payload = if s1 > s0 { buf.sub(s0, end=s1).to_bytes() } else { b"" }
    self.send(next, payload, tag~)
    let env = self.recv(src=prev, tag~)
    if r1 > r0 {
      buf.sub(r0, end=r1).copy_from(env.payload[:])
    }
  }
}

///|
/// In-place multi-dtype slice allreduce (delegates to `allreduce_ring`).
pub async fn Comm::allreduce_slice(
  self : Comm,
  buf : @slice.MutByteSlice,
  dtype : @moonvec.DType,
  op : ReduceOp,
) -> Unit {
  self.allreduce_ring(buf, dtype, op)
}
