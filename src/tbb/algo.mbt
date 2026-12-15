///|
fn parallel_for_range(range : Range1D, body : (Int32, Int32) -> Unit) -> Unit {
  if range.len() <= 0 {
    return
  }
  match range.split() {
    Some((left, right)) => {
      parallel_for_range(left, body)
      parallel_for_range(right, body)
    }
    None => body(range.start, range.stop)
  }
}

///|
/// Execute `body(begin, end)` across `[start, stop)` split by `grain`.
pub fn parallel_for(
  start : Int32,
  stop : Int32,
  grain~ : Int32 = 1,
  body : (Int32, Int32) -> Unit,
) -> Unit {
  parallel_for_range(Range1D::new(start, stop, grain~), body)
}

///|
fn parallel_for_2d_range(range : Range2D, body : (Range2D) -> Unit) -> Unit {
  if range.rows.len() <= 0 || range.cols.len() <= 0 {
    return
  }
  match range.split() {
    Some((a, b)) => {
      parallel_for_2d_range(a, body)
      parallel_for_2d_range(b, body)
    }
    None => body(range)
  }
}

///|
/// Execute `body(tile)` over `[0, rows) x [0, cols)` split by `row_grain` and `col_grain`.
pub fn parallel_for_2d(
  rows : Int32,
  cols : Int32,
  row_grain~ : Int32 = 1,
  col_grain~ : Int32 = 1,
  body : (Range2D) -> Unit,
) -> Unit {
  parallel_for_2d_range(
    Range2D::new(
      Range1D::new(0, rows, grain=row_grain),
      Range1D::new(0, cols, grain=col_grain),
    ),
    body,
  )
}

///|
fn[T] reduce_range(
  range : Range1D,
  init : T,
  body : (Int32, Int32, T) -> T,
  combine : (T, T) -> T,
) -> T {
  if range.len() <= 0 {
    return init
  }
  match range.split() {
    Some((left, right)) =>
      combine(
        reduce_range(left, init, body, combine),
        reduce_range(right, init, body, combine),
      )
    None => body(range.start, range.stop, init)
  }
}

///|
/// Balanced binary-tree reduction over `[start, stop)`.
pub fn[T] parallel_reduce(
  start : Int32,
  stop : Int32,
  init : T,
  grain~ : Int32 = 1,
  body : (Int32, Int32, T) -> T,
  combine : (T, T) -> T,
) -> T {
  reduce_range(Range1D::new(start, stop, grain~), init, body, combine)
}

///|
/// Blocked two-pass parallel prefix scan (`inclusive=true` by default).
pub fn[T] parallel_scan(
  values : Array[T],
  init : T,
  combine : (T, T) -> T,
  inclusive~ : Bool = true,
  grain~ : Int32 = 64,
) -> Array[T] {
  let len = values.length()
  if len == 0 {
    return []
  }
  let g = if grain < 1 { 1 } else { grain }
  let blocks = (len + g - 1) / g
  let block_totals : Array[T] = Array::make(blocks, init)
  let out : Array[T] = Array::make(len, init)
  // Pass 1: local scan per block.
  for b in 0..<blocks {
    let start = b * g
    let stop = if start + g < len { start + g } else { len }
    let mut acc = init
    for i in start..<stop {
      acc = combine(acc, values[i])
      out[i] = acc
    }
    block_totals[b] = acc
  }
  // Scan block totals into per-block prefix offsets.
  let offsets : Array[T] = Array::make(blocks, init)
  let mut run = init
  for b in 0..<blocks {
    offsets[b] = run
    run = combine(run, block_totals[b])
  }
  // Pass 2: apply block offsets and convert to exclusive if requested.
  for b in 1..<blocks {
    let start = b * g
    let stop = if start + g < len { start + g } else { len }
    let off = offsets[b]
    for i in start..<stop {
      out[i] = combine(off, out[i])
    }
  }
  if inclusive {
    out
  } else {
    let exc : Array[T] = Array::make(len, init)
    for i in 1..<len {
      exc[i] = out[i - 1]
    }
    exc
  }
}

///|
fn[T] merge_slice(
  values : Array[T],
  scratch : Array[T],
  left : Int32,
  mid : Int32,
  right : Int32,
  cmp : (T, T) -> Int32,
) -> Unit {
  let mut i = left
  let mut j = mid
  let mut k = left
  while i < mid && j < right {
    if cmp(values[i], values[j]) <= 0 {
      scratch[k] = values[i]
      i = i + 1
    } else {
      scratch[k] = values[j]
      j = j + 1
    }
    k = k + 1
  }
  while i < mid {
    scratch[k] = values[i]
    i = i + 1
    k = k + 1
  }
  while j < right {
    scratch[k] = values[j]
    j = j + 1
    k = k + 1
  }
  for p in left..<right {
    values[p] = scratch[p]
  }
}

///|
fn[T] insertion_sort(
  values : Array[T],
  left : Int32,
  right : Int32,
  cmp : (T, T) -> Int32,
) -> Unit {
  for i in (left + 1)..<right {
    let key = values[i]
    let mut j = i - 1
    while j >= left && cmp(values[j], key) > 0 {
      values[j + 1] = values[j]
      j = j - 1
    }
    values[j + 1] = key
  }
}

///|
fn[T] sort_range(
  values : Array[T],
  scratch : Array[T],
  left : Int32,
  right : Int32,
  grain : Int32,
  cmp : (T, T) -> Int32,
) -> Unit {
  if right - left <= grain {
    insertion_sort(values, left, right, cmp)
    return
  }
  let mid = left + (right - left) / 2
  sort_range(values, scratch, left, mid, grain, cmp)
  sort_range(values, scratch, mid, right, grain, cmp)
  merge_slice(values, scratch, left, mid, right, cmp)
}

///|
/// Grain-split merge sort using comparator `cmp(a, b)`.
pub fn[T] parallel_sort(
  values : Array[T],
  cmp~ : (T, T) -> Int32,
  grain~ : Int32 = 32,
) -> Unit {
  let len = values.length()
  if len <= 1 {
    return
  }
  let g = if grain < 2 { 2 } else { grain }
  let scratch = values.copy()
  sort_range(values, scratch, 0, len, g, cmp)
}

///|
/// Deterministic parallel floating-point sum backed by `moonsync/par::par_reduce_det`.
pub fn parallel_reduce_det(
  values : ArrayView[Double],
  workers~ : Int32 = 4,
) -> Double {
  @par.par_reduce_det(values, workers~)
}

///|
/// Parallel sort for `Compare` types backed by `moonsync/par::par_sort`.
pub fn[T : Compare] parallel_sort_cmp(values : Array[T]) -> Unit {
  @par.par_sort(values)
}
