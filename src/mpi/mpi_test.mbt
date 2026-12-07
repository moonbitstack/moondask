///|
test "f64 codec and reduce operations roundtrip" {
  let vals = [1.5, -2.25, 3.75]
  let bytes = @mpi.encode_f64(vals)
  assert_eq(@mpi.decode_f64(bytes), vals)
  assert_eq(@mpi.apply_reduce(@mpi.Sum, [1.0, 2.0], [3.0, 4.0]), [4.0, 6.0])
  assert_eq(@mpi.apply_reduce(@mpi.Prod, [2.0, 3.0], [4.0, 5.0]), [8.0, 15.0])
  assert_eq(@mpi.apply_reduce(@mpi.Min, [2.0, 9.0], [4.0, 1.0]), [2.0, 1.0])
  assert_eq(@mpi.apply_reduce(@mpi.Max, [2.0, 9.0], [4.0, 1.0]), [4.0, 9.0])
}
