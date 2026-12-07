///|
/// A half-open 1D iteration range `[start, stop)` with minimum split size `grain`.
#derive(Eq, Debug)
pub(all) struct Range1D {
  start : Int32
  stop : Int32
  grain : Int32
}

///|
pub fn Range1D::new(start : Int32, stop : Int32, grain~ : Int32 = 1) -> Range1D {
  { start, stop, grain: if grain < 1 { 1 } else { grain }, }
}

///|
pub fn Range1D::len(self : Range1D) -> Int32 {
  if self.stop > self.start {
    self.stop - self.start
  } else {
    0
  }
}

///|
pub fn Range1D::is_divisible(self : Range1D) -> Bool {
  self.len() > self.grain
}

///|
/// Split `[start, stop)` into `(left, right)` if divisible.
pub fn Range1D::split(self : Range1D) -> (Range1D, Range1D)? {
  if !self.is_divisible() {
    return None
  }
  let mid = self.start + (self.stop - self.start) / 2
  Some(
    (
      Range1D::new(self.start, mid, grain=self.grain),
      Range1D::new(mid, self.stop, grain=self.grain),
    ),
  )
}

///|
/// A 2D iteration range composed of row and column `Range1D`s.
#derive(Eq, Debug)
pub(all) struct Range2D {
  rows : Range1D
  cols : Range1D
}

///|
pub fn Range2D::new(rows : Range1D, cols : Range1D) -> Range2D {
  { rows, cols, }
}

///|
pub fn Range2D::is_divisible(self : Range2D) -> Bool {
  self.rows.is_divisible() || self.cols.is_divisible()
}

///|
/// Split along the wider divisible dimension.
pub fn Range2D::split(self : Range2D) -> (Range2D, Range2D)? {
  if !self.is_divisible() {
    return None
  }
  if self.rows.is_divisible() &&
    (!self.cols.is_divisible() || self.rows.len() >= self.cols.len()) {
    match self.rows.split() {
      Some((top, bottom)) =>
        Some((Range2D::new(top, self.cols), Range2D::new(bottom, self.cols)))
      None => None
    }
  } else {
    match self.cols.split() {
      Some((left, right)) =>
        Some((Range2D::new(self.rows, left), Range2D::new(self.rows, right)))
      None => None
    }
  }
}

///|
/// Chase-Lev style work-stealing deque: owner pushes/pops at the bottom,
/// thieves steal from the top.
pub struct Deque[T] {
  items : Array[T]
}

///|
pub fn[T] Deque::new() -> Deque[T] {
  { items: [], }
}

///|
pub fn[T] Deque::length(self : Deque[T]) -> Int32 {
  self.items.length()
}

///|
pub fn[T] Deque::is_empty(self : Deque[T]) -> Bool {
  self.items.is_empty()
}

///|
pub fn[T] Deque::push_bottom(self : Deque[T], item : T) -> Unit {
  self.items.push(item)
}

///|
pub fn[T] Deque::pop_bottom(self : Deque[T]) -> T? {
  if self.items.is_empty() {
    return None
  }
  self.items.pop()
}

///|
pub fn[T] Deque::steal_top(self : Deque[T]) -> T? {
  if self.items.is_empty() {
    return None
  }
  Some(self.items.remove(0))
}
