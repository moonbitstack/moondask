// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Open out-of-core backing store for cold task payloads. Zero socket/moonnet
/// dependency: tests inject `MemSpillStore`, while production callers can plug
/// in encrypted disk, NVMe scratch, or object storage.
pub(open) trait SpillStore {
  fn put_spill(Self, key : String, data : Bytes) -> Unit raise
  fn get_spill(Self, key : String) -> Bytes raise
  fn delete_spill(Self, key : String) -> Unit
  fn contains_spill(Self, key : String) -> Bool
  fn spill_bytes(Self) -> Int64
}

///|
/// In-memory sandbox `SpillStore` for deterministic zero-disk spill testing.
pub struct MemSpillStore {
  blobs : Map[String, Bytes]
  mut total_bytes : Int64
}

///|
pub fn MemSpillStore::new() -> MemSpillStore {
  { blobs: Map([]), total_bytes: 0L, }
}

///|
pub impl SpillStore for MemSpillStore with fn put_spill(
  self,
  key : String,
  data : Bytes,
) -> Unit raise {
  match self.blobs.get(key) {
    Some(old) => self.total_bytes = self.total_bytes - old.length().to_int64()
    None => ()
  }
  self.blobs[key] = data
  self.total_bytes = self.total_bytes + data.length().to_int64()
}

///|
pub impl SpillStore for MemSpillStore with fn get_spill(self, key : String) -> Bytes raise {
  match self.blobs.get(key) {
    Some(b) => b
    None => raise @moondask.Broken::MissingResult(key~)
  }
}

///|
pub impl SpillStore for MemSpillStore with fn delete_spill(self, key : String) -> Unit {
  match self.blobs.get(key) {
    Some(old) => {
      self.total_bytes = self.total_bytes - old.length().to_int64()
      self.blobs.remove(key)
    }
    None => ()
  }
}

///|
pub impl SpillStore for MemSpillStore with fn contains_spill(self, key : String) -> Bool {
  self.blobs.contains(key)
}

///|
pub impl SpillStore for MemSpillStore with fn spill_bytes(self) -> Int64 {
  self.total_bytes
}

///|
/// Memory watermark hysteresis configuration for `SpillManager`.
#derive(Eq, Debug)
pub(all) struct SpillConfig {
  max_memory_bytes : Int64
  spill_watermark : Int64
  evict_target : Int64
}

///|
pub fn SpillConfig::from_limits(
  limits : @moondask.ClusterLimits,
) -> SpillConfig {
  {
    max_memory_bytes: limits.max_memory_bytes,
    spill_watermark: limits.spill_watermark,
    evict_target: limits.evict_target,
  }
}

///|
pub fn SpillConfig::resolve(
  base? : SpillConfig,
  max_memory_bytes? : Int64,
  spill_watermark? : Int64,
  evict_target? : Int64,
  wins~ : @moonknob.Wins = @moonknob.Wins::Extra,
) -> SpillConfig {
  let merge = @moonknob.Merge::new(wins)
  let cfg = match base {
    Some(b) => b
    None => SpillConfig::from_limits(@moondask.ClusterLimits::default())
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
  }
}

///|
/// Real-time resident byte tracker enforcing soft spill and hard OOM guards.
pub struct MemoryBudget {
  config : SpillConfig
  mut resident_bytes : Int64
  mut peak_bytes : Int64
  mut spilled_count : Int32
  mut restored_count : Int32
}

///|
pub fn MemoryBudget::new(
  config : SpillConfig,
) -> MemoryBudget raise @moondask.Refused {
  if config.max_memory_bytes <= 0L ||
    config.evict_target <= 0L ||
    config.evict_target > config.spill_watermark ||
    config.spill_watermark > config.max_memory_bytes {
    raise @moondask.Refused::Invalid(
      reason="expected 0 < evict_target <= spill_watermark <= max_memory_bytes",
    )
  }
  {
    config,
    resident_bytes: 0L,
    peak_bytes: 0L,
    spilled_count: 0,
    restored_count: 0,
  }
}

///|
pub fn MemoryBudget::resident_bytes(self : MemoryBudget) -> Int64 {
  self.resident_bytes
}

///|
pub fn MemoryBudget::peak_bytes(self : MemoryBudget) -> Int64 {
  self.peak_bytes
}

///|
pub fn MemoryBudget::spilled_count(self : MemoryBudget) -> Int32 {
  self.spilled_count
}

///|
pub fn MemoryBudget::restored_count(self : MemoryBudget) -> Int32 {
  self.restored_count
}

///|
pub fn MemoryBudget::needs_spill(self : MemoryBudget) -> Bool {
  self.resident_bytes > self.config.spill_watermark
}

///|
fn MemoryBudget::add_resident(self : MemoryBudget, bytes : Int64) -> Unit {
  self.resident_bytes = self.resident_bytes + bytes
  if self.resident_bytes > self.peak_bytes {
    self.peak_bytes = self.resident_bytes
  }
}

///|
fn MemoryBudget::sub_resident(self : MemoryBudget, bytes : Int64) -> Unit {
  let next = self.resident_bytes - bytes
  self.resident_bytes = if next < 0L { 0L } else { next }
}

///|
/// LRU spill-to-store manager keeping resident payload bytes under
/// `config.max_memory_bytes` while transparently restoring evicted payloads.
pub struct SpillManager {
  store : &SpillStore
  budget : MemoryBudget
  resident : Map[String, @moondask.Payload]
  lru : Array[String]
  spilled_kind : Map[String, String]
}

///|
pub fn SpillManager::new(
  store : &SpillStore,
  config : SpillConfig,
) -> SpillManager raise @moondask.Refused {
  {
    store,
    budget: MemoryBudget::new(config),
    resident: Map([]),
    lru: [],
    spilled_kind: Map([]),
  }
}

///|
pub fn SpillManager::budget(self : SpillManager) -> MemoryBudget {
  self.budget
}

///|
pub fn SpillManager::is_resident(self : SpillManager, key : String) -> Bool {
  self.resident.contains(key)
}

///|
pub fn SpillManager::is_spilled(self : SpillManager, key : String) -> Bool {
  self.spilled_kind.contains(key)
}

///|
fn SpillManager::touch(self : SpillManager, key : String) -> Unit {
  let mut i = 0
  while i < self.lru.length() {
    if self.lru[i] == key {
      ignore(self.lru.remove(i))
      break
    }
    i = i + 1
  }
  self.lru.push(key)
}

///|
fn SpillManager::evict_until(
  self : SpillManager,
  target : Int64,
  keep~ : String = "",
) -> Unit raise {
  let mut i = 0
  while self.budget.resident_bytes > target && i < self.lru.length() {
    let candidate = self.lru[i]
    if candidate == keep {
      i = i + 1
      continue
    }
    ignore(self.evict(candidate))
  }
}

///|
/// Store `payload` under `key`, spilling cold LRU entries if resident bytes
/// exceed `spill_watermark`, and raising `Exceeded::MemoryLimit` if the item
/// itself exceeds `max_memory_bytes`.
pub fn SpillManager::store(
  self : SpillManager,
  key : String,
  payload : @moondask.Payload,
) -> Unit raise {
  let size = payload.byte_size().to_int64()
  if size > self.budget.config.max_memory_bytes {
    raise @moondask.Exceeded::MemoryLimit(
      limit_bytes=self.budget.config.max_memory_bytes,
      got_bytes=size,
    )
  }
  self.release(key)
  let projected = self.budget.resident_bytes + size
  if projected > self.budget.config.spill_watermark {
    let needed = self.budget.config.max_memory_bytes - size
    let target = if self.budget.config.evict_target < needed {
      self.budget.config.evict_target
    } else {
      needed
    }
    self.evict_until(target, keep=key)
  }
  if self.budget.resident_bytes + size > self.budget.config.max_memory_bytes {
    raise @moondask.Exceeded::MemoryLimit(
      limit_bytes=self.budget.config.max_memory_bytes,
      got_bytes=self.budget.resident_bytes + size,
    )
  }
  self.resident[key] = payload
  self.budget.add_resident(size)
  self.touch(key)
}

///|
/// Load `key` from resident memory or transparently restore it from `store`.
pub fn SpillManager::load(
  self : SpillManager,
  key : String,
) -> @moondask.Payload raise {
  match self.resident.get(key) {
    Some(p) => {
      self.touch(key)
      p
    }
    None =>
      match self.spilled_kind.get(key) {
        Some(kind) => {
          let raw = self.store.get_spill(key)
          let payload = match kind {
            "json" =>
              @moondask.Payload::Json(@moondask.decode(@utf8.decode(raw)))
            "fory" => @moondask.Payload::Fory(raw)
            _ => @moondask.Payload::InMemory(raw)
          }
          self.store.delete_spill(key)
          self.spilled_kind.remove(key)
          self.budget.restored_count = self.budget.restored_count + 1
          self.store(key, payload)
          payload
        }
        None => raise @moondask.Broken::MissingResult(key~)
      }
  }
}

///|
/// Explicitly spill resident entry `key` to the backing `SpillStore`.
pub fn SpillManager::evict(self : SpillManager, key : String) -> Bool raise {
  match self.resident.get(key) {
    None => false
    Some(payload) => {
      let size = payload.byte_size().to_int64()
      let raw = match payload {
        Json(j) => @utf8.encode(@moonjson.dumps(j))
        _ => payload.as_bytes()
      }
      self.store.put_spill(key, raw)
      self.spilled_kind[key] = payload.kind_name()
      self.resident.remove(key)
      self.budget.sub_resident(size)
      self.budget.spilled_count = self.budget.spilled_count + 1
      let mut i = 0
      while i < self.lru.length() {
        if self.lru[i] == key {
          ignore(self.lru.remove(i))
          break
        }
        i = i + 1
      }
      true
    }
  }
}

///|
/// Delete `key` from both resident memory and the backing `SpillStore`.
pub fn SpillManager::release(self : SpillManager, key : String) -> Unit {
  match self.resident.get(key) {
    Some(payload) => {
      self.budget.sub_resident(payload.byte_size().to_int64())
      self.resident.remove(key)
      let mut i = 0
      while i < self.lru.length() {
        if self.lru[i] == key {
          ignore(self.lru.remove(i))
          break
        }
        i = i + 1
      }
    }
    None => ()
  }
  if self.spilled_kind.contains(key) {
    self.spilled_kind.remove(key)
    self.store.delete_spill(key)
  }
}
