///|
/// Loopback/TCP worker server that registers its listening endpoint in
/// `@moonsd.Registrar` and serves `@moondask/worker` line requests.
pub struct TcpWorkerServer {
  server : @socket.TcpServer
  endpoint : @moonsd.Endpoint
  registry : @moondask.Registry
  registrar : &@moonsd.Registrar
  mut lease : @moonsd.Lease?
}

///|
pub async fn TcpWorkerServer::start(
  registry : @moondask.Registry,
  registrar : &@moonsd.Registrar,
  service~ : String,
  id~ : String,
  host~ : String = "127.0.0.1",
  port~ : Int32 = 0,
) -> TcpWorkerServer {
  let addr = @socket.Addr::parse("\{host}:\{port}")
  let server = @socket.TcpServer::TcpServer(addr, reuse_addr=true)
  let bound_port = server.addr.port()
  let endpoint = @moonsd.Endpoint::new(host, bound_port, id~)
  let lease = registrar.register(service, endpoint, 60)
  { server, endpoint, registry, registrar, lease: Some(lease), }
}

///|
pub fn TcpWorkerServer::endpoint(self : TcpWorkerServer) -> @moonsd.Endpoint {
  self.endpoint
}

///|
pub async fn TcpWorkerServer::serve(self : TcpWorkerServer) -> Unit {
  self.server.run_forever(
    async fn(conn, _peer) {
      match conn.read_until("\n") {
        Some(line) => {
          let reply = @worker.handle(self.registry, line)
          conn.write(reply + "\n")
        }
        None => ()
      }
    },
    allow_failure=true,
  )
}

///|
pub async fn TcpWorkerServer::deregister(self : TcpWorkerServer) -> Unit {
  match self.lease {
    Some(l) => {
      self.registrar.deregister(l)
      self.lease = None
    }
    None => ()
  }
}

///|
pub async fn TcpWorkerServer::close(self : TcpWorkerServer) -> Unit {
  self.deregister()
  self.server.close()
}

///|
/// TCP transport sending one JSON-line request per RPC to a worker endpoint.
pub struct TcpTransport {}

///|
pub fn TcpTransport::new() -> TcpTransport {
  TcpTransport::{ }
}

///|
pub impl Transport for TcpTransport with fn call(
  _self,
  endpoint : @moonsd.Endpoint,
  request : @moondask.Request,
) -> @moondask.Reply raise @moondask.Fault {
  let parsed = Ok(@socket.Addr::parse("\{endpoint.host}:\{endpoint.port}")) catch {
    _ => Err(())
  }
  let conn = match parsed {
    Ok(addr) =>
      @socket.Tcp::connect(addr) catch {
        error =>
          raise @moondask.Fault::Aborted(
            reason="connect \{endpoint.address()}: \{error}",
          )
      }
    Err(_) =>
      @socket.Tcp::connect_to_host(endpoint.host, port=endpoint.port) catch {
        error =>
          raise @moondask.Fault::Aborted(
            reason="connect \{endpoint.address()}: \{error}",
          )
      }
  }
  let line = @moondask.encode(request.to_json()) + "\n"
  conn.write(line) catch {
    error => {
      conn.close()
      raise @moondask.Fault::Aborted(reason="write \{endpoint.id}: \{error}")
    }
  }
  let resp = conn.read_until("\n") catch {
    error => {
      conn.close()
      raise @moondask.Fault::Aborted(reason="read \{endpoint.id}: \{error}")
    }
  }
  conn.close()
  match resp {
    None => raise @moondask.Fault::Aborted(reason="eof from \{endpoint.id}")
    Some(text) => @moondask.Reply::from_json(@moondask.decode(text))
  }
}
