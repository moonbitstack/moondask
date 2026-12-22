// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Native TCP `Fabric` transporting length-prefixed binary `Envelope` frames
/// between ranks discovered through `@moonsd`.
pub struct TcpFabric {
  priv server : @socket.TcpServer
  priv my_rank : Int32
  priv endpoint : @moonsd.Endpoint
  priv registrar : &@moonsd.Registrar
  priv mut lease : @moonsd.Lease?
  priv peers : Map[Int32, @moonsd.Endpoint]
  priv inbox : @aqueue.Queue[Envelope]
  priv stash : Array[Envelope]
}

///|
/// Start a `TcpFabric` listener for `rank`, registering its endpoint with
/// `@moonsd.Registrar` under `service`.
pub async fn TcpFabric::start(
  rank : Int32,
  registrar : &@moonsd.Registrar,
  service~ : String,
  host~ : String = "127.0.0.1",
  port~ : Int32 = 0,
) -> TcpFabric {
  let addr = @socket.Addr::parse("\{host}:\{port}")
  let server = @socket.TcpServer::TcpServer(addr, reuse_addr=true)
  let bound_port = server.addr.port()
  let metadata : Map[String, String] = Map([])
  metadata["rank"] = rank.to_string()
  let endpoint = @moonsd.Endpoint::new(
    host,
    bound_port,
    id="rank-\{rank}",
    metadata~,
  )
  let lease = registrar.register(service, endpoint, 60)
  {
    server,
    my_rank: rank,
    endpoint,
    registrar,
    lease: Some(lease),
    peers: Map([]),
    inbox: @aqueue.Queue::Queue(kind=@aqueue.Unbounded),
    stash: [],
  }
}

///|
/// Bound `@moonsd.Endpoint` for this rank.
pub fn TcpFabric::endpoint(self : TcpFabric) -> @moonsd.Endpoint {
  self.endpoint
}

///|
/// Resolve peer endpoints for `0..<world_size` from `@moonsd.Discovery`.
pub async fn TcpFabric::connect_peers(
  self : TcpFabric,
  discovery : &@moonsd.Discovery,
  service~ : String,
  world_size~ : Int32,
) -> Unit {
  let ranks = discover_ranks(discovery, service~, expected_size=world_size)
  for r in ranks {
    self.peers[r.rank] = @moonsd.Endpoint::new(
      r.host,
      r.port,
      id="rank-\{r.rank}",
    )
  }
}

///|
/// Serve incoming length-prefixed binary `Envelope` frames until closed.
pub async fn TcpFabric::serve(self : TcpFabric) -> Unit {
  self.server.run_forever(
    async fn(conn, _peer) {
      let header = conn.read_exactly(16) catch { _ => return }
      let body_len = read_i32_le(header[:], 0)
      if body_len < 12 {
        return
      }
      let payload_len = body_len - 12
      let payload = if payload_len > 0 {
        conn.read_exactly(payload_len) catch {
          _ => return
        }
      } else {
        b""
      }
      let src = read_i32_le(header[:], 4)
      let dst = read_i32_le(header[:], 8)
      let tag = read_i32_le(header[:], 12)
      self.inbox.put({ src, dst, tag, payload, }) catch {
        _ => ()
      }
    },
    allow_failure=true,
  )
}

///|
/// Deregister from `@moonsd` and close the listening TCP socket.
pub async fn TcpFabric::close(self : TcpFabric) -> Unit {
  match self.lease {
    Some(l) => {
      self.registrar.deregister(l)
      self.lease = None
    }
    None => ()
  }
  self.server.close()
}

///|
pub impl Fabric for TcpFabric with fn send(self, env : Envelope) -> Unit raise {
  if env.dst == self.my_rank {
    self.inbox.put(env) catch {
      error => raise @moondask.Broken::Aborted(reason=@moondask.describe(error))
    }
    return
  }
  let ep = match self.peers.get(env.dst) {
    Some(e) => e
    None => raise @moondask.Refused::Unknown(name="rank:\{env.dst}")
  }
  let parsed = Ok(@socket.Addr::parse("\{ep.host}:\{ep.port}")) catch {
    _ => Err(())
  }
  let conn = match parsed {
    Ok(addr) =>
      @socket.Tcp::connect(addr) catch {
        error =>
          raise @moondask.Broken::Aborted(
            reason="connect rank \{env.dst} (\{ep.address()}): \{error}",
          )
      }
    Err(_) =>
      @socket.Tcp::connect_to_host(ep.host, port=ep.port) catch {
        error =>
          raise @moondask.Broken::Aborted(
            reason="connect rank \{env.dst} (\{ep.address()}): \{error}",
          )
      }
  }
  let frame = encode_frame(env)
  conn.write(frame) catch {
    error => {
      conn.close()
      raise @moondask.Broken::Aborted(reason="send rank \{env.dst}: \{error}")
    }
  }
  conn.close()
}

///|
pub impl Fabric for TcpFabric with fn recv(
  self,
  dst : Int32,
  src? : Int32,
  tag? : Int32,
) -> Envelope raise {
  if dst != self.my_rank {
    raise @moondask.Refused::Invalid(
      reason="TcpFabric rank \{self.my_rank} cannot recv for dst \{dst}",
    )
  }
  for i in 0..<self.stash.length() {
    if matches_filter(self.stash[i], src, tag) {
      return self.stash.remove(i)
    }
  }
  for ;; {
    let env = self.inbox.get() catch {
      error => raise @moondask.Broken::Aborted(reason=@moondask.describe(error))
    }
    if matches_filter(env, src, tag) {
      return env
    }
    self.stash.push(env)
  }
}
