// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Runtime resource limits and retry knobs for local, process, and cluster
/// executors. Merged via `@moonknob.Merge` (`Preset < Config < Flat`).
#derive(Eq, Debug)
pub(all) struct ClusterLimits {
  /// Hard resident memory limit in bytes.
  max_memory_bytes : Int64
  /// Soft watermark triggering LRU spill-to-store eviction.
  spill_watermark : Int64
  /// Target resident bytes after spill eviction completes.
  evict_target : Int64
  /// Per-task wall-clock timeout in milliseconds (`0` disables timeout).
  task_timeout_ms : Int32
  /// Maximum retry attempts after a worker crash or transient fault.
  max_retries : Int32
  /// Maximum concurrent in-flight tasks (`>= 1`).
  max_concurrency : Int32
}

///|
/// Default cluster limits: 256 MiB hard limit, 192 MiB spill watermark,
/// 128 MiB eviction target, no timeout, 2 retries, concurrency 4.
pub fn ClusterLimits::default() -> ClusterLimits {
  {
    max_memory_bytes: 268435456L,
    spill_watermark: 201326592L,
    evict_target: 134217728L,
    task_timeout_ms: 0,
    max_retries: 2,
    max_concurrency: 4,
  }
}

///|
/// Construct `ClusterLimits` with explicit overrides over defaults.
pub fn ClusterLimits::new(
  max_memory_bytes~ : Int64 = 268435456L,
  spill_watermark~ : Int64 = 201326592L,
  evict_target~ : Int64 = 134217728L,
  task_timeout_ms~ : Int32 = 0,
  max_retries~ : Int32 = 2,
  max_concurrency~ : Int32 = 4,
) -> ClusterLimits {
  {
    max_memory_bytes,
    spill_watermark,
    evict_target,
    task_timeout_ms,
    max_retries,
    max_concurrency,
  }
}

///|
/// Three-layer idempotent `@moonknob.Merge` resolution:
/// `Preset < base (Config) < flat optional arguments`.
pub fn ClusterLimits::resolve(
  base? : ClusterLimits,
  max_memory_bytes? : Int64,
  spill_watermark? : Int64,
  evict_target? : Int64,
  task_timeout_ms? : Int32,
  max_retries? : Int32,
  max_concurrency? : Int32,
  wins~ : @moonknob.Wins = @moonknob.Wins::Extra,
) -> ClusterLimits {
  let merge = @moonknob.Merge::new(wins)
  let preset = ClusterLimits::default()
  let cfg = match base {
    Some(b) => b
    None => preset
  }
  {
    max_memory_bytes: merge.pick(
      "max_memory_bytes",
      cfg.max_memory_bytes,
      max_memory_bytes,
    ),
    spill_watermark: merge.pick(
      "spill_watermark",
      cfg.spill_watermark,
      spill_watermark,
    ),
    evict_target: merge.pick("evict_target", cfg.evict_target, evict_target),
    task_timeout_ms: merge.pick(
      "task_timeout_ms",
      cfg.task_timeout_ms,
      task_timeout_ms,
    ),
    max_retries: merge.pick("max_retries", cfg.max_retries, max_retries),
    max_concurrency: merge.pick(
      "max_concurrency",
      cfg.max_concurrency,
      max_concurrency,
    ),
  }
}

///|
/// Validate the memory hysteresis invariant:
/// `0 < evict_target <= spill_watermark <= max_memory_bytes`.
pub fn ClusterLimits::validate(self : ClusterLimits) -> Unit raise Refused {
  if self.max_memory_bytes <= 0L {
    raise Refused::Invalid(reason="max_memory_bytes must be positive")
  }
  if self.evict_target <= 0L || self.evict_target > self.spill_watermark {
    raise Refused::Invalid(
      reason="evict_target must satisfy 0 < evict_target <= spill_watermark",
    )
  }
  if self.spill_watermark > self.max_memory_bytes {
    raise Refused::Invalid(
      reason="spill_watermark must not exceed max_memory_bytes",
    )
  }
  if self.task_timeout_ms < 0 {
    raise Refused::Invalid(reason="task_timeout_ms must be non-negative")
  }
  if self.max_retries < 0 {
    raise Refused::Invalid(reason="max_retries must be non-negative")
  }
  if self.max_concurrency < 1 {
    raise Refused::Invalid(reason="max_concurrency must be at least 1")
  }
}
