// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "CheckpointCache stores native Payload without JSON wrapping" {
  let cache = @moondask.CheckpointCache::new()
  let raw = b"\x01\x02\x03\x04"
  let p = @moondask.Payload::InMemory(raw)
  cache.put_payload("bin", p)
  assert_true(cache.has_payload("bin"))
  assert_false(cache.has("bin"))
  assert_eq(cache.get_payload("bin"), Some(p))
  cache.evict_payload("bin")
  assert_false(cache.has_payload("bin"))
  assert_eq(cache.get_payload("bin"), None)

  let j = Json::number(42.0)
  cache.put_payload("num", @moondask.Payload::Json(j))
  assert_true(cache.has("num"))
  assert_true(cache.has_payload("num"))
  assert_eq(cache.get("num"), Some(j))
  assert_eq(cache.get_payload("num"), Some(@moondask.Payload::Json(j)))
  cache.evict("num")
  assert_false(cache.has_payload("num"))
}

///|
test "Inputs and Outcome Payload helpers round-trip" {
  let out = @moondask.Outcome::new()
  let raw = b"\xca\xfe\xba\xbe"
  out.put_payload("tensor", @moondask.Payload::Fory(raw))
  out.put_payload("flag", @moondask.Payload::Json(Json::boolean(true)))
  let gathered = try! out.gather_payloads(["tensor", "flag"])
  assert_eq(gathered.length(), 2)
  assert_eq(try! gathered[0].as_bytes(), raw)
  assert_eq(try! gathered[1].as_json(), Json::boolean(true))

  let deps : Map[@moondask.Key, Json] = Map([])
  deps["tensor"] = out.get("tensor")
  let args = Json::object({ "meta": Json::string("ok") })
  let inp = @moondask.Inputs::new(args~, deps~)
  assert_eq(try! inp.dep_payload("tensor").as_bytes(), raw)
  assert_eq(try! inp.arg_payload("meta").as_json(), Json::string("ok"))

  let cache = @moondask.CheckpointCache::new()
  cache.seed_payloads_from(out)
  assert_true(cache.has_payload("tensor"))
  assert_eq(try! cache.get_payload("tensor").unwrap().as_bytes(), raw)
}
