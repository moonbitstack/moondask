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

///|
async test "mpi bcast_slice and reduce_scatter across 4 ranks" {
  let fabric = @mpi.MemoryFabric::new(4)
  let comms = @mpi.Comm::world(fabric, 4)
  let bcast_out : Array[Array[Int32]] = Array::make(4, [])
  let rs_out : Array[Int32] = Array::make(4, 0)
  @async.with_task_group(group => {
    for r in 0..<4 {
      group.spawn_bg(async fn() {
        let comm = comms[r]
        let bbuf = @slice.MutByteSlice::alloc(8)
        if r == 0 {
          bbuf.put_i32(0, 111)
          bbuf.put_i32(4, 222)
        }
        comm.bcast_slice(0, bbuf)
        bcast_out[r] = [bbuf.get_i32(0), bbuf.get_i32(4)]

        let send_buf = @slice.MutByteSlice::alloc(16)
        for seg in 0..<4 {
          send_buf.put_i32(seg * 4, (r + 1) * 10 + seg)
        }
        let recv_buf = @slice.MutByteSlice::alloc(4)
        comm.reduce_scatter(send_buf, recv_buf, @moonvec.I32, @mpi.Sum)
        rs_out[r] = recv_buf.get_i32(0)
      })
    }
  })
  for r in 0..<4 {
    assert_eq(bcast_out[r], [111, 222])
    // Sum over r in 0..3 of ((r+1)*10 + seg) = 100 + 4*seg
    assert_eq(rs_out[r], 100 + 4 * r)
  }
}

///|
async test "mpi allreduce_ring 1, 3, and 4 ranks even and non-multiple counts cross-checked" {
  // 1 rank trivial case
  let f1 = @mpi.MemoryFabric::new(1)
  let c1 = @mpi.Comm::world(f1, 1)
  let buf1 = @slice.MutByteSlice::alloc(16)
  buf1.put_f64(0, 3.5)
  buf1.put_f64(8, -2.0)
  @async.with_task_group(group => {
    group.spawn_bg(async fn() {
      c1[0].allreduce_ring(buf1, @moonvec.F64, @mpi.Sum)
    })
  })
  assert_eq(buf1.get_f64(0), 3.5)
  assert_eq(buf1.get_f64(8), -2.0)

  // 3 ranks with 5 F64 elements (non-multiple of world size)
  let f3 = @mpi.MemoryFabric::new(3)
  let c3 = @mpi.Comm::world(f3, 3)
  let ring3 : Array[Array[Double]] = Array::make(3, [])
  let ref3 : Array[Array[Double]] = Array::make(3, [])
  @async.with_task_group(group => {
    for r in 0..<3 {
      group.spawn_bg(async fn() {
        let vals = [
          (r + 1).to_double(),
          (r + 1).to_double() * 2.0,
          (r + 1).to_double() * 3.0,
          (r + 1).to_double() * 4.0,
          (r + 1).to_double() * 5.0,
        ]
        let buf = @slice.MutByteSlice::alloc(40)
        for i in 0..<5 {
          buf.put_f64(i * 8, vals[i])
        }
        c3[r].allreduce_slice(buf, @moonvec.F64, @mpi.Sum)
        let got : Array[Double] = []
        for i in 0..<5 {
          got.push(buf.get_f64(i * 8))
        }
        ring3[r] = got
        ref3[r] = c3[r].allreduce_f64(vals, @mpi.Sum)
      })
    }
  })
  for r in 0..<3 {
    assert_eq(ring3[r], ref3[r])
    assert_eq(ring3[r], [6.0, 12.0, 18.0, 24.0, 30.0])
  }

  // 4 ranks with 7 I32 elements (non-multiple) using Max
  let f4 = @mpi.MemoryFabric::new(4)
  let c4 = @mpi.Comm::world(f4, 4)
  let ring4 : Array[Array[Int32]] = Array::make(4, [])
  @async.with_task_group(group => {
    for r in 0..<4 {
      group.spawn_bg(async fn() {
        let buf = @slice.MutByteSlice::alloc(28)
        for i in 0..<7 {
          buf.put_i32(i * 4, r * 10 + i)
        }
        c4[r].allreduce_ring(buf, @moonvec.I32, @mpi.Max)
        let got : Array[Int32] = []
        for i in 0..<7 {
          got.push(buf.get_i32(i * 4))
        }
        ring4[r] = got
      })
    }
  })
  for r in 0..<4 {
    assert_eq(ring4[r], [30, 31, 32, 33, 34, 35, 36])
  }
}

///|
async test "mpi allreduce_tree, bcast_tree, and non-blocking isend/irecv" {
  // 4 ranks power-of-two Rabenseifner allreduce_tree matches allreduce_ring
  let f4 = @mpi.MemoryFabric::new(4)
  let c4 = @mpi.Comm::world(f4, 4)
  let tree4 : Array[Array[Double]] = Array::make(4, [])
  let ring4 : Array[Array[Double]] = Array::make(4, [])
  let steps4 : Array[Int32] = Array::make(4, 0)
  let bcast4 : Array[Int32] = Array::make(4, 0)
  @async.with_task_group(group => {
    for r in 0..<4 {
      group.spawn_bg(async fn() {
        let comm = c4[r]
        let buf = @slice.MutByteSlice::alloc(8 * 8)
        let rbuf = @slice.MutByteSlice::alloc(8 * 8)
        for i in 0..<8 {
          let v = ((r + 1) * 10 + i).to_double()
          buf.put_f64(i * 8, v)
          rbuf.put_f64(i * 8, v)
        }
        steps4[r] = comm.allreduce_tree(buf, @moonvec.F64, @mpi.Sum)
        comm.allreduce_ring(rbuf, @moonvec.F64, @mpi.Sum)
        let gt : Array[Double] = []
        let gr : Array[Double] = []
        for i in 0..<8 {
          gt.push(buf.get_f64(i * 8))
          gr.push(rbuf.get_f64(i * 8))
        }
        tree4[r] = gt
        ring4[r] = gr

        let bb = @slice.MutByteSlice::alloc(4)
        if r == 0 {
          bb.put_i32(0, 4242)
        }
        comm.bcast_tree(0, bb)
        bcast4[r] = bb.get_i32(0)
      })
    }
  })
  for r in 0..<4 {
    assert_eq(tree4[r], ring4[r])
    assert_true(steps4[r] <= 4) // 2 * log2(4) == 4
    assert_eq(bcast4[r], 4242)
  }

  // 3 ranks non-power-of-two allreduce_tree (small tensor uses doubling)
  let f3 = @mpi.MemoryFabric::new(3)
  let c3 = @mpi.Comm::world(f3, 3)
  let tree3 : Array[Array[Int32]] = Array::make(3, [])
  @async.with_task_group(group => {
    for r in 0..<3 {
      group.spawn_bg(async fn() {
        let buf = @slice.MutByteSlice::alloc(8)
        buf.put_i32(0, r + 1)
        buf.put_i32(4, (r + 1) * 10)
        ignore(c3[r].allreduce_tree(buf, @moonvec.I32, @mpi.Sum))
        tree3[r] = [buf.get_i32(0), buf.get_i32(4)]
      })
    }
  })
  for r in 0..<3 {
    assert_eq(tree3[r], [6, 60])
  }

  // Non-blocking bilateral isend/irecv + wait_all (deadlock-free)
  let f2 = @mpi.MemoryFabric::new(2)
  let c2 = @mpi.Comm::world(f2, 2)
  let s0 = c2[0].isend(1, b"ping", tag=7)
  let r0 = c2[0].irecv(src=1, tag=7)
  let s1 = c2[1].isend(0, b"pong", tag=7)
  let r1 = c2[1].irecv(src=0, tag=7)
  let res = @mpi.wait_all([s0, r0, s1, r1])
  assert_true(s0.is_done() && r0.is_done() && s1.is_done() && r1.is_done())
  assert_eq(res[1].unwrap().payload, b"pong")
  assert_eq(res[3].unwrap().payload, b"ping")
}

///|
async test "mpi wire framing and LoopbackFrameFabric roundtrip" {
  let env : @mpi.Envelope = { src: 1, dst: 2, tag: 99, payload: b"tensor", }
  let frame = @mpi.encode_frame(env)
  let (decoded, consumed) = @mpi.decode_frame(frame[:])
  assert_eq(consumed, frame.length())
  assert_eq(decoded, env)

  let bad = Ok(@mpi.decode_frame(frame[:4])) catch { e => Err(e) }
  assert_true(bad is Err(_))

  let fabric = @mpi.LoopbackFrameFabric::new(2)
  let comms = @mpi.Comm::world(fabric, 2)
  let out : Array[Int32] = Array::make(2, 0)
  @async.with_task_group(group => {
    for r in 0..<2 {
      group.spawn_bg(async fn() {
        let buf = @slice.MutByteSlice::alloc(4)
        buf.put_i32(0, if r == 0 { 11 } else { 31 })
        comms[r].allreduce_ring(buf, @moonvec.I32, @mpi.Sum)
        out[r] = buf.get_i32(0)
      })
    }
  })
  assert_eq(out, [42, 42])
}
