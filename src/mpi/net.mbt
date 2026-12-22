// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Resolved network address for one MPI rank discovered via `@moonsd`.
#derive(Eq, Debug)
pub(all) struct RankEndpoint {
  rank : Int32
  host : String
  port : Int32
}

///|
fn write_u32_le(buf : @buffer.Buffer, v : Int32) -> Unit {
  let u = v.reinterpret_as_uint()
  buf.write_byte((u & 0xffU).to_byte())
  buf.write_byte(((u >> 8) & 0xffU).to_byte())
  buf.write_byte(((u >> 16) & 0xffU).to_byte())
  buf.write_byte(((u >> 24) & 0xffU).to_byte())
}

///|
fn read_i32_le(bytes : BytesView, off : Int32) -> Int32 {
  let u = bytes[off].to_uint() |
    (bytes[off + 1].to_uint() << 8) |
    (bytes[off + 2].to_uint() << 16) |
    (bytes[off + 3].to_uint() << 24)
  u.reinterpret_as_int()
}

///|
/// Encode an `Envelope` as a length-prefixed binary wire frame:
/// `[u32_le body_len][i32_le src][i32_le dst][i32_le tag][payload...]`.
pub fn encode_frame(env : Envelope) -> Bytes {
  let body_len = 12 + env.payload.length()
  let buf = @buffer.Buffer(capacity=4 + body_len)
  write_u32_le(buf, body_len)
  write_u32_le(buf, env.src)
  write_u32_le(buf, env.dst)
  write_u32_le(buf, env.tag)
  buf.write_bytesview(env.payload[:])
  buf.to_bytes()
}

///|
/// Decode a single length-prefixed binary wire frame from `bytes`, returning
/// `(envelope, bytes_consumed)`.
pub fn decode_frame(bytes : BytesView) -> (Envelope, Int32) raise {
  if bytes.length() < 16 {
    raise @moondask.Refused::Invalid(
      reason="truncated mpi frame header: \{bytes.length()} bytes",
    )
  }
  let body_len = read_i32_le(bytes, 0)
  if body_len < 12 {
    raise @moondask.Refused::Invalid(
      reason="invalid mpi frame body length: \{body_len}",
    )
  }
  let total = 4 + body_len
  if bytes.length() < total {
    raise @moondask.Refused::Invalid(
      reason="truncated mpi frame payload: need \{total}, got \{bytes.length()}",
    )
  }
  let src = read_i32_le(bytes, 4)
  let dst = read_i32_le(bytes, 8)
  let tag = read_i32_le(bytes, 12)
  let payload = bytes[16:total].to_owned()
  ({ src, dst, tag, payload, }, total)
}

///|
fn parse_rank_id(ep : @moonsd.Endpoint) -> Int32 raise {
  match ep.metadata.get("rank") {
    Some(text) =>
      @string.parse_int(text) catch {
        _ =>
          raise @moondask.Refused::Invalid(
            reason="invalid rank metadata '\{text}' on endpoint \{ep.id}",
          )
      }
    None => {
      let raw = if ep.id.has_prefix("rank-") {
        ep.id[5:].to_owned()
      } else {
        ep.id
      }
      @string.parse_int(raw) catch {
        _ =>
          raise @moondask.Refused::Invalid(
            reason="cannot parse rank from endpoint id '\{ep.id}'",
          )
      }
    }
  }
}

///|
/// Discover and sort MPI rank endpoints registered under `service` in `@moonsd`.
pub async fn discover_ranks(
  discovery : &@moonsd.Discovery,
  service~ : String,
  expected_size~ : Int32,
) -> Array[RankEndpoint] {
  let eps = discovery.resolve(service)
  let ranks : Array[RankEndpoint] = []
  for ep in eps {
    let rank = parse_rank_id(ep)
    ranks.push({ rank, host: ep.host, port: ep.port, })
  }
  ranks.sort_by(fn(a, b) { a.rank - b.rank })
  if expected_size > 0 && ranks.length() != expected_size {
    raise @moondask.Broken::Failed(
      key="mpi.discover_ranks",
      reason="expected \{expected_size} ranks for '\{service}', found \{ranks.length()}",
    )
  }
  ranks
}

///|
/// Portable framed in-process loopback `Fabric` validating `encode_frame` and
/// `decode_frame` on every target (`native`, `wasm`, `wasm-gc`, `js`).
pub struct LoopbackFrameFabric {
  priv mailboxes : Map[Int32, @aqueue.Queue[Bytes]]
  priv stash : Map[Int32, Array[Envelope]]
}

///|
/// Create a `LoopbackFrameFabric` for `size` ranks.
pub fn LoopbackFrameFabric::new(size : Int32) -> LoopbackFrameFabric {
  let mailboxes : Map[Int32, @aqueue.Queue[Bytes]] = Map([])
  let stash : Map[Int32, Array[Envelope]] = Map([])
  let n = if size < 1 { 1 } else { size }
  for r in 0..<n {
    mailboxes[r] = @aqueue.Queue::Queue(kind=@aqueue.Unbounded)
    stash[r] = []
  }
  { mailboxes, stash, }
}

///|
pub impl Fabric for LoopbackFrameFabric with fn send(self, env : Envelope) -> Unit raise {
  let frame = encode_frame(env)
  match self.mailboxes.get(env.dst) {
    Some(q) =>
      q.put(frame) catch {
        error =>
          raise @moondask.Broken::Aborted(reason=@moondask.describe(error))
      }
    None => raise @moondask.Refused::Unknown(name="rank:\{env.dst}")
  }
}

///|
pub impl Fabric for LoopbackFrameFabric with fn recv(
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
    let raw = q.get() catch {
      error => raise @moondask.Broken::Aborted(reason=@moondask.describe(error))
    }
    let (env, _) = decode_frame(raw[:])
    if matches_filter(env, src, tag) {
      return env
    }
    stash.push(env)
  }
}
