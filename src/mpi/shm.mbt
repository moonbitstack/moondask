///|
/// Shared-memory `Fabric` implementation backed by `moonsync/shm::ShmRing`.
/// Enables zero-copy ring-buffer IPC across `native`, `wasm`, `wasm-gc`, and `js`.
pub struct ShmFabric {
  ring : @shm.ShmRing
  inbox : Array[Envelope]
}

///|
/// Create a `ShmFabric` with the given ring `capacity` and `slot_bytes`.
pub fn ShmFabric::new(
  capacity~ : Int32 = 64,
  slot_bytes~ : Int32 = 4096,
) -> ShmFabric raise @moonsync.SyncError {
  { ring: @shm.ShmRing::new(capacity~, slot_bytes~), inbox: [], }
}

///|
fn encode_envelope(env : Envelope) -> Bytes {
  let buf = @buffer.Buffer(capacity=12 + env.payload.length())
  buf.write_int_le(env.src)
  buf.write_int_le(env.dst)
  buf.write_int_le(env.tag)
  buf.write_bytesview(env.payload[:])
  buf.to_bytes()
}

///|
fn decode_envelope(raw : Bytes) -> Envelope {
  let src = raw[0].to_int() |
    (raw[1].to_int() << 8) |
    (raw[2].to_int() << 16) |
    (raw[3].to_int() << 24)
  let dst = raw[4].to_int() |
    (raw[5].to_int() << 8) |
    (raw[6].to_int() << 16) |
    (raw[7].to_int() << 24)
  let tag = raw[8].to_int() |
    (raw[9].to_int() << 8) |
    (raw[10].to_int() << 16) |
    (raw[11].to_int() << 24)
  let payload = raw[12:].to_owned()
  { src, dst, tag, payload, }
}

///|
fn match_env(env : Envelope, dst : Int32, src : Int32?, tag : Int32?) -> Bool {
  if env.dst != dst {
    return false
  }
  match src {
    Some(s) => if env.src != s { return false }
    None => ()
  }
  match tag {
    Some(t) => if env.tag != t { return false }
    None => ()
  }
  true
}

///|
pub impl Fabric for ShmFabric with fn send(self, env) {
  let frame = encode_envelope(env)
  while !self.ring.try_push(frame[:]) {
    @async.pause()
  }
}

///|
pub impl Fabric for ShmFabric with fn recv(self, dst, src?, tag?) {
  while true {
    for i in 0..<self.inbox.length() {
      let env = self.inbox[i]
      if match_env(env, dst, src, tag) {
        ignore(self.inbox.remove(i))
        return env
      }
    }
    match self.ring.try_pop() {
      Some(raw) => {
        let env = decode_envelope(raw)
        if match_env(env, dst, src, tag) {
          return env
        }
        self.inbox.push(env)
      }
      None => @async.pause()
    }
  }
  abort("unreachable")
}
