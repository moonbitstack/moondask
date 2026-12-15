///|
test "parallel_reduce_det and parallel_sort_cmp match sequential" {
  let vals : Array[Double] = []
  let mut seq_sum = 0.0
  for i in 0..<256 {
    let v = (i % 17).to_double() * 0.125 - 0.5
    vals.push(v)
    seq_sum += v
  }
  let r1 = @tbb.parallel_reduce_det(vals[:], workers=1)
  let r4 = @tbb.parallel_reduce_det(vals[:], workers=4)
  let r8 = @tbb.parallel_reduce_det(vals[:], workers=8)
  assert_eq(r1, r4)
  assert_eq(r4, r8)
  assert_true((r4 - seq_sum).abs() < 1.0e-12)
  let a : Array[Int32] = [9, -3, 7, 1, 5, 0, -8, 4, 2, 6]
  let b = a.copy()
  @tbb.parallel_sort(a, cmp=(x, y) => x - y)
  @tbb.parallel_sort_cmp(b)
  assert_eq(b, a)
}
