// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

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
