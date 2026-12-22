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
/// Interleave bits of `(x, y)` into a 2D Morton Z-order code (16 bits per axis).
pub fn morton_encode_2d(x : Int32, y : Int32) -> Int32 {
  let mut code = 0
  for bit in 0..<15 {
    code = code | (((x >> bit) & 1) << (bit * 2))
    code = code | (((y >> bit) & 1) << (bit * 2 + 1))
  }
  code
}

///|
/// Decode a 2D Morton Z-order code back into `(x, y)` coordinates.
pub fn morton_decode_2d(code : Int32) -> (Int32, Int32) {
  let mut x = 0
  let mut y = 0
  for bit in 0..<15 {
    x = x | (((code >> (bit * 2)) & 1) << bit)
    y = y | (((code >> (bit * 2 + 1)) & 1) << bit)
  }
  (x, y)
}

///|
/// Interleave bits of `(x, y, z)` into a 3D Morton Z-order code (10 bits per axis).
pub fn morton_encode_3d(x : Int32, y : Int32, z : Int32) -> Int32 {
  let mut code = 0
  for bit in 0..<10 {
    code = code | (((x >> bit) & 1) << (bit * 3))
    code = code | (((y >> bit) & 1) << (bit * 3 + 1))
    code = code | (((z >> bit) & 1) << (bit * 3 + 2))
  }
  code
}

///|
/// Decode a 3D Morton Z-order code back into `(x, y, z)` coordinates.
pub fn morton_decode_3d(code : Int32) -> (Int32, Int32, Int32) {
  let mut x = 0
  let mut y = 0
  let mut z = 0
  for bit in 0..<10 {
    x = x | (((code >> (bit * 3)) & 1) << bit)
    y = y | (((code >> (bit * 3 + 1)) & 1) << bit)
    z = z | (((code >> (bit * 3 + 2)) & 1) << bit)
  }
  (x, y, z)
}

///|
/// Return a permutation of `0..<self.total()` ordered by Morton Z-order key.
pub fn Grid3::morton_order(self : Grid3) -> Array[Int32] {
  let total = self.total()
  if total <= 0 {
    return []
  }
  let pairs : Array[(Int32, Int32)] = []
  for id in 0..<total {
    let (bx, by, bz) = self.linear_to_coord(id)
    let key = if self.z <= 1 {
      morton_encode_2d(bx, by)
    } else {
      morton_encode_3d(bx, by, bz)
    }
    pairs.push((key, id))
  }
  pairs.sort_by(fn(a, b) { if a.0 != b.0 { a.0 - b.0 } else { a.1 - b.1 } })
  pairs.map(fn(p) { p.1 })
}

///|
/// Dispatch a 3D tile grid over disjoint sub-slices of `out`, returning the number of tiles executed.
pub fn dispatch_grid(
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
    for step in start..<stop {
      let idx = match order {
        Morton => perm[step]
        RowMajor => step
      }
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
