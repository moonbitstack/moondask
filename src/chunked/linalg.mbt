// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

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

///|
/// Alias for `ChunkedGrid::tsqr`.
pub fn ChunkedGrid::qr(
  self : ChunkedGrid,
) -> (ChunkedGrid, @moonvec.NDArray) raise {
  self.tsqr()
}

///|
/// Tall-skinny blocked SVD via TSQR followed by Jacobi eigendecomposition of
/// `R^T R`. Returns `(U_grid, S, Vt)` where `U * diag(S) * Vt ≈ A`.
pub fn ChunkedGrid::svd(
  self : ChunkedGrid,
) -> (ChunkedGrid, @moonvec.NDArray, @moonvec.NDArray) raise {
  let (q_grid, r_nd) = self.tsqr()
  let n = r_nd.shape()[0]
  let r = r_nd.to_doubles() catch {
    err => raise vec_fault("chunked.grid.svd", err)
  }
  // Symmetric Gram matrix G = R^T R (n x n).
  let g : Array[Double] = Array::make(n * n, 0.0)
  for i in 0..<n {
    for j in 0..<n {
      let mut s = 0.0
      for k in 0..<n {
        s = s + r[k * n + i] * r[k * n + j]
      }
      g[i * n + j] = s
    }
  }
  // Initialize eigenvectors V = I.
  let v : Array[Double] = Array::make(n * n, 0.0)
  for i in 0..<n {
    v[i * n + i] = 1.0
  }
  for _ in 0..<(50 * n * n) {
    let mut p = 0
    let mut q = 1
    let mut max_off = 0.0
    for i in 0..<n {
      for j in (i + 1)..<n {
        let val = g[i * n + j].abs()
        if val > max_off {
          max_off = val
          p = i
          q = j
        }
      }
    }
    if max_off < 1.0e-14 {
      break
    }
    let app = g[p * n + p]
    let aqq = g[q * n + q]
    let apq = g[p * n + q]
    let tau = (aqq - app) / (2.0 * apq)
    let t = if tau >= 0.0 {
      1.0 / (tau + (1.0 + tau * tau).sqrt())
    } else {
      -1.0 / (-tau + (1.0 + tau * tau).sqrt())
    }
    let c = 1.0 / (1.0 + t * t).sqrt()
    let s = t * c
    for k in 0..<n {
      if k != p && k != q {
        let gkp = g[k * n + p]
        let gkq = g[k * n + q]
        g[k * n + p] = c * gkp - s * gkq
        g[p * n + k] = g[k * n + p]
        g[k * n + q] = s * gkp + c * gkq
        g[q * n + k] = g[k * n + q]
      }
    }
    g[p * n + p] = c * c * app - 2.0 * s * c * apq + s * s * aqq
    g[q * n + q] = s * s * app + 2.0 * s * c * apq + c * c * aqq
    g[p * n + q] = 0.0
    g[q * n + p] = 0.0
    for k in 0..<n {
      let vkp = v[k * n + p]
      let vkq = v[k * n + q]
      v[k * n + p] = c * vkp - s * vkq
      v[k * n + q] = s * vkp + c * vkq
    }
  }
  // Singular values and sorted column indices (descending).
  let order : Array[Int32] = []
  let sigmas : Array[Double] = []
  for i in 0..<n {
    order.push(i)
    let lam = g[i * n + i]
    sigmas.push(if lam > 0.0 { lam.sqrt() } else { 0.0 })
  }
  order.sort_by(fn(a, b) {
    if sigmas[b] > sigmas[a] {
      1
    } else if sigmas[b] < sigmas[a] {
      -1
    } else {
      0
    }
  })
  let s_sorted : Array[Double] = Array::make(n, 0.0)
  let vt : Array[Double] = Array::make(n * n, 0.0)
  let u_r : Array[Double] = Array::make(n * n, 0.0)
  for col in 0..<n {
    let orig = order[col]
    let sig = sigmas[orig]
    s_sorted[col] = sig
    for row in 0..<n {
      vt[col * n + row] = v[row * n + orig]
    }
    if sig > 1.0e-15 {
      for row in 0..<n {
        let mut acc = 0.0
        for k in 0..<n {
          acc = acc + r[row * n + k] * v[k * n + orig]
        }
        u_r[row * n + col] = acc / sig
      }
    }
  }
  let u_r_nd = @moonvec.from_doubles(u_r, [n, n], dtype=self.dtype) catch {
    err => raise vec_fault("chunked.grid.svd", err)
  }
  let u_blocks : Array[@moonvec.NDArray] = []
  for bi in 0..<q_grid.grid_dims[0] {
    let qb = q_grid.block([bi, 0]).unwrap()
    let ub = @moonvec.matmul(qb, u_r_nd) catch {
      err => raise vec_fault("chunked.grid.svd", err)
    }
    u_blocks.push(ub)
  }
  let s_nd = @moonvec.from_doubles(s_sorted, [n], dtype=self.dtype) catch {
    err => raise vec_fault("chunked.grid.svd", err)
  }
  let vt_nd = @moonvec.from_doubles(vt, [n, n], dtype=self.dtype) catch {
    err => raise vec_fault("chunked.grid.svd", err)
  }
  (
    {
      shape: self.shape.copy(),
      chunk_shape: self.chunk_shape.copy(),
      grid_dims: self.grid_dims.copy(),
      blocks: u_blocks,
      dtype: self.dtype,
    },
    s_nd,
    vt_nd,
  )
}
