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
