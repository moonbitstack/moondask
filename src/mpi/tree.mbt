// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv enum PendingOp {
  SendOp(dst~ : Int32, payload~ : Bytes, tag~ : Int32)
  RecvOp(src~ : Int32?, tag~ : Int32?)
}

///|
/// Non-blocking MPI communication handle returned by `Comm::isend` and
/// `Comm::irecv` for compute-communication overlap.
pub struct RequestHandle {
  priv comm : Comm
  priv op : PendingOp
  priv mut completed : Bool
  priv mut result : Envelope?
}

///|
/// Return true once `wait` has completed for this request.
pub fn RequestHandle::is_done(self : RequestHandle) -> Bool {
  self.completed
}

///|
/// Complete the pending non-blocking send or receive operation.
pub async fn RequestHandle::wait(self : RequestHandle) -> Envelope? {
  if self.completed {
    return self.result
  }
  match self.op {
    SendOp(dst~, payload~, tag~) => {
      self.comm.send(dst, payload, tag~)
      self.result = None
    }
    RecvOp(src~, tag~) => {
      let env = self.comm.recv(src?, tag?)
      self.result = Some(env)
    }
  }
  self.completed = true
  self.result
}

///|
/// Initiate a non-blocking point-to-point send.
pub fn Comm::isend(
  self : Comm,
  dst : Int32,
  payload : Bytes,
  tag~ : Int32 = 0,
) -> RequestHandle raise {
  if dst < 0 || dst >= self.size() {
    raise @moondask.Refused::Unknown(name="comm-rank:\{dst}")
  }
  {
    comm: self,
    op: SendOp(dst~, payload~, tag~),
    completed: false,
    result: None,
  }
}

///|
/// Initiate a non-blocking point-to-point receive.
pub fn Comm::irecv(
  self : Comm,
  src? : Int32,
  tag? : Int32,
) -> RequestHandle raise {
  match src {
    Some(r) =>
      if r < 0 || r >= self.size() {
        raise @moondask.Refused::Unknown(name="comm-rank:\{r}")
      }
    None => ()
  }
  { comm: self, op: RecvOp(src~, tag~), completed: false, result: None, }
}

///|
/// Wait concurrently for all pending `RequestHandle` operations so paired
/// `isend`/`irecv` exchanges cannot deadlock.
pub async fn wait_all(handles : Array[RequestHandle]) -> Array[Envelope?] {
  let tasks = handles.map(fn(h) {
    async fn() {
      @async.pause()
      h.wait()
    }
  })
  @async.all(
    tasks,
    max_concurrent=if handles.is_empty() { 1 } else { handles.length() },
  ) catch {
    error => raise @moondask.Broken::Aborted(reason=@moondask.describe(error))
  }
}

///|
fn highest_pow2_le(n : Int32) -> Int32 {
  let mut p = 1
  while p * 2 <= n {
    p = p * 2
  }
  p
}

///|
/// Binomial-tree zero-copy broadcast from `root` in `ceil(log2(P))` steps.
pub async fn Comm::bcast_tree(
  self : Comm,
  root : Int32,
  buf : @slice.MutByteSlice,
) -> Unit {
  let world = self.size()
  if root < 0 || root >= world {
    raise @moondask.Refused::Unknown(name="comm-rank:\{root}")
  }
  if world <= 1 {
    return
  }
  let vrank = (self.my_rank - root + world) % world
  let mut mask = 1
  let mut step = 0
  while mask < world {
    let tag = 9400 + step
    if vrank < mask {
      let target_v = vrank + mask
      if target_v < world {
        let dst = (target_v + root) % world
        self.send(dst, buf.to_bytes(), tag~)
      }
    } else if vrank < mask * 2 {
      let src_v = vrank - mask
      let src = (src_v + root) % world
      let env = self.recv(src~, tag~)
      if env.payload.length() != buf.length() {
        raise @moondask.Refused::Invalid(
          reason="bcast_tree length mismatch: \{env.payload.length()} vs \{buf.length()}",
        )
      }
      buf.copy_from(env.payload[:])
    }
    mask = mask * 2
    step = step + 1
  }
}

///|
/// Low-latency Rabenseifner recursive halving-doubling (or recursive doubling
/// for small tensors) allreduce in-place over `buf`.
///
/// Returns the number of communication steps executed (`<= 2 * log2(P)` for
/// power-of-two communicators).
pub async fn Comm::allreduce_tree(
  self : Comm,
  buf : @slice.MutByteSlice,
  dtype : @moonvec.DType,
  op : ReduceOp,
) -> Int32 {
  let world = self.size()
  let nbytes = buf.length()
  let elem_size = dtype.item_size()
  if elem_size <= 0 || nbytes % elem_size != 0 {
    raise @moondask.Refused::Invalid(
      reason="allreduce_tree length \{nbytes} not aligned to \{dtype.name()}",
    )
  }
  if world <= 1 || nbytes == 0 {
    return 0
  }
  let p2 = highest_pow2_le(world)
  let rem = world - p2
  let mut steps = 0

  // Step 0 (non-power-of-two): fold extra ranks >= p2 into their paired partner < rem.
  if rem > 0 {
    if self.my_rank >= p2 {
      let partner = self.my_rank - p2
      self.send(partner, buf.to_bytes(), tag=9500)
      let env = self.recv(src=partner, tag=9501)
      buf.copy_from(env.payload[:])
      return 2
    } else if self.my_rank < rem {
      let partner = self.my_rank + p2
      let env = self.recv(src=partner, tag=9500)
      apply_reduce_slice(op, dtype, buf, env.payload[:])
      steps = steps + 1
    }
  }

  let total_elems = nbytes / elem_size
  let use_doubling = total_elems < p2

  if use_doubling {
    // Recursive doubling: log2(p2) bidirectional steps.
    let mut dist = 1
    let mut round = 0
    while dist < p2 {
      let peer = self.my_rank ^ dist
      let tag = 9510 + round
      let send_bytes = buf.to_bytes()
      let recv_env = self.sendrecv(
        peer,
        send_bytes,
        src=peer,
        send_tag=tag,
        recv_tag=tag,
      )
      apply_reduce_slice(op, dtype, buf, recv_env.payload[:])
      dist = dist * 2
      round = round + 1
      steps = steps + 1
    }
  } else {
    // Rabenseifner recursive halving (reduce-scatter) + doubling (allgather).
    let mut mask = p2 / 2
    let mut seg_start = 0
    let mut seg_len = total_elems
    let starts : Array[Int32] = []
    let lens : Array[Int32] = []
    let peers : Array[Int32] = []
    let mut round = 0
    while mask >= 1 {
      let peer = self.my_rank ^ mask
      let left_len = seg_len / 2
      let right_len = seg_len - left_len
      let send_is_right = (self.my_rank & mask) == 0
      let (s_elem, s_cnt, k_elem, k_cnt) = if send_is_right {
        (seg_start + left_len, right_len, seg_start, left_len)
      } else {
        (seg_start, left_len, seg_start + left_len, right_len)
      }
      starts.push(s_elem)
      lens.push(s_cnt)
      peers.push(peer)
      let tag = 9520 + round
      let send_payload = buf
        .sub(s_elem * elem_size, end=(s_elem + s_cnt) * elem_size)
        .to_bytes()
      let recv_env = self.sendrecv(
        peer,
        send_payload,
        src=peer,
        send_tag=tag,
        recv_tag=tag,
      )
      apply_reduce_slice(
        op,
        dtype,
        buf.sub(k_elem * elem_size, end=(k_elem + k_cnt) * elem_size),
        recv_env.payload[:],
      )
      seg_start = k_elem
      seg_len = k_cnt
      mask = mask / 2
      round = round + 1
      steps = steps + 1
    }
    // Reverse doubling allgather phase.
    let mut r = starts.length() - 1
    while r >= 0 {
      let peer = peers[r]
      let recv_elem = starts[r]
      let recv_cnt = lens[r]
      let tag = 9560 + r
      let send_payload = buf
        .sub(seg_start * elem_size, end=(seg_start + seg_len) * elem_size)
        .to_bytes()
      let recv_env = self.sendrecv(
        peer,
        send_payload,
        src=peer,
        send_tag=tag,
        recv_tag=tag,
      )
      buf
      .sub(recv_elem * elem_size, end=(recv_elem + recv_cnt) * elem_size)
      .copy_from(recv_env.payload[:])
      let new_start = if recv_elem < seg_start { recv_elem } else { seg_start }
      seg_start = new_start
      seg_len = seg_len + recv_cnt
      steps = steps + 1
      r = r - 1
    }
  }

  // Final step (non-power-of-two): send reduced buffer back to extra ranks >= p2.
  if rem > 0 && self.my_rank < rem {
    let partner = self.my_rank + p2
    self.send(partner, buf.to_bytes(), tag=9501)
    steps = steps + 1
  }
  steps
}
