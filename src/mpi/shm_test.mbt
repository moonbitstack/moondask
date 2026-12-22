///|
async test "ShmFabric routes envelopes with src/tag filtering" {
  let fab = @mpi.ShmFabric::new(capacity=16, slot_bytes=256)
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @mpi.Fabric::send(fab, @mpi.Envelope::{
        src: 1,
        dst: 0,
        tag: 10,
        payload: b"first",
      })
      @mpi.Fabric::send(fab, @mpi.Envelope::{
        src: 2,
        dst: 0,
        tag: 20,
        payload: b"second",
      })
      @mpi.Fabric::send(fab, @mpi.Envelope::{
        src: 1,
        dst: 0,
        tag: 30,
        payload: b"third",
      })
    })
    let e2 = @mpi.Fabric::recv(fab, 0, src=2, tag=20)
    assert_eq(e2.payload, b"second")
    let e1 = @mpi.Fabric::recv(fab, 0, src=1, tag=10)
    assert_eq(e1.payload, b"first")
    let e3 = @mpi.Fabric::recv(fab, 0, tag=30)
    assert_eq(e3.payload, b"third")
  })
}
