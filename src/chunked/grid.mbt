// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Boundary padding mode used when `ChunkedGrid::map_overlap` fetches halo
/// elements beyond the global tensor edges.
#derive(Eq, Debug)
pub(all) enum Boundary {
  /// Fill outside coordinates with `0.0`.
  Zero
  /// Clamp outside coordinates to the nearest edge element.
  Clamp
  /// Reflect outside coordinates back inside the domain.
  Reflect
  /// Wrap outside coordinates periodically modulo axis length.
  Periodic
}

///|
/// N-dimensional chunked grid tensor backed by `@moonvec.NDArray` blocks.
/// Supports halo ghost exchange (`map_overlap`), blocked `matmul`,
/// tall-skinny `tsqr`/`qr`, and blocked `svd` decomposition.
struct ChunkedGrid {
  shape : Array[Int32]
  chunk_shape : Array[Int32]
  grid_dims : Array[Int32]
  blocks : Array[@moonvec.NDArray]
  dtype : @moonvec.DType
}

///|
fn grid_ceil_div(a : Int32, b : Int32) -> Int32 {
  if b <= 0 || a <= 0 {
    0
  } else {
    (a + b - 1) / b
  }
}

///|
fn prod(dims : Array[Int32]) -> Int32 {
  let mut p = 1
  for d in dims {
    p = p * d
  }
  p
}

///|
fn row_major_strides(shape : Array[Int32]) -> Array[Int32] {
  let rank = shape.length()
  let strides = Array::make(rank, 1)
  let mut i = rank - 2
  while i >= 0 {
    strides[i] = strides[i + 1] * shape[i + 1]
    i = i - 1
  }
  strides
}

///|
fn coords_to_linear(coords : Array[Int32], dims : Array[Int32]) -> Int32 {
  let mut idx = 0
  for i in 0..<dims.length() {
    idx = idx * dims[i] + coords[i]
  }
  idx
}

///|
fn linear_to_coords(linear : Int32, dims : Array[Int32]) -> Array[Int32] {
  let rank = dims.length()
  let coords = Array::make(rank, 0)
  let mut rem = linear
  let mut i = rank - 1
  while i >= 0 {
    let d = dims[i]
    coords[i] = rem % d
    rem = rem / d
    i = i - 1
  }
  coords
}

///|
/// Build a `ChunkedGrid` by partitioning an N-D `@moonvec.NDArray` into blocks
/// of at most `chunk_shape`.
pub fn ChunkedGrid::from_ndarray(
  nd : @moonvec.NDArray,
  chunk_shape~ : Array[Int32],
) -> ChunkedGrid raise {
  let shape = nd.shape()
  if shape.length() == 0 || shape.length() != chunk_shape.length() {
    raise @moondask.Refused::Invalid(
      reason="chunk_shape rank \{chunk_shape.length()} does not match array rank \{shape.length()}",
    )
  }
  let cs : Array[Int32] = []
  let grid_dims : Array[Int32] = []
  for i in 0..<shape.length() {
    let c = if chunk_shape[i] < 1 { 1 } else { chunk_shape[i] }
    cs.push(c)
    grid_dims.push(grid_ceil_div(shape[i], c))
  }
  let src = nd.to_doubles() catch {
    err => raise vec_fault("chunked.grid.from_ndarray", err)
  }
  let src_strides = row_major_strides(shape)
  let total_blocks = prod(grid_dims)
  let dtype = nd.dtype()
  let blocks : Array[@moonvec.NDArray] = []
  for b in 0..<total_blocks {
    let bcoords = linear_to_coords(b, grid_dims)
    let bshape : Array[Int32] = []
    let bstart : Array[Int32] = []
    for axis in 0..<shape.length() {
      let s = bcoords[axis] * cs[axis]
      let rem = shape[axis] - s
      let len = if rem < cs[axis] { rem } else { cs[axis] }
      bstart.push(s)
      bshape.push(len)
    }
    let bsize = prod(bshape)
    let vals : Array[Double] = Array::make(bsize, 0.0)
    for elem in 0..<bsize {
      let local_c = linear_to_coords(elem, bshape)
      let mut g_off = 0
      for axis in 0..<shape.length() {
        g_off = g_off + (bstart[axis] + local_c[axis]) * src_strides[axis]
      }
      vals[elem] = src[g_off]
    }
    let blk = @moonvec.from_doubles(vals, bshape, dtype~) catch {
      err => raise vec_fault("chunked.grid.block", err)
    }
    blocks.push(blk)
  }
  { shape, chunk_shape: cs, grid_dims, blocks, dtype, }
}

///|
/// Construct an all-zero N-D `ChunkedGrid`.
pub fn ChunkedGrid::zeros(
  shape : Array[Int32],
  chunk_shape~ : Array[Int32],
  dtype~ : @moonvec.DType = @moonvec.F64,
) -> ChunkedGrid raise {
  let nd = @moonvec.zeros(shape, dtype~) catch {
    err => raise vec_fault("chunked.grid.zeros", err)
  }
  ChunkedGrid::from_ndarray(nd, chunk_shape~)
}

///|
/// Global tensor shape.
pub fn ChunkedGrid::shape(self : ChunkedGrid) -> Array[Int32] {
  self.shape.copy()
}

///|
/// Nominal per-block shape (edge blocks may be smaller).
pub fn ChunkedGrid::chunk_shape(self : ChunkedGrid) -> Array[Int32] {
  self.chunk_shape.copy()
}

///|
/// Number of blocks along each axis.
pub fn ChunkedGrid::grid_dims(self : ChunkedGrid) -> Array[Int32] {
  self.grid_dims.copy()
}

///|
/// Total number of blocks in the grid.
pub fn ChunkedGrid::num_blocks(self : ChunkedGrid) -> Int32 {
  self.blocks.length()
}

///|
/// Fetch a block by its grid coordinates, or `None` if out of range.
pub fn ChunkedGrid::block(
  self : ChunkedGrid,
  coords : Array[Int32],
) -> @moonvec.NDArray? {
  if coords.length() != self.grid_dims.length() {
    return None
  }
  for axis in 0..<coords.length() {
    if coords[axis] < 0 || coords[axis] >= self.grid_dims[axis] {
      return None
    }
  }
  Some(self.blocks[coords_to_linear(coords, self.grid_dims)])
}

///|
/// Assemble all blocks back into a contiguous `@moonvec.NDArray`.
pub fn ChunkedGrid::to_ndarray(self : ChunkedGrid) -> @moonvec.NDArray raise {
  let total = prod(self.shape)
  let out : Array[Double] = Array::make(total, 0.0)
  let g_strides = row_major_strides(self.shape)
  let block_data : Array[Array[Double]] = []
  for blk in self.blocks {
    block_data.push(
      blk.to_doubles() catch {
        err => raise vec_fault("chunked.grid.to_ndarray", err)
      },
    )
  }
  for b in 0..<self.blocks.length() {
    let bcoords = linear_to_coords(b, self.grid_dims)
    let bshape = self.blocks[b].shape()
    let data = block_data[b]
    for elem in 0..<data.length() {
      let local_c = linear_to_coords(elem, bshape)
      let mut g_off = 0
      for axis in 0..<self.shape.length() {
        g_off = g_off +
          (bcoords[axis] * self.chunk_shape[axis] + local_c[axis]) *
          g_strides[axis]
      }
      out[g_off] = data[elem]
    }
  }
  @moonvec.from_doubles(out, self.shape.copy(), dtype=self.dtype) catch {
    err => raise vec_fault("chunked.grid.to_ndarray", err)
  }
}
