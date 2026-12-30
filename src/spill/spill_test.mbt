// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "spill manager enforces memory budget and restores cold blocks" {
  let store = @spill.MemSpillStore::new()
  // 35% of 1000 bytes = 350 bytes hard limit, soft watermark 300, target 200
  let cfg = @spill.SpillConfig::resolve(
    max_memory_bytes=350L,
    spill_watermark=300L,
    evict_target=200L,
  )
  let mgr = @spill.SpillManager::new(store, cfg)
  let mk = fn(tag : Byte) -> @moondask.Payload {
    @moondask.Payload::InMemory(Bytes::make(120, tag))
  }
  mgr.store("b0", mk(b'\x01'))
  mgr.store("b1", mk(b'\x02'))
  mgr.store("b2", mk(b'\x03'))
  mgr.store("b3", mk(b'\x04'))
  assert_true(mgr.budget().peak_bytes() <= 350L)
  assert_true(mgr.budget().spilled_count() >= 1)
  assert_true(mgr.is_spilled("b0"))
  let restored = mgr.load("b0")
  assert_eq(restored.as_bytes()[0], b'\x01')
  inspect(restored.byte_size(), content="120")
  assert_true(mgr.budget().restored_count() >= 1)
  assert_true(mgr.budget().peak_bytes() <= 350L)
  // Oversized single block must raise Exceeded::MemoryLimit
  let mut oom = false
  try
    mgr.store("huge", @moondask.Payload::InMemory(Bytes::make(500, b'\x09')))
  catch {
    @moondask.Exceeded::MemoryLimit(..) => oom = true
    _ => ()
  } noraise {
    _ => ()
  }
  assert_true(oom)
}

///|
test "dag profiler exports valid chrome trace and folded flamegraph" {
  let prof = @spill.DagProfiler::new()
  prof.record("load", "io", 0L, 120L, worker="w0", mem_bytes=1024L)
  prof.record("matmul", "compute", 120L, 480L, worker="w0", mem_bytes=4096L)
  prof.record("spill", "vfs", 600L, 50L, worker="w1", mem_bytes=2048L)
  inspect(prof.total_us(), content="650")
  assert_eq(prof.critical_path_key(), Some("matmul"))
  let chrome = prof.export_chrome_trace()
  let parsed = @moondask.decode(chrome)
  match parsed {
    Object(fields) =>
      match fields.get("traceEvents") {
        Some(Array(events)) => inspect(events.length(), content="3")
        _ => fail("expected traceEvents array")
      }
    _ => fail("expected JSON object")
  }
  let folded = prof.export_flamegraph_folded()
  assert_true(folded.contains("w0;compute;matmul 480"))
  assert_true(folded.contains("w1;vfs;spill 50"))
}
