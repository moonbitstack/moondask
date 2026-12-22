///|
/// Chase-Lev style work-stealing deque delegating to `@conc.WorkStealingDeque`.
/// Owner pushes/pops at the bottom; thieves steal from the top.
pub struct Deque[T] {
  priv inner : @conc.WorkStealingDeque[T]
}

///|
/// Create an empty work-stealing deque backed by `moonsync/conc`.
pub fn[T] Deque::new(capacity~ : Int32 = 64) -> Deque[T] {
  { inner: @conc.WorkStealingDeque::new(capacity~), }
}

///|
/// Current number of elements stored in the deque.
pub fn[T] Deque::length(self : Deque[T]) -> Int32 {
  self.inner.len()
}

///|
/// Return true when the deque holds no elements.
pub fn[T] Deque::is_empty(self : Deque[T]) -> Bool {
  self.inner.is_empty()
}

///|
/// Push an item onto the owner's bottom end.
pub fn[T] Deque::push_bottom(self : Deque[T], item : T) -> Unit {
  self.inner.push_bottom(item)
}

///|
/// Pop an item from the owner's bottom end (LIFO).
pub fn[T] Deque::pop_bottom(self : Deque[T]) -> T? {
  self.inner.pop_bottom()
}

///|
/// Steal an item from the top end (FIFO).
pub fn[T] Deque::steal_top(self : Deque[T]) -> T? {
  self.inner.steal_top()
}

///|
/// Reusable slab/free-list object pool (TBB scalable_allocator equivalent).
pub struct ScalablePool[T] {
  factory : () -> T
  free : Array[T]
  mut active_count : Int32
  mut created_count : Int32
  mut reused_count : Int32
}

///|
pub fn[T] ScalablePool::new(factory : () -> T) -> ScalablePool[T] {
  { factory, free: [], active_count: 0, created_count: 0, reused_count: 0, }
}

///|
pub fn[T] ScalablePool::acquire(self : ScalablePool[T]) -> T {
  self.active_count = self.active_count + 1
  match self.free.pop() {
    Some(item) => {
      self.reused_count = self.reused_count + 1
      item
    }
    None => {
      self.created_count = self.created_count + 1
      (self.factory)()
    }
  }
}

///|
pub fn[T] ScalablePool::release(self : ScalablePool[T], item : T) -> Unit {
  if self.active_count > 0 {
    self.active_count = self.active_count - 1
  }
  self.free.push(item)
}

///|
pub fn[T] ScalablePool::in_use(self : ScalablePool[T]) -> Int32 {
  self.active_count
}

///|
pub fn[T] ScalablePool::pooled(self : ScalablePool[T]) -> Int32 {
  self.free.length()
}

///|
pub fn[T] ScalablePool::created(self : ScalablePool[T]) -> Int32 {
  self.created_count
}

///|
pub fn[T] ScalablePool::reused(self : ScalablePool[T]) -> Int32 {
  self.reused_count
}
