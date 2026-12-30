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
struct MemoryFabric {
  mailboxes : Map[Int32, @aqueue.Queue[Envelope]]
  stash : Map[Int32, Array[Envelope]]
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
/// Encode `Array[Double]` to IEEE-754 little-endian `Bytes` via `@slice`.
pub fn encode_f64(values : Array[Double]) -> Bytes {
  try! ({
    let out = @slice.MutByteSlice::alloc(values.length() * 8)
    for i, v in values {
      out.put_f64(i * 8, v)
    }
    out.to_bytes()
  })
}

///|
/// Decode IEEE-754 little-endian `Bytes` to `Array[Double]` via `@slice`.
pub fn decode_f64(bytes : Bytes) -> Array[Double] raise {
  if bytes.length() % 8 != 0 {
    raise @moondask.Broken::Failed(
      key="mpi.decode_f64",
      reason="byte length \{bytes.length()} is not a multiple of 8",
    )
  }
  let count = bytes.length() / 8
  let cur = @slice.Cursor::of(bytes[:])
  let out : Array[Double] = Array::make(count, 0.0)
  for i in 0..<count {
    out[i] = cur.read_f64()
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
fn encode_i32_pair(a : Int32, b : Int32) -> Bytes {
  try! ({
    let out = @slice.MutByteSlice::alloc(8)
    out.put_i32(0, a)
    out.put_i32(4, b)
    out.to_bytes()
  })
}

///|
fn decode_i32_pair(bytes : Bytes) -> (Int32, Int32) {
  let cur = @slice.Cursor::of(bytes[:])
  let a = cur.read_i32() catch { _ => 0 }
  let b = cur.read_i32() catch { _ => 0 }
  (a, b)
}
