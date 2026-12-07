///|
#derive(Eq, Debug)
pub(all) enum StageMode {
  SerialInOrder
  SerialOutOfOrder
  Parallel
}

///|
pub struct Stage[T] {
  name : String
  mode : StageMode
  filter : (T) -> T?
}

///|
pub fn[T] Stage::new(
  name : String,
  mode : StageMode,
  filter : (T) -> T?,
) -> Stage[T] {
  { name, mode, filter, }
}

///|
/// Linear multi-stage token pipeline. Returning `None` from a stage drops the token.
pub struct Pipeline[T] {
  stages : Array[Stage[T]]
  mut processed_count : Int32
  mut dropped_count : Int32
}

///|
pub fn[T] Pipeline::new() -> Pipeline[T] {
  { stages: [], processed_count: 0, dropped_count: 0, }
}

///|
pub fn[T] Pipeline::add_stage(
  self : Pipeline[T],
  name : String,
  mode : StageMode,
  filter : (T) -> T?,
) -> Unit {
  self.stages.push(Stage::new(name, mode, filter))
}

///|
pub fn[T] Pipeline::processed(self : Pipeline[T]) -> Int32 {
  self.processed_count
}

///|
pub fn[T] Pipeline::dropped(self : Pipeline[T]) -> Int32 {
  self.dropped_count
}

///|
pub fn[T] Pipeline::run(self : Pipeline[T], inputs : Array[T]) -> Array[T] {
  self.processed_count = 0
  self.dropped_count = 0
  let mut tokens = inputs.copy()
  for stage in self.stages {
    let next : Array[T] = []
    for token in tokens {
      match (stage.filter)(token) {
        Some(out) => next.push(out)
        None => self.dropped_count = self.dropped_count + 1
      }
    }
    tokens = next
  }
  self.processed_count = tokens.length()
  tokens
}
