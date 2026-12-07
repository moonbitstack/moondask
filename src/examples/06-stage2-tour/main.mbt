///|
async fn main {
  // 1. TBB parallel patterns
  let total = @tbb.parallel_reduce(
    1,
    101,
    0,
    grain=16,
    fn(begin, end, acc) {
      let mut s = acc
      for i in begin..<end {
        s = s + i
      }
      s
    },
    fn(a, b) { a + b },
  )
  println("tbb sum(1..100)=\{total}")

  // 2. Cluster + ChunkedArray with @moonsd
  let reg = @moondask.Registry::new()
  @chunked.register(reg)
  let sd = @memory.Registry::new()
  ignore(
    sd.register(
      "chunked-svc",
      @moonsd.Endpoint::new("127.0.0.1", 9401, id="w1"),
      60,
    ),
  )
  ignore(
    sd.register(
      "chunked-svc",
      @moonsd.Endpoint::new("127.0.0.1", 9402, id="w2"),
      60,
    ),
  )
  let transport = @cluster.InProcessTransport::new()
  transport.register("w1", reg)
  transport.register("w2", reg)
  let cluster = @cluster.Cluster::new(sd, service="chunked-svc", transport~)
  let arr = @chunked.ChunkedArray::arange(start=1.0, stop=9.0, chunk_size=3)
  let csum = arr.sum(cluster)
  println(
    "chunked cluster sum=\{csum} dispatches=\{cluster.stats().dispatches}",
  )

  // 3. ActorPool
  let sys = @actor.ActorSystem::new()
  let methods : Map[String, @actor.MethodFn] = Map([])
  methods["double"] = fn(state, args) {
    let v = match args {
      Number(n, ..) => n
      _ => 0.0
    }
    (state, Json::number(v * 2.0))
  }
  let pool = @actor.ActorPool::new(
    sys,
    2,
    @actor.ActorSpec::new("doubler", fn() { Json::null() }, methods),
  )
  let mapped = pool.map("double", [Json::number(3.0), Json::number(4.0)])
  println("actor pool results=\{mapped.length()}")
  pool.stop_all()

  // 4. MPI allreduce across 4 ranks
  let fabric = @mpi.MemoryFabric::new(4)
  let comms = @mpi.Comm::world(fabric, 4)
  let reduced : Array[Double] = [0.0]
  @async.with_task_group(group => {
    for r in 0..<4 {
      group.spawn_bg(async fn() {
        let out = comms[r].allreduce_f64([(r + 1).to_double()], @mpi.Sum)
        if r == 0 {
          reduced[0] = out[0]
        }
      })
    }
  })
  println("mpi allreduce=\{reduced[0]}")
}
