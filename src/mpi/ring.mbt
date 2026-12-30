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
/// Elementwise in-place reduction directly on `acc` from `incoming` bytes for
/// `dtype`, including IEEE-754 `F16` and `Bf16` via `@moonnum/fp`.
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
        acc.put_f64(off, reduce_f64_val(op, acc.get_f64(off), cur.read_f64()))
      }
    @moonvec.F32 =>
      for i in 0..<count {
        let off = i * 4
        acc.put_f32(off, reduce_f32_val(op, acc.get_f32(off), cur.read_f32()))
      }
    @moonvec.F16 =>
      for i in 0..<count {
        let off = i * 2
        let a = @fp.F16::from_bits(acc.get_u16(off).reinterpret_as_uint()).to_f32()
        let b = @fp.F16::from_bits(cur.read_u16().reinterpret_as_uint()).to_f32()
        let r = @fp.F16::of_f32(reduce_f32_val(op, a, b))
        acc.put_u16(off, r.to_bits().reinterpret_as_int())
      }
    @moonvec.Bf16 =>
      for i in 0..<count {
        let off = i * 2
        let a = @fp.Bf16::from_bits(acc.get_u16(off).reinterpret_as_uint()).to_f32()
        let b = @fp.Bf16::from_bits(cur.read_u16().reinterpret_as_uint()).to_f32()
        let r = @fp.Bf16::of_f32(reduce_f32_val(op, a, b))
        acc.put_u16(off, r.to_bits().reinterpret_as_int())
      }
    @moonvec.I64 =>
      for i in 0..<count {
        let off = i * 8
        acc.put_i64(off, reduce_i64_val(op, acc.get_i64(off), cur.read_i64()))
      }
    @moonvec.I32 =>
      for i in 0..<count {
        let off = i * 4
        acc.put_i32(off, reduce_i32_val(op, acc.get_i32(off), cur.read_i32()))
      }
    @moonvec.I16 =>
      for i in 0..<count {
        let off = i * 2
        acc.put_i16(off, reduce_i32_val(op, acc.get_i16(off), cur.read_i16()))
      }
    @moonvec.I8 =>
      for i in 0..<count {
        acc.put_i8(i, reduce_i32_val(op, acc.get_i8(i), cur.read_i8()))
      }
    @moonvec.U64 =>
      for i in 0..<count {
        let off = i * 8
        acc.put_u64(off, reduce_u64_val(op, acc.get_u64(off), cur.read_u64()))
      }
    @moonvec.U32 =>
      for i in 0..<count {
        let off = i * 4
        acc.put_u32(off, reduce_u32_val(op, acc.get_u32(off), cur.read_u32()))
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
