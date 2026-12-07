///|
async test "chunked operations match direct moonvec on local and cluster" {
  let reg = @moondask.Registry::new()
  @chunked.register(reg)
  let local_exec = @local.Local::new(registry=reg, concurrency=2)

  let sd = @memory.Registry::new()
  ignore(
    sd.register(
      "chunk-svc",
      @moonsd.Endpoint::new("127.0.0.1", 9301, id="w1"),
      60,
    ),
  )
  ignore(
    sd.register(
      "chunk-svc",
      @moonsd.Endpoint::new("127.0.0.1", 9302, id="w2"),
      60,
    ),
  )
  let transport = @cluster.InProcessTransport::new()
  transport.register("w1", reg)
  transport.register("w2", reg)
  let cluster_exec = @cluster.Cluster::new(sd, service="chunk-svc", transport~)

  let a_vals = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0]
  let b_vals = [2.0, 1.0, 0.5, 4.0, 3.0, 2.0, 1.0]
  let a = @chunked.ChunkedArray::from_array(a_vals, chunk_size=3)
  let b = @chunked.ChunkedArray::from_array(b_vals, chunk_size=3)

  let vec_a = @moonvec.array(a_vals)
  let vec_b = @moonvec.array(b_vals)

  let sum_local = a.add(b, local_exec)
  let sum_cluster = a.add(b, cluster_exec)
  let want_add = @moonvec.add(vec_a, vec_b).to_doubles()
  assert_eq(sum_local.to_ndarray().to_doubles(), want_add)
  assert_eq(sum_cluster.to_ndarray().to_doubles(), want_add)

  let want_sum = @moonvec.sum(vec_a).to_doubles()[0]
  let want_min = @moonvec.min(vec_a).to_doubles()[0]
  let want_max = @moonvec.max(vec_a).to_doubles()[0]
  let want_dot = @moonvec.dot(vec_a, vec_b).to_doubles()[0]

  inspect(a.sum(local_exec) == want_sum, content="true")
  inspect(a.sum(cluster_exec) == want_sum, content="true")
  inspect(a.mean(local_exec) == want_sum / 7.0, content="true")
  inspect(a.min(cluster_exec) == want_min, content="true")
  inspect(a.max(cluster_exec) == want_max, content="true")
  inspect(a.dot(b, local_exec) == want_dot, content="true")
  inspect(a.dot(b, cluster_exec) == want_dot, content="true")

  let scaled = a.scale(2.0, cluster_exec)
  assert_eq(scaled.to_ndarray().to_doubles(), [
    2.0, 4.0, 6.0, 8.0, 10.0, 12.0, 14.0,
  ])
}
