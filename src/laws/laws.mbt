///|
/// Return the next rank in a ring of `world` ranks.
pub fn ring_next_rank(
  rank : Int32,
  world : Int32,
) -> Int32 where {
  proof_require: rank >= 0 && world > 0 && rank < world,
  proof_ensure: res => res >= 0 && res < world,
} {
  if rank + 1 >= world {
    0
  } else {
    rank + 1
  }
}

///|
/// Return the previous rank in a ring of `world` ranks.
pub fn ring_prev_rank(
  rank : Int32,
  world : Int32,
) -> Int32 where {
  proof_require: rank >= 0 && world > 0 && rank < world,
  proof_ensure: res => res >= 0 && res < world,
} {
  if rank == 0 {
    world - 1
  } else {
    rank - 1
  }
}

///|
/// Compute the exclusive end byte offset of a non-overlapping tile slice.
pub fn tile_byte_offset(
  off : Int32,
  len : Int32,
  total : Int32,
) -> Int32 where {
  proof_require: off >= 0 && len >= 0 && total >= off && len <= total - off,
  proof_ensure: res => res >= off && res <= total,
} {
  off + len
}

///|
/// Clamp a requested thread count into `[1, max_threads]`.
pub fn clamp_threads(
  req : Int32,
  max_threads : Int32,
) -> Int32 where {
  proof_require: max_threads >= 1,
  proof_ensure: res => res >= 1 && res <= max_threads,
} {
  if req < 1 {
    1
  } else if req > max_threads {
    max_threads
  } else {
    req
  }
}
