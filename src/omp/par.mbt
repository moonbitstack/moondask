///|
/// Map an OpenMP `Schedule` + `Affinity` pair onto `@par.ParSchedule` and grain size.
pub fn Schedule::to_par_schedule(
  self : Schedule,
  affinity~ : Affinity = Affinity::None,
) -> (@par.ParSchedule, Int32) {
  match affinity {
    Compact | Spread =>
      match self {
        Dynamic(chunk~) => (Affinity, if chunk < 1 { 1 } else { chunk })
        _ => (Affinity, 1)
      }
    None =>
      match self {
        Static => (Static, 1)
        Dynamic(chunk~) => (WorkStealing, if chunk < 1 { 1 } else { chunk })
        Guided => (Guided, 1)
      }
  }
}

///|
/// Dispatch a 3D tile grid over `@par.par_for` using `knobs.schedule` and `knobs.affinity`.
/// Produces byte-for-byte identical output slices to `dispatch_grid`.
pub fn dispatch_grid_par(
  grid : Grid3,
  out : @slice.MutByteSlice,
  tile_bytes~ : Int32,
  body : (TileCtx, @slice.MutByteSlice) -> Unit raise,
  knobs~ : Knobs = knobs,
  order~ : TileOrder = RowMajor,
) -> Int32 raise {
  if grid.x < 0 || grid.y < 0 || grid.z < 0 {
    raise @moondask.Refused::Invalid(reason="negative grid dimension")
  }
  if tile_bytes <= 0 {
    raise @moondask.Refused::Invalid(
      reason="tile_bytes must be positive, got \{tile_bytes}",
    )
  }
  let total = grid.total()
  if total == 0 {
    return 0
  }
  let need64 = total.to_int64() * tile_bytes.to_int64()
  if need64 > out.length().to_int64() {
    raise @moondask.Refused::Invalid(
      reason="grid requires \{need64} bytes, slice has \{out.length()}",
    )
  }
  let perm : Array[Int32] = match order {
    Morton => grid.morton_order()
    RowMajor => []
  }
  let (sched, grain) = knobs.schedule.to_par_schedule(affinity=knobs.affinity)
  let err_ref : Ref[Error?] = { val: None, }
  @par.par_for(total, schedule=sched, grain~, step => {
    if err_ref.val is Some(_) {
      return
    }
    let id = match order {
      Morton => perm[step]
      RowMajor => step
    }
    let (bx, by, bz) = grid.linear_to_coord(id)
    let off = id * tile_bytes
    let ctx : TileCtx = {
      block_x: bx,
      block_y: by,
      block_z: bz,
      linear_id: id,
      grid,
      byte_offset: off,
      byte_len: tile_bytes,
    }
    try {
      let tile_slice = out.sub(off, end=off + tile_bytes)
      body(ctx, tile_slice)
    } catch {
      e => err_ref.val = Some(e)
    }
  })
  match err_ref.val {
    Some(e) => raise e
    None => ()
  }
  total
}
