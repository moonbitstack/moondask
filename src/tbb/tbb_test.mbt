///|
test "range1d, range2d and work-stealing deque" {
  let r1 = @tbb.Range1D::new(0, 10, grain=4)
  inspect(r1.is_divisible(), content="true")
  match r1.split() {
    Some((a, b)) => {
      inspect(a.start, content="0")
      inspect(a.stop, content="5")
      inspect(b.start, content="5")
      inspect(b.stop, content="10")
    }
    None => abort("expected split")
  }
  let r2 = @tbb.Range2D::new(
    @tbb.Range1D::new(0, 8, grain=4),
    @tbb.Range1D::new(0, 4, grain=4),
  )
  inspect(r2.is_divisible(), content="true")
  let deque : @tbb.Deque[Int32] = @tbb.Deque::new()
  deque.push_bottom(1)
  deque.push_bottom(2)
  deque.push_bottom(3)
  assert_eq(deque.steal_top(), Some(1))
  assert_eq(deque.pop_bottom(), Some(3))
  assert_eq(deque.pop_bottom(), Some(2))
  inspect(deque.is_empty(), content="true")
}

///|
test "parallel_for, parallel_for_2d and parallel_reduce match sequential" {
  let arr = Array::make(128, 0)
  @tbb.parallel_for(0, 128, grain=16, fn(begin, end) {
    for i in begin..<end {
      arr[i] = i * 2
    }
  })
  let mut seq_sum = 0
  for i in 0..<128 {
    seq_sum = seq_sum + arr[i]
  }
  let par_sum = @tbb.parallel_reduce(
    0,
    128,
    0,
    grain=13,
    fn(begin, end, acc) {
      let mut s = acc
      for i in begin..<end {
        s = s + arr[i]
      }
      s
    },
    fn(a, b) { a + b },
  )
  inspect(par_sum == seq_sum, content="true")

  let mut cells = 0
  @tbb.parallel_for_2d(6, 5, row_grain=2, col_grain=2, fn(tile) {
    cells = cells + tile.rows.len() * tile.cols.len()
  })
  inspect(cells, content="30")
}

///|
test "parallel_scan and parallel_sort match sequential" {
  let inputs = [3, 1, 4, 1, 5, 9, 2, 6, 5, 3]
  let inc = @tbb.parallel_scan(inputs, 0, fn(a, b) { a + b }, grain=3)
  assert_eq(inc, [3, 4, 8, 9, 14, 23, 25, 31, 36, 39])
  let exc = @tbb.parallel_scan(
    inputs,
    0,
    fn(a, b) { a + b },
    inclusive=false,
    grain=3,
  )
  assert_eq(exc, [0, 3, 4, 8, 9, 14, 23, 25, 31, 36])

  let sorted = inputs.copy()
  @tbb.parallel_sort(sorted, cmp=fn(a, b) { a - b }, grain=2)
  assert_eq(sorted, [1, 1, 2, 3, 3, 4, 5, 5, 6, 9])
}

///|
test "pipeline filters and transforms tokens" {
  let pipe : @tbb.Pipeline[Int32] = @tbb.Pipeline::new()
  pipe.add_stage("positive", @tbb.Parallel, fn(x) {
    if x > 0 {
      Some(x)
    } else {
      None
    }
  })
  pipe.add_stage("double", @tbb.SerialInOrder, fn(x) { Some(x * 2) })
  let out = pipe.run([-2, 1, 0, 3, 5])
  assert_eq(out, [2, 6, 10])
  inspect(pipe.processed(), content="3")
  inspect(pipe.dropped(), content="2")
}

///|
test "flow_graph broadcast, function, limiter, and join" {
  let g : @tbb.FlowGraph[Int32] = @tbb.FlowGraph::new()
  let bcast = g.add_broadcast()
  let add1 = g.add_function(fn(x) { x + 1 })
  let mul2 = g.add_function(fn(x) { x * 2 })
  let lim = g.add_limiter(limit=2)
  let join = g.add_join(fn(a, b) { a + b })
  g.connect(bcast, add1)
  g.connect(bcast, lim)
  g.connect(lim, mul2)
  g.connect(add1, join)
  g.connect(mul2, join)
  ignore(g.try_put(bcast, 4))
  ignore(g.try_put(bcast, 10))
  g.run_all()
  assert_eq(g.drain(join), [13, 31])
}

///|
test "scalable pool reuses released items" {
  let mut next_id = 0
  let pool = @tbb.ScalablePool::new(fn() {
    next_id = next_id + 1
    next_id
  })
  let a = pool.acquire()
  let b = pool.acquire()
  inspect(a, content="1")
  inspect(b, content="2")
  inspect(pool.in_use(), content="2")
  pool.release(a)
  let c = pool.acquire()
  inspect(c, content="1")
  inspect(pool.created(), content="2")
  inspect(pool.reused(), content="1")
}
