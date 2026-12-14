// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
struct Point2 {
  x : Double
  y : Double
}

///|
impl @moondask.Codec for Point2 with fn codec_name(_self) {
  "custom:point2"
}

///|
impl @moondask.Codec for Point2 with fn to_payload(self) {
  let pair : Array[Double] = [self.x, self.y]
  @moondask.Codec::to_payload(pair)
}

///|
impl @moondask.Codec for Point2 with fn from_payload(payload) {
  let pair : Array[Double] = @moondask.Codec::from_payload(payload)
  if pair.length() != 2 {
    raise @moondask.Refused::Invalid(reason="expected 2 doubles")
  }
  { x: pair[0], y: pair[1], }
}

///|
test "Payload variants and standard Codec implementations round-trip" {
  let j = Json::object({ "ok": Json::boolean(true) })
  let pj = @moondask.Codec::to_payload(j)
  assert_eq(pj.kind_name(), "json")
  let j_back : Json = try! @moondask.Codec::from_payload(pj)
  assert_eq(j_back, j)

  let raw = b"\xde\xad\xbe\xef"
  let pb = @moondask.Codec::to_payload(raw)
  assert_eq(pb.kind_name(), "in_memory")
  assert_eq(pb.byte_size(), 4)
  let raw_back : Bytes = try! @moondask.Codec::from_payload(pb)
  assert_eq(raw_back, raw)

  let s = "moondask-fory"
  let ps = @moondask.Codec::to_payload(s)
  assert_eq(ps.kind_name(), "fory")
  let s_back : String = try! @moondask.Codec::from_payload(ps)
  assert_eq(s_back, s)

  let vec : Array[Double] = [1.5, -2.25, 3.75]
  let pv = @moondask.Codec::to_payload(vec)
  let vec_back : Array[Double] = try! @moondask.Codec::from_payload(pv)
  assert_eq(vec_back, vec)

  let handle = @moondask.BufferHandle::new("buf-0", raw, dtype_tag="u8")
  let pref = @moondask.Payload::BufferRef(handle)
  assert_eq(pref.kind_name(), "buffer_ref")
  assert_eq(pref.byte_size(), 4)
  assert_eq(try! pref.as_bytes(), raw)

  let pt : Point2 = { x: 4.0, y: 9.0, }
  let pp = @moondask.Codec::to_payload(pt)
  let pt_back : Point2 = try! @moondask.Codec::from_payload(pp)
  assert_eq(pt_back.x, 4.0)
  assert_eq(pt_back.y, 9.0)

  let bad = Ok(pj.as_bytes()) catch { err => Err(err) }
  assert_true(bad is Err(_))
}
