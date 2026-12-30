///|
async test "cluster executes DAG identically to local and performs work stealing" {
  let sd = @memory.Registry::new()
  let ep1 = @moonsd.Endpoint::new("127.0.0.1", 9001, id="w1")
  let ep2 = @moonsd.Endpoint::new("127.0.0.1", 9002, id="w2")
  ignore(sd.register("compute", ep1, 60))
  ignore(sd.register("compute", ep2, 60))

  let reg = @kernels.registry()
  let transport = @cluster.InProcessTransport::new()
  transport.register("w1", reg)
  transport.register("w2", reg)
  // Slow down w2 so fast w1 finishes its queue and steals from w2.
  transport.set_delay("w2", 15)

  let graph = @moondask.Graph::new()
  let parts : Array[@moondask.Key] = []
  for i in 0..<8 {
    let key = "s-\{i}"
    graph.call(
      key,
      [],
      name="sum_range",
      args=Json::object({
        "start": Json::number((i * 100).to_double()),
        "count": Json::number(100.0),
      }),
    )
    parts.push(key)
  }
  graph.call("total", parts, name="add")

  let local_runner = @local.Local::new(registry=reg)
  let want = local_runner.run(graph)

  let cluster = @cluster.Cluster::new(sd, service="compute", transport~)
  let got = cluster.run(graph)
  inspect(got.is_ok(), content="true")
  inspect(got.get("total") == want.get("total"), content="true")
  inspect(cluster.stats().dispatches >= 9, content="true")
  inspect(cluster.stats().steals > 0, content="true")
}

///|
async test "cluster fails over and retries when a worker fails" {
  let sd = @memory.Registry::new()
  ignore(
    sd.register(
      "compute",
      @moonsd.Endpoint::new("127.0.0.1", 9101, id="bad"),
      60,
    ),
  )
  ignore(
    sd.register(
      "compute",
      @moonsd.Endpoint::new("127.0.0.1", 9102, id="good"),
      60,
    ),
  )

  let reg = @kernels.registry()
  let transport = @cluster.InProcessTransport::new()
  transport.register("bad", reg)
  transport.register("good", reg)
  transport.set_failed("bad", true)

  let graph = @moondask.Graph::new()
  graph.call(
    "a",
    [],
    name="sum_range",
    args=Json::object({
      "start": Json::number(0.0),
      "count": Json::number(10.0),
    }),
  )
  graph.call(
    "b",
    [],
    name="sum_range",
    args=Json::object({
      "start": Json::number(10.0),
      "count": Json::number(10.0),
    }),
  )
  graph.call("sum", ["a", "b"], name="add")

  let local_runner = @local.Local::new(registry=reg)
  let want = local_runner.run(graph)

  let cluster = @cluster.Cluster::new(
    sd,
    service="compute",
    transport~,
    retries=2,
  )
  let outcome = cluster.run(graph)
  inspect(outcome.is_ok(), content="true")
  inspect(outcome.get("sum") == want.get("sum"), content="true")
  inspect(cluster.stats().retries >= 1, content="true")
}

///|
async test "cluster refuses non-portable closures" {
  let sd = @memory.Registry::new()
  ignore(
    sd.register(
      "compute",
      @moonsd.Endpoint::new("127.0.0.1", 9201, id="w1"),
      60,
    ),
  )
  let transport = @cluster.InProcessTransport::new()
  let graph = @moondask.Graph::new()
  graph.closure("c", [], fn(_inputs) { Json::number(1.0) })
  let cluster = @cluster.Cluster::new(sd, service="compute", transport~)
  let rejected = Ok(cluster.run(graph)) catch {
    @moondask.Refused::NotPortable(key~) => Err(key)
    _ => Err("other")
  }
  inspect(rejected is Err("c"), content="true")
}
