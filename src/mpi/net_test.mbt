// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
async test "TcpFabric discovers ranks via moonsd and runs allreduce_ring over loopback" {
  let reg = @memory.Registry::new()
  let service = "mpi-ring-test"
  let f0 = @mpi.TcpFabric::start(0, reg, service~)
  let f1 = @mpi.TcpFabric::start(1, reg, service~)
  let f2 = @mpi.TcpFabric::start(2, reg, service~)
  let discovered = @mpi.discover_ranks(reg, service~, expected_size=3)
  assert_eq(discovered.length(), 3)
  assert_eq(discovered[0].rank, 0)
  assert_eq(discovered[1].rank, 1)
  assert_eq(discovered[2].rank, 2)
  f0.connect_peers(reg, service~, world_size=3)
  f1.connect_peers(reg, service~, world_size=3)
  f2.connect_peers(reg, service~, world_size=3)
  let c0 = @mpi.Comm::of_rank(f0, 0, 3)
  let c1 = @mpi.Comm::of_rank(f1, 1, 3)
  let c2 = @mpi.Comm::of_rank(f2, 2, 3)
  let out : Array[Array[Double]] = Array::make(3, [])
  @async.with_timeout(5000, async fn() {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, allow_failure=true, async fn() { f0.serve() })
      group.spawn_bg(no_wait=true, allow_failure=true, async fn() { f1.serve() })
      group.spawn_bg(no_wait=true, allow_failure=true, async fn() { f2.serve() })
      let comms = [c0, c1, c2]
      for r in 0..<3 {
        group.spawn_bg(async fn() {
          let buf = @slice.MutByteSlice::alloc(24)
          buf.put_f64(0, (r + 1).to_double())
          buf.put_f64(8, (r + 1).to_double() * 2.0)
          buf.put_f64(16, (r + 1).to_double() * 3.0)
          comms[r].allreduce_ring(buf, @moonvec.F64, @mpi.Sum)
          out[r] = [buf.get_f64(0), buf.get_f64(8), buf.get_f64(16)]
        })
      }
    })
  })
  f0.close()
  f1.close()
  f2.close()
  for r in 0..<3 {
    assert_eq(out[r], [6.0, 12.0, 18.0])
  }
}
