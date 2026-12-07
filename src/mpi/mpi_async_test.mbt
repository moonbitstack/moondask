///|
async test "mpi point-to-point selective tag receive" {
  let fabric = @mpi.MemoryFabric::new(2)
  let comms = @mpi.Comm::world(fabric, 2)
  @async.with_task_group(group => {
    group.spawn_bg(async fn() {
      comms[0].send(1, b"first", tag=10)
      comms[0].send(1, b"second", tag=20)
    })
    group.spawn_bg(async fn() {
      // Receive tag 20 before tag 10 to verify stash ordering.
      let b = comms[1].recv(src=0, tag=20)
      let a = comms[1].recv(src=0, tag=10)
      inspect(b.payload == b"second", content="true")
      inspect(a.payload == b"first", content="true")
    })
  })
}

///|
async test "mpi collectives across 4 ranks" {
  let fabric = @mpi.MemoryFabric::new(4)
  let comms = @mpi.Comm::world(fabric, 4)
  let results : Array[
    (Bytes, Array[Double], Array[Double], Array[Bytes], Int32),
  ] = Array::make(4, (b"", [], [], [], 0))
  @async.with_task_group(group => {
    for r in 0..<4 {
      group.spawn_bg(async fn() {
        let comm = comms[r]
        let b = comm.bcast(0, if r == 0 { b"cfg" } else { b"" })
        let sc = comm.scatter(
          0,
          if r == 0 {
            [b"c0", b"c1", b"c2", b"c3"]
          } else {
            []
          },
        )
        let _ = comm.gather(0, sc)
        let ag = comm.allgather(sc)
        let a2a = comm.alltoall([
          Bytes::from_array([r.to_byte()]),
          Bytes::from_array([(r + 10).to_byte()]),
          Bytes::from_array([(r + 20).to_byte()]),
          Bytes::from_array([(r + 30).to_byte()]),
        ])
        let _ = comm.reduce_f64(0, [r.to_double() + 1.0], @mpi.Sum)
        let ar = comm.allreduce_f64([r.to_double() + 1.0], @mpi.Sum)
        let sn = comm.scan_f64([r.to_double() + 1.0], @mpi.Sum)
        comm.barrier()
        let sub = comm.split(r % 2, key=-r)
        let sub_rank = match sub {
          Some(s) => s.rank()
          None => -1
        }
        ignore((b, ag))
        results[r] = (sc, ar, sn, a2a, sub_rank)
      })
    }
  })
  inspect(results[0].0 == b"c0", content="true")
  inspect(results[3].0 == b"c3", content="true")
  assert_eq(results[2].1, [10.0])
  assert_eq(results[0].2, [1.0])
  assert_eq(results[1].2, [3.0])
  assert_eq(results[2].2, [6.0])
  assert_eq(results[3].2, [10.0])
  // Rank 3 has negative key -3 among odd ranks {1, 3}, so it becomes sub_rank 0.
  inspect(results[3].4, content="0")
  inspect(results[1].4, content="1")
}

///|
async test "mpi allreduce across 8 ranks" {
  let fabric = @mpi.MemoryFabric::new(8)
  let comms = @mpi.Comm::world(fabric, 8)
  let out : Array[Array[Double]] = Array::make(8, [])
  @async.with_task_group(group => {
    for r in 0..<8 {
      group.spawn_bg(async fn() {
        out[r] = comms[r].allreduce_f64([1.0, (r + 1).to_double()], @mpi.Sum)
      })
    }
  })
  for r in 0..<8 {
    assert_eq(out[r], [8.0, 36.0])
  }
}
