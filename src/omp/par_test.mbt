///|
test "dispatch_grid_par matches dispatch_grid across schedules" {
  let grid = @omp.Grid3::new(3, y=2, z=2)
  let total = grid.total()
  let tile_bytes = 8
  let slice_seq = try! @slice.MutByteSlice::alloc(total * tile_bytes)
  let fill = fn(ctx : @omp.TileCtx, tile : @slice.MutByteSlice) raise {
    let v = (ctx.linear_id * 1000 +
    ctx.block_x * 100 +
    ctx.block_y * 10 +
    ctx.block_z).to_double()
    tile.put_f64(0, v)
  }
  let n_seq = try! @omp.dispatch_grid(grid, slice_seq, tile_bytes~, fill)
  let schedules = [
    @omp.Knobs::new(schedule=@omp.Schedule::Static),
    @omp.Knobs::new(schedule=@omp.Schedule::Dynamic(chunk=2)),
    @omp.Knobs::new(schedule=@omp.Schedule::Guided),
    @omp.Knobs::new(
      schedule=@omp.Schedule::Static,
      affinity=@omp.Affinity::Compact,
    ),
  ]
  for k in schedules {
    let slice_par = try! @slice.MutByteSlice::alloc(total * tile_bytes)
    let n_par = try! @omp.dispatch_grid_par(
      grid,
      slice_par,
      tile_bytes~,
      fill,
      knobs=k,
    )
    assert_eq(n_par, n_seq)
    for i in 0..<total {
      assert_eq(try! slice_par.get_f64(i * 8), try! slice_seq.get_f64(i * 8))
    }
  }
  let slice_morton = try! @slice.MutByteSlice::alloc(total * tile_bytes)
  let n_morton = try! @omp.dispatch_grid_par(
    grid,
    slice_morton,
    tile_bytes~,
    fill,
    order=@omp.TileOrder::Morton,
  )
  assert_eq(n_morton, n_seq)
  for i in 0..<total {
    assert_eq(try! slice_morton.get_f64(i * 8), try! slice_seq.get_f64(i * 8))
  }
}
