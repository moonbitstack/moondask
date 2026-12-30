// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "cull_graph prunes unreachable branches" {
  let g = @moondask.Graph::new()
  g.closure("a", [], fn(_i) { Json::number(2.0) })
  g.closure("b", ["a"], fn(i) raise {
    match i.dep("a") {
      Number(v, ..) => Json::number(v * 3.0)
      _ => Json::number(0.0)
    }
  })
  g.closure("dead1", [], fn(_i) { Json::number(99.0) })
  g.closure("dead2", ["dead1"], fn(i) raise { i.dep("dead1") })
  let culled = @moondask.cull_graph(g, ["b"])
  inspect(culled.size(), content="2")
  assert_true(culled.contains("a"))
  assert_true(culled.contains("b"))
  assert_false(culled.contains("dead1"))
  assert_false(culled.contains("dead2"))
}

///|
test "fuse_linear_chains compresses 4-step chain to 1 node" {
  let g = @moondask.Graph::new()
  g.closure("s0", [], fn(_i) { Json::number(5.0) })
  g.closure("s1", ["s0"], fn(i) raise {
    match i.dep("s0") {
      Number(v, ..) => Json::number(v + 3.0)
      _ => Json::number(0.0)
    }
  })
  g.closure("s2", ["s1"], fn(i) raise {
    match i.dep("s1") {
      Number(v, ..) => Json::number(v * 2.0)
      _ => Json::number(0.0)
    }
  })
  g.closure("s3", ["s2"], fn(i) raise {
    match i.dep("s2") {
      Number(v, ..) => Json::number(v - 4.0)
      _ => Json::number(0.0)
    }
  })
  let opt = @moondask.optimize_graph(g, ["s3"])
  inspect(opt.size(), content="1")
  assert_true(opt.contains("s3"))
  // Verify exact fused computation: ((5 + 3) * 2) - 4 = 12
  let task = opt.get("s3").unwrap()
  match task.body {
    Fn(h) => assert_eq(h(@moondask.Inputs::new()), Json::number(12.0))
    _ => fail("expected fused closure node")
  }
}

///|
test "cluster limits 3-layer merge and validation" {
  let preset = @moondask.ClusterLimits::default()
  let base = @moondask.ClusterLimits::resolve(
    base=preset,
    max_memory_bytes=1024L,
    spill_watermark=768L,
    evict_target=512L,
  )
  let flat = @moondask.ClusterLimits::resolve(base~, max_retries=5)
  inspect(flat.max_memory_bytes, content="1024")
  inspect(flat.spill_watermark, content="768")
  inspect(flat.evict_target, content="512")
  inspect(flat.max_retries, content="5")
  flat.validate()
  let bad = @moondask.ClusterLimits::new(
    max_memory_bytes=100L,
    spill_watermark=200L,
    evict_target=50L,
  )
  let mut rejected = false
  try bad.validate() catch {
    _ => rejected = true
  } noraise {
    _ => ()
  }
  assert_true(rejected)
}

///|
test "error_class maps refused, exceeded, and broken" {
  let r = @moondask.Refused::Invalid(reason="bad")
  let e = @moondask.Exceeded::MemoryLimit(limit_bytes=10L, got_bytes=20L)
  let b = @moondask.Broken::Stopped
  inspect(r.error_class().to_string(), content="Refused")
  inspect(e.error_class().to_string(), content="Exceeded")
  inspect(b.error_class().to_string(), content="Broken")
}
