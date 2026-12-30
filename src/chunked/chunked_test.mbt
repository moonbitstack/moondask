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

///|
test "ChunkedGrid map_overlap Laplacian matches dense NDArray with zero seam error" {
  let rows = 6
  let cols = 6
  let data : Array[Double] = []
  for r in 0..<rows {
    for c in 0..<cols {
      data.push((r * 7 + c * 3 + r * c).to_double())
    }
  }
  let dense = try! @moonvec.from_doubles(data, [rows, cols])
  let grid = try! @chunked.ChunkedGrid::from_ndarray(dense, chunk_shape=[3, 2])
  assert_eq(grid.num_blocks(), 6)
  assert_eq(grid.grid_dims(), [2, 3])
  let laplacian = fn(patch : @moonvec.NDArray) -> @moonvec.NDArray raise {
    let sh = patch.shape()
    let ph = sh[0]
    let pw = sh[1]
    let vals = patch.to_doubles()
    let out = vals.copy()
    for r in 1..<(ph - 1) {
      for c in 1..<(pw - 1) {
        let idx = r * pw + c
        out[idx] = vals[(r - 1) * pw + c] +
          vals[(r + 1) * pw + c] +
          vals[r * pw + (c - 1)] +
          vals[r * pw + (c + 1)] -
          4.0 * vals[idx]
      }
    }
    @moonvec.from_doubles(out, sh)
  }
  let res_grid = try! grid.map_overlap(
    depth=[1, 1],
    boundary=@chunked.Boundary::Zero,
    laplacian,
  )
  let got = try! res_grid.to_ndarray().to_doubles()
  for r in 0..<rows {
    for c in 0..<cols {
      let at = fn(rr : Int32, cc : Int32) -> Double {
        if rr < 0 || rr >= rows || cc < 0 || cc >= cols {
          0.0
        } else {
          data[rr * cols + cc]
        }
      }
      let expected = at(r - 1, c) +
        at(r + 1, c) +
        at(r, c - 1) +
        at(r, c + 1) -
        4.0 * at(r, c)
      assert_eq(got[r * cols + c], expected)
    }
  }
}

///|
test "ChunkedGrid matmul and tsqr match dense references" {
  let a = try! @moonvec.from_doubles(
    [
      1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 2.0, 1.0, 0.0, 3.0, 4.0, 0.0, 5.0,
      1.0,
    ],
    [4, 4],
  )
  let b = try! @moonvec.from_doubles(
    [1.0, 0.0, 2.0, 0.0, 1.0, 1.0, 3.0, 2.0, 0.0, 1.0, 1.0, 4.0],
    [4, 3],
  )
  let ga = try! @chunked.ChunkedGrid::from_ndarray(a, chunk_shape=[2, 2])
  let gb = try! @chunked.ChunkedGrid::from_ndarray(b, chunk_shape=[2, 2])
  let gc = try! ga.matmul(gb)
  let ref_c = try! @moonvec.matmul(a, b)
  assert_eq(try! gc.to_ndarray().to_doubles(), try! ref_c.to_doubles())

  // TSQR on a 6x2 tall-skinny matrix split into two 3x2 row blocks
  let ts = try! @moonvec.from_doubles(
    [1.0, 2.0, 3.0, 1.0, 0.0, 4.0, 2.0, 5.0, 4.0, 0.0, 1.0, 3.0],
    [6, 2],
  )
  let gts = try! @chunked.ChunkedGrid::from_ndarray(ts, chunk_shape=[3, 2])
  let (gq, r_nd) = try! gts.tsqr()
  let q_nd = try! gq.to_ndarray()
  let recon = try! @moonvec.matmul(q_nd, r_nd).to_doubles()
  let orig = try! ts.to_doubles()
  for i in 0..<orig.length() {
    assert_true((recon[i] - orig[i]).abs() < 1.0e-10)
  }
  let q_vals = try! q_nd.to_doubles()
  for c1 in 0..<2 {
    for c2 in 0..<2 {
      let mut dot = 0.0
      for r in 0..<6 {
        dot = dot + q_vals[r * 2 + c1] * q_vals[r * 2 + c2]
      }
      let target = if c1 == c2 { 1.0 } else { 0.0 }
      assert_true((dot - target).abs() < 1.0e-10)
    }
  }
}

///|
test "chunked grid svd reconstructs input matrix" {
  let a = @moonvec.from_doubles(
    [
      3.0, 1.0, 1.0, -1.0, 3.0, 1.0, 2.0, 1.0, 0.0, 1.0, 2.0, 3.0, 0.0, 1.0, 2.0,
      2.0, 0.0, 1.0,
    ],
    [6, 3],
  )
  let grid = @chunked.ChunkedGrid::from_ndarray(a, chunk_shape=[3, 3])
  let (u_grid, s_nd, vt_nd) = grid.svd()
  let u = u_grid.to_ndarray().to_doubles()
  let s = s_nd.to_doubles()
  let vt = vt_nd.to_doubles()
  let orig = a.to_doubles()
  assert_true(s[0] >= s[1] && s[1] >= s[2] && s[2] >= 0.0)
  let mut max_err = 0.0
  for i in 0..<6 {
    for j in 0..<3 {
      let mut acc = 0.0
      for k in 0..<3 {
        acc = acc + u[i * 3 + k] * s[k] * vt[k * 3 + j]
      }
      let err = (acc - orig[i * 3 + j]).abs()
      if err > max_err {
        max_err = err
      }
    }
  }
  assert_true(max_err < 1.0e-10)
}
