///|
test "chunked array splits, rechunks, and roundtrips with moonvec" {
  let ca = @chunked.ChunkedArray::arange(start=0.0, stop=10.0, chunk_size=3)
  inspect(ca.len(), content="10")
  inspect(ca.num_chunks(), content="4")
  let re = ca.rechunk(4)
  inspect(re.num_chunks(), content="3")
  assert_eq(re.to_ndarray().to_doubles(), [
    0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0,
  ])

  let z = @chunked.ChunkedArray::zeros(5, chunk_size=2)
  assert_eq(z.to_ndarray().to_doubles(), [0.0, 0.0, 0.0, 0.0, 0.0])
  let o = @chunked.ChunkedArray::ones(5, chunk_size=2)
  assert_eq(o.to_ndarray().to_doubles(), [1.0, 1.0, 1.0, 1.0, 1.0])
}
