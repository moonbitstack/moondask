// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// 3D tile grid dimensions for portable `dispatch_grid` kernels.
#derive(Eq, Debug)
pub(all) struct Grid3 {
  x : Int32
  y : Int32
  z : Int32
}

///|
/// Construct a `Grid3` with default `y = 1, z = 1`.
pub fn Grid3::new(x : Int32, y~ : Int32 = 1, z~ : Int32 = 1) -> Grid3 {
  { x, y, z, }
}

///|
/// Total number of tiles (`x * y * z`) when all dimensions are positive.
pub fn Grid3::total(self : Grid3) -> Int32 {
  if self.x <= 0 || self.y <= 0 || self.z <= 0 {
    0
  } else {
    self.x * self.y * self.z
  }
}

///|
/// Convert a linear tile index into `(block_x, block_y, block_z)` coordinates.
pub fn Grid3::linear_to_coord(
  self : Grid3,
  idx : Int32,
) -> (Int32, Int32, Int32) {
  if self.x <= 0 || self.y <= 0 || idx < 0 {
    return (0, 0, 0)
  }
  let xy = self.x * self.y
  let bz = idx / xy
  let rem = idx % xy
  let by = rem / self.x
  let bx = rem % self.x
  (bx, by, bz)
}

///|
/// Execution context passed to each tile kernel invocation.
#derive(Eq, Debug)
pub(all) struct TileCtx {
  block_x : Int32
  block_y : Int32
  block_z : Int32
  linear_id : Int32
  grid : Grid3
  byte_offset : Int32
  byte_len : Int32
}

///|
/// Dispatch a 3D tile grid over disjoint sub-slices of `out`, returning the number of tiles executed.
pub fn dispatch_grid(
  grid : Grid3,
  out : @slice.MutByteSlice,
  tile_bytes~ : Int32,
  body : (TileCtx, @slice.MutByteSlice) -> Unit raise,
  knobs~ : Knobs = knobs,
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
  let workers = if knobs.threads > 0 { knobs.threads } else { 1 }
  let chunk = match knobs.schedule {
    Dynamic(chunk~) => if chunk > 0 { chunk } else { 1 }
    Static | Guided => {
      let c = (total + workers - 1) / workers
      if c < 1 {
        1
      } else {
        c
      }
    }
  }
  let mut start = 0
  while start < total {
    let stop = if start + chunk < total { start + chunk } else { total }
    for idx in start..<stop {
      let (bx, by, bz) = grid.linear_to_coord(idx)
      let off = idx * tile_bytes
      let sub = out.sub(off, end=off + tile_bytes)
      let ctx : TileCtx = {
        block_x: bx,
        block_y: by,
        block_z: bz,
        linear_id: idx,
        grid,
        byte_offset: off,
        byte_len: tile_bytes,
      }
      body(ctx, sub)
    }
    start = stop
  }
  total
}
