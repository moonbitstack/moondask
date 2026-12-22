// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "dispatch_grid executes 1D/2D/3D tile grids over disjoint MutByteSlice tiles" {
  let grid = @omp.Grid3::new(2, y=3, z=2)
  assert_eq(grid.total(), 12)
  assert_eq(grid.linear_to_coord(7), (1, 0, 1))

  let slice = try! @slice.MutByteSlice::alloc(12 * 8)
  let count = try! @omp.dispatch_grid(
    grid,
    slice,
    tile_bytes=8,
    fn(ctx, tile) raise {
      let val = (ctx.block_x + ctx.block_y * 10 + ctx.block_z * 100).to_double()
      tile.put_f64(0, val)
    },
    knobs=@omp.Knobs::new(threads=4, schedule=@omp.Dynamic(chunk=3)),
  )
  assert_eq(count, 12)
  assert_eq(try! slice.get_f64(0), 0.0)
  assert_eq(try! slice.get_f64(7 * 8), 101.0)
  assert_eq(try! slice.get_f64(11 * 8), 121.0)

  let small = try! @slice.MutByteSlice::alloc(16)
  let bad = Ok(
    @omp.dispatch_grid(grid, small, tile_bytes=8, fn(_ctx, _tile) { () }),
  ) catch {
    err => Err(err)
  }
  assert_true(bad is Err(_))
}

///|
test "morton encoding roundtrips and yields a bijection over Grid3" {
  for y in 0..<8 {
    for x in 0..<8 {
      let code = @omp.morton_encode_2d(x, y)
      assert_eq(@omp.morton_decode_2d(code), (x, y))
    }
  }
  for z in 0..<4 {
    for y in 0..<4 {
      for x in 0..<4 {
        let code = @omp.morton_encode_3d(x, y, z)
        assert_eq(@omp.morton_decode_3d(code), (x, y, z))
      }
    }
  }
  let g2 = @omp.Grid3::new(4, y=3)
  let perm = g2.morton_order()
  assert_eq(perm.length(), 12)
  let seen = Array::make(12, false)
  for id in perm {
    assert_true(id >= 0 && id < 12 && !seen[id])
    seen[id] = true
  }
}
