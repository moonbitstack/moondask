///|
/// The kernels one element at a time, in MoonBit, with no threads.
///
/// These are the definition the parallel kernels are checked against, and they
/// are what to use on a target without threads. They are also fast enough to be
/// worth having on their own: the loop is the same, only the split is missing.
pub fn sum_serial(values : FixedArray[Double]) -> Double {
  let mut total = 0.0
  for index in 0..<values.length() {
    total = total + values[index]
  }
  total
}

///|
pub fn dot_serial(a : FixedArray[Double], b : FixedArray[Double]) -> Double {
  let mut total = 0.0
  let len = if a.length() < b.length() { a.length() } else { b.length() }
  for index in 0..<len {
    total = total + a[index] * b[index]
  }
  total
}

///|
pub fn scale_serial(values : FixedArray[Double], alpha : Double) -> Unit {
  for index in 0..<values.length() {
    values[index] = values[index] * alpha
  }
}

///|
pub fn axpy_serial(
  alpha : Double,
  x : FixedArray[Double],
  y : FixedArray[Double],
) -> Unit {
  let len = if x.length() < y.length() { x.length() } else { y.length() }
  for index in 0..<len {
    y[index] = alpha * x[index] + y[index]
  }
}

///|
pub fn min_serial(values : FixedArray[Double]) -> Double {
  if values.is_empty() {
    return 0.0
  }
  let mut best = values[0]
  for index in 1..<values.length() {
    if values[index] < best {
      best = values[index]
    }
  }
  best
}

///|
pub fn max_serial(values : FixedArray[Double]) -> Double {
  if values.is_empty() {
    return 0.0
  }
  let mut best = values[0]
  for index in 1..<values.length() {
    if values[index] > best {
      best = values[index]
    }
  }
  best
}

///|
pub fn fma_serial(
  a : FixedArray[Double],
  b : FixedArray[Double],
  c : FixedArray[Double],
  out : FixedArray[Double],
) -> Unit {
  let mut len = a.length()
  if b.length() < len {
    len = b.length()
  }
  if c.length() < len {
    len = c.length()
  }
  if out.length() < len {
    len = out.length()
  }
  for index in 0..<len {
    out[index] = a[index] * b[index] + c[index]
  }
}

///|
pub fn prefix_sum_serial(values : FixedArray[Double]) -> FixedArray[Double] {
  let len = values.length()
  let out = FixedArray::make(len, 0.0)
  let mut acc = 0.0
  for index in 0..<len {
    acc = acc + values[index]
    out[index] = acc
  }
  out
}

///|
pub fn sort_serial(values : FixedArray[Double]) -> Unit {
  let len = values.length()
  if len <= 1 {
    return
  }
  let scratch = FixedArray::make(len, 0.0)
  let mut width = 1
  while width < len {
    let mut left = 0
    while left < len {
      let mid = if left + width < len { left + width } else { len }
      let right = if left + width * 2 < len { left + width * 2 } else { len }
      let mut i = left
      let mut j = mid
      let mut k = left
      while i < mid && j < right {
        if values[i] <= values[j] {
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
      left = left + width * 2
    }
    width = width * 2
  }
}
