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

///|
/// Partner rank in a Rabenseifner/ring distance-doubling step over `world`
/// ranks.
pub fn rabenseifner_partner_valid(
  rank : Int32,
  span : Int32,
  world : Int32,
) -> Int32 where {
  proof_require: rank >= 0 &&
  rank < world &&
  span >= 1 &&
  span < world &&
  world >= 2 &&
  world < 1000000,
  proof_ensure: res => res >= 0 && res < world && res != rank,
} {
  let next = rank + span
  if next < world {
    next
  } else {
    next - world
  }
}

///|
/// Validate Rabenseifner step segment index stays within `[0, world)`.
pub fn rabenseifner_step_bound(
  step : Int32,
  world : Int32,
) -> Bool where {
  proof_require: world >= 2 && step >= 0 && step < world - 1,
  proof_ensure: res => res,
} {
  step >= 0 && step < world
}

///|
/// Verify a 10-bit coordinate stays inside the Morton 3D interleaving domain.
pub fn morton_coord_bound(
  c : Int32,
) -> Int32 where {
  proof_require: c >= 0 && c < 1024,
  proof_ensure: res => res >= 0 && res <= 1023,
} {
  c
}

///|
/// `Clamp` boundary mapping strictly lands inside `[0, len)`.
pub fn overlap_clamp_index(
  idx : Int32,
  len : Int32,
) -> Int32 where {
  proof_require: len > 0,
  proof_ensure: res => res >= 0 && res < len,
} {
  if idx < 0 {
    0
  } else if idx >= len {
    len - 1
  } else {
    idx
  }
}

///|
/// `Periodic` boundary mapping strictly lands inside `[0, len)`.
pub fn overlap_periodic_index(
  idx : Int32,
  len : Int32,
) -> Int32 where {
  proof_require: len > 0,
  proof_ensure: res => res >= 0 && res < len,
} {
  let m = idx % len
  if m < 0 {
    m + len
  } else {
    m
  }
}

///|
/// `Reflect` boundary mapping strictly lands inside `[0, len)` for `len >= 2`.
pub fn overlap_reflect_index(
  idx : Int32,
  len : Int32,
) -> Int32 where {
  proof_require: len >= 2 && len < 1000000 && idx > -1000000 && idx < 1000000,
  proof_ensure: res => res >= 0 && res < len,
} {
  let period = 2 * (len - 1)
  let m0 = idx % period
  let m = if m0 < 0 { m0 + period } else { m0 }
  if m < len {
    m
  } else {
    period - m
  }
}

///|
/// Memory budget hysteresis invariant:
/// `0 < evict_target <= spill_watermark <= max_memory_bytes`.
pub fn memory_budget_hysteresis(
  evict_target : Int64,
  spill_watermark : Int64,
  max_memory_bytes : Int64,
) -> Bool where {
  proof_require: evict_target > 0L &&
  evict_target <= spill_watermark &&
  spill_watermark <= max_memory_bytes,
  proof_ensure: res => res,
} {
  evict_target <= max_memory_bytes && spill_watermark >= evict_target
}

///|
/// Monotonic spill trigger: resident bytes above watermark always requires spill.
pub fn spill_needed_monotonic(
  resident : Int64,
  watermark : Int64,
) -> Bool where {
  proof_require: resident >= 0L && watermark >= 0L && resident > watermark,
  proof_ensure: res => res,
} {
  resident > watermark
}

///|
/// Strict DAG topological level ordering: `child_level = dep_level + 1 > dep_level`.
pub fn dag_level_strict_order(
  dep_level : Int32,
) -> Int32 where {
  proof_require: dep_level >= 0 && dep_level < 1000000,
  proof_ensure: res => res > dep_level,
} {
  dep_level + 1
}

///|
/// Chunk ceiling division covers the full array length: `ceil_div(n, cs) * cs >= n`.
pub fn chunk_ceil_div_bound(
  n : Int32,
  cs : Int32,
) -> Int32 where {
  proof_require: n >= 0 && n < 1000000 && cs > 0 && cs <= 1024,
  proof_ensure: res => res >= 0 && res * cs >= n,
} {
  if n == 0 {
    0
  } else {
    (n + cs - 1) / cs
  }
}
