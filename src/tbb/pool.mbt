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
