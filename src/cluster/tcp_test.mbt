///|
async test "cluster executes over real loopback tcp workers with moonsd" {
  let sd = @memory.Registry::new()
  let reg = @kernels.registry()
  let w1 = @cluster.TcpWorkerServer::start(
    reg,
    sd,
    service="tcp-calc",
    id="tcp-1",
  )
  let w2 = @cluster.TcpWorkerServer::start(
    reg,
    sd,
    service="tcp-calc",
    id="tcp-2",
  )

  let graph = @moondask.Graph::new()
  graph.call(
    "p1",
    [],
    name="sum_range",
    args=Json::object({
      "start": Json::number(0.0),
      "count": Json::number(50.0),
    }),
  )
  graph.call(
    "p2",
    [],
    name="sum_range",
    args=Json::object({
      "start": Json::number(50.0),
      "count": Json::number(50.0),
    }),
  )
  graph.call("total", ["p1", "p2"], name="add")

  let want = @local.Local::new(registry=reg).run(graph)
  let cluster = @cluster.Cluster::new(
    sd,
    service="tcp-calc",
    transport=@cluster.TcpTransport::new(),
  )
  let outcome = @async.with_timeout(5000, async fn() {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, allow_failure=true, async fn() { w1.serve() })
      group.spawn_bg(no_wait=true, allow_failure=true, async fn() { w2.serve() })
      cluster.run(graph)
    })
  })
  w1.deregister()
  w2.deregister()
  inspect(outcome.is_ok(), content="true")
  inspect(outcome.get("total") == want.get("total"), content="true")
}
