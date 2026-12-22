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
/// Supports halo ghost exchange (`map_overlap`), blocked `matmul`, and
/// tall-skinny `tsqr` decomposition.
pub struct ChunkedGrid {
  priv shape : Array[Int32]
  priv chunk_shape : Array[Int32]
  priv grid_dims : Array[Int32]
  priv blocks : Array[@moonvec.NDArray]
  priv dtype : @moonvec.DType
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
fn map_boundary_index(idx : Int32, len : Int32, boundary : Boundary) -> Int32? {
  if len <= 0 {
    return None
  }
  if idx >= 0 && idx < len {
    return Some(idx)
  }
  match boundary {
    Zero => None
    Clamp => Some(if idx < 0 { 0 } else { len - 1 })
    Periodic => {
      let m = idx % len
      Some(if m < 0 { m + len } else { m })
    }
    Reflect => {
      if len == 1 {
        return Some(0)
      }
      let period = 2 * (len - 1)
      let mut m = idx % period
      if m < 0 {
        m = m + period
      }
      Some(if m < len { m } else { period - m })
    }
  }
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

///|
/// Apply `op` to every block after expanding it with `depth` ghost halo cells
/// exchanged from neighboring blocks (or filled according to `boundary`), then
/// trim the halo back to the block's interior shape.
pub fn ChunkedGrid::map_overlap(
  self : ChunkedGrid,
  depth~ : Array[Int32],
  boundary~ : Boundary = Zero,
  op : (@moonvec.NDArray) -> @moonvec.NDArray raise,
) -> ChunkedGrid raise {
  let rank = self.shape.length()
  if depth.length() != rank {
    raise @moondask.Refused::Invalid(
      reason="overlap depth rank \{depth.length()} != grid rank \{rank}",
    )
  }
  let halo : Array[Int32] = depth.map(fn(d) { if d < 0 { 0 } else { d } })
  let block_data : Array[Array[Double]] = []
  let block_strides : Array[Array[Int32]] = []
  for blk in self.blocks {
    block_data.push(
      blk.to_doubles() catch {
        err => raise vec_fault("chunked.grid.map_overlap", err)
      },
    )
    block_strides.push(row_major_strides(blk.shape()))
  }
  let fetch = fn(gcoords : Array[Int32]) -> Double {
    let bcoords : Array[Int32] = Array::make(rank, 0)
    let lcoords : Array[Int32] = Array::make(rank, 0)
    for axis in 0..<rank {
      match map_boundary_index(gcoords[axis], self.shape[axis], boundary) {
        None => return 0.0
        Some(gi) => {
          bcoords[axis] = gi / self.chunk_shape[axis]
          lcoords[axis] = gi % self.chunk_shape[axis]
        }
      }
    }
    let bi = coords_to_linear(bcoords, self.grid_dims)
    let strides = block_strides[bi]
    let mut off = 0
    for axis in 0..<rank {
      off = off + lcoords[axis] * strides[axis]
    }
    block_data[bi][off]
  }
  let out_blocks : Array[@moonvec.NDArray] = []
  for b in 0..<self.blocks.length() {
    let bcoords = linear_to_coords(b, self.grid_dims)
    let bshape = self.blocks[b].shape()
    let padded_shape : Array[Int32] = []
    let bstart : Array[Int32] = []
    for axis in 0..<rank {
      padded_shape.push(bshape[axis] + 2 * halo[axis])
      bstart.push(bcoords[axis] * self.chunk_shape[axis])
    }
    let psize = prod(padded_shape)
    let padded_vals : Array[Double] = Array::make(psize, 0.0)
    for elem in 0..<psize {
      let pc = linear_to_coords(elem, padded_shape)
      let gc : Array[Int32] = Array::make(rank, 0)
      for axis in 0..<rank {
        gc[axis] = bstart[axis] + pc[axis] - halo[axis]
      }
      padded_vals[elem] = fetch(gc)
    }
    let padded_nd = @moonvec.from_doubles(
      padded_vals,
      padded_shape,
      dtype=self.dtype,
    ) catch {
      err => raise vec_fault("chunked.grid.map_overlap", err)
    }
    let res_nd = op(padded_nd)
    if res_nd.shape() != padded_shape {
      raise @moondask.Refused::Invalid(
        reason="map_overlap op must preserve padded block shape",
      )
    }
    let res_vals = res_nd.to_doubles() catch {
      err => raise vec_fault("chunked.grid.map_overlap", err)
    }
    let p_strides = row_major_strides(padded_shape)
    let isize = prod(bshape)
    let trimmed : Array[Double] = Array::make(isize, 0.0)
    for elem in 0..<isize {
      let ic = linear_to_coords(elem, bshape)
      let mut off = 0
      for axis in 0..<rank {
        off = off + (ic[axis] + halo[axis]) * p_strides[axis]
      }
      trimmed[elem] = res_vals[off]
    }
    let out_blk = @moonvec.from_doubles(trimmed, bshape, dtype=self.dtype) catch {
      err => raise vec_fault("chunked.grid.map_overlap", err)
    }
    out_blocks.push(out_blk)
  }
  {
    shape: self.shape.copy(),
    chunk_shape: self.chunk_shape.copy(),
    grid_dims: self.grid_dims.copy(),
    blocks: out_blocks,
    dtype: self.dtype,
  }
}

///|
/// 2D block matrix multiplication `C = A @ B` over compatible `ChunkedGrid`s.
pub fn ChunkedGrid::matmul(
  self : ChunkedGrid,
  other : ChunkedGrid,
) -> ChunkedGrid raise {
  if self.shape.length() != 2 || other.shape.length() != 2 {
    raise @moondask.Refused::Invalid(
      reason="ChunkedGrid::matmul requires 2D grids",
    )
  }
  if self.shape[1] != other.shape[0] ||
    self.chunk_shape[1] != other.chunk_shape[0] {
    raise @moondask.Refused::Invalid(
      reason="incompatible inner dimensions or chunk sizes for blocked matmul",
    )
  }
  let bm = self.grid_dims[0]
  let bk = self.grid_dims[1]
  let bn = other.grid_dims[1]
  let out_blocks : Array[@moonvec.NDArray] = []
  for bi in 0..<bm {
    for bj in 0..<bn {
      let mut acc : @moonvec.NDArray? = None
      for kk in 0..<bk {
        let a_blk = self.block([bi, kk]).unwrap()
        let b_blk = other.block([kk, bj]).unwrap()
        let prod_blk = @moonvec.matmul(a_blk, b_blk) catch {
          err => raise vec_fault("chunked.grid.matmul", err)
        }
        acc = match acc {
          None => Some(prod_blk)
          Some(prev) => {
            let sum_blk = @moonvec.add(prev, prod_blk) catch {
              err => raise vec_fault("chunked.grid.matmul", err)
            }
            Some(sum_blk)
          }
        }
      }
      out_blocks.push(acc.unwrap())
    }
  }
  {
    shape: [self.shape[0], other.shape[1]],
    chunk_shape: [self.chunk_shape[0], other.chunk_shape[1]],
    grid_dims: [bm, bn],
    blocks: out_blocks,
    dtype: self.dtype,
  }
}

///|
/// Modified Gram-Schmidt thin QR factorization of an `m x n` matrix (`m >= n`).
fn mgs_qr(
  data : Array[Double],
  m : Int32,
  n : Int32,
) -> (Array[Double], Array[Double]) raise {
  if m < n {
    raise @moondask.Refused::Invalid(
      reason="TSQR block must be tall-skinny (rows \{m} >= cols \{n})",
    )
  }
  let q = data.copy()
  let r : Array[Double] = Array::make(n * n, 0.0)
  for j in 0..<n {
    for i in 0..<j {
      let mut dot = 0.0
      for row in 0..<m {
        dot = dot + q[row * n + i] * q[row * n + j]
      }
      r[i * n + j] = dot
      for row in 0..<m {
        q[row * n + j] = q[row * n + j] - dot * q[row * n + i]
      }
    }
    let mut norm_sq = 0.0
    for row in 0..<m {
      let v = q[row * n + j]
      norm_sq = norm_sq + v * v
    }
    let norm = norm_sq.sqrt()
    r[j * n + j] = norm
    if norm > 1.0e-15 {
      for row in 0..<m {
        q[row * n + j] = q[row * n + j] / norm
      }
    }
  }
  (q, r)
}

///|
/// Blocked Tall-Skinny QR (TSQR) decomposition for a 2D column-unsplit
/// `ChunkedGrid` (`grid_dims[1] == 1`), returning `(Q_grid, R)` with
/// `Q^T Q ≈ I` and `Q R ≈ A`.
pub fn ChunkedGrid::tsqr(
  self : ChunkedGrid,
) -> (ChunkedGrid, @moonvec.NDArray) raise {
  if self.shape.length() != 2 || self.grid_dims[1] != 1 {
    raise @moondask.Refused::Invalid(
      reason="tsqr requires a 2D row-partitioned ChunkedGrid (grid_dims[1] == 1)",
    )
  }
  let n = self.shape[1]
  let num_row_blocks = self.grid_dims[0]
  let local_qs : Array[Array[Double]] = []
  let local_ms : Array[Int32] = []
  let r_stack : Array[Double] = []
  for bi in 0..<num_row_blocks {
    let blk = self.block([bi, 0]).unwrap()
    let m_i = blk.shape()[0]
    let vals = blk.to_doubles() catch {
      err => raise vec_fault("chunked.grid.tsqr", err)
    }
    let (qi, ri) = mgs_qr(vals, m_i, n)
    local_qs.push(qi)
    local_ms.push(m_i)
    for v in ri {
      r_stack.push(v)
    }
  }
  let (q_top, r_final) = mgs_qr(r_stack, num_row_blocks * n, n)
  let q_blocks : Array[@moonvec.NDArray] = []
  for bi in 0..<num_row_blocks {
    let m_i = local_ms[bi]
    let qi = local_qs[bi]
    let q_out : Array[Double] = Array::make(m_i * n, 0.0)
    let top_off = bi * n * n
    for row in 0..<m_i {
      for col in 0..<n {
        let mut acc = 0.0
        for kk in 0..<n {
          acc = acc + qi[row * n + kk] * q_top[top_off + kk * n + col]
        }
        q_out[row * n + col] = acc
      }
    }
    let q_nd = @moonvec.from_doubles(q_out, [m_i, n], dtype=self.dtype) catch {
      err => raise vec_fault("chunked.grid.tsqr", err)
    }
    q_blocks.push(q_nd)
  }
  let r_nd = @moonvec.from_doubles(r_final, [n, n], dtype=self.dtype) catch {
    err => raise vec_fault("chunked.grid.tsqr", err)
  }
  (
    {
      shape: self.shape.copy(),
      chunk_shape: self.chunk_shape.copy(),
      grid_dims: self.grid_dims.copy(),
      blocks: q_blocks,
      dtype: self.dtype,
    },
    r_nd,
  )
}
