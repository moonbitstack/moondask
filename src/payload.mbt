// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Descriptor for a shared or out-of-core byte buffer transferred between tasks.
#derive(Eq, Debug)
pub(all) struct BufferHandle {
  id : String
  byte_len : Int32
  dtype_tag : String
  data : Bytes
}

///|
/// Construct a `BufferHandle` from an identifier, byte payload, and optional dtype tag.
pub fn BufferHandle::new(
  id : String,
  data : Bytes,
  dtype_tag~ : String = "bytes",
) -> BufferHandle {
  { id, byte_len: data.length(), dtype_tag, data, }
}

///|
/// Construct a `BufferHandle` from a `@slice.MutByteSlice`.
pub fn BufferHandle::of_slice(
  id : String,
  slice : @slice.MutByteSlice,
  dtype_tag~ : String = "bytes",
) -> BufferHandle {
  let data = slice.to_bytes()
  { id, byte_len: data.length(), dtype_tag, data, }
}

///|
/// Construct a `BufferHandle` from a `BytesView`.
pub fn BufferHandle::of_view(
  id : String,
  view : BytesView,
  dtype_tag~ : String = "bytes",
) -> BufferHandle {
  let data = view.to_owned()
  { id, byte_len: data.length(), dtype_tag, data, }
}

///|
/// Four-state wire/memory payload carried between tasks and executors.
#derive(Eq, Debug)
pub(all) enum Payload {
  InMemory(Bytes)
  Fory(Bytes)
  BufferRef(BufferHandle)
  Json(Json)
}

///|
/// Byte size of the underlying payload representation.
pub fn Payload::byte_size(self : Payload) -> Int32 {
  match self {
    InMemory(b) | Fory(b) => b.length()
    BufferRef(h) => h.byte_len
    Json(j) => @moonjson.dumps(j).length()
  }
}

///|
/// Human-readable variant tag of this `Payload`.
pub fn Payload::kind_name(self : Payload) -> String {
  match self {
    InMemory(_) => "in_memory"
    Fory(_) => "fory"
    BufferRef(_) => "buffer_ref"
    Json(_) => "json"
  }
}

///|
/// Encode any `@moonfory.Codec` value into a `Payload::Fory`.
pub fn[T : @moonfory.Codec] Payload::to_fory_bytes(value : T) -> Payload raise {
  Fory(@moonfory.dumps(value))
}

///|
/// Decode a `@moonfory.Codec` value from `Payload::Fory` (or `InMemory` bytes).
pub fn[T : @moonfory.Codec] Payload::from_fory_bytes(self : Payload) -> T raise {
  match self {
    Fory(bytes) | InMemory(bytes) => @moonfory.loads(bytes)
    _ =>
      raise Refused::Invalid(
        reason="expected Fory payload, got " + self.kind_name(),
      )
  }
}

///|
/// Extract raw `Bytes` from `InMemory`, `Fory`, or `BufferRef` payloads.
pub fn Payload::as_bytes(self : Payload) -> Bytes raise Refused {
  match self {
    InMemory(b) | Fory(b) => b
    BufferRef(h) => h.data
    Json(_) => raise Refused::Invalid(reason="expected byte payload, got json")
  }
}

///|
/// Borrow a zero-copy `BytesView` from `InMemory`, `Fory`, or `BufferRef` payloads.
pub fn Payload::as_view(self : Payload) -> BytesView raise Refused {
  match self {
    InMemory(b) | Fory(b) => b[:]
    BufferRef(h) => h.data[:]
    Json(_) => raise Refused::Invalid(reason="expected byte payload, got json")
  }
}

///|
/// Construct a `Payload::InMemory` from a `@slice.MutByteSlice`.
pub fn Payload::from_slice(slice : @slice.MutByteSlice) -> Payload {
  InMemory(slice.to_bytes())
}

///|
/// Extract `Json` from a `Payload::Json`.
pub fn Payload::as_json(self : Payload) -> Json raise Refused {
  match self {
    Json(j) => j
    _ =>
      raise Refused::Invalid(
        reason="expected json payload, got " + self.kind_name(),
      )
  }
}

///|
/// Open serialization contract allowing custom user types to cross task boundaries.
pub(open) trait Codec {
  fn codec_name(Self) -> String
  fn to_payload(Self) -> Payload raise
  fn from_payload(Payload) -> Self raise
}

///|
pub impl Codec for Json with fn codec_name(_self) {
  "json"
}

///|
pub impl Codec for Json with fn to_payload(self) {
  Payload::Json(self)
}

///|
pub impl Codec for Json with fn from_payload(payload) {
  payload.as_json()
}

///|
pub impl Codec for Bytes with fn codec_name(_self) {
  "bytes"
}

///|
pub impl Codec for Bytes with fn to_payload(self) {
  Payload::InMemory(self)
}

///|
pub impl Codec for Bytes with fn from_payload(payload) {
  payload.as_bytes()
}

///|
pub impl Codec for String with fn codec_name(_self) {
  "fory:string"
}

///|
pub impl Codec for String with fn to_payload(self) {
  Payload::Fory(@moonfory.dumps(self))
}

///|
pub impl Codec for String with fn from_payload(payload) {
  payload.from_fory_bytes()
}

///|
pub impl Codec for Int64 with fn codec_name(_self) {
  "fory:i64"
}

///|
pub impl Codec for Int64 with fn to_payload(self) {
  Payload::Fory(@moonfory.dumps(self))
}

///|
pub impl Codec for Int64 with fn from_payload(payload) {
  payload.from_fory_bytes()
}

///|
pub impl Codec for Double with fn codec_name(_self) {
  "fory:f64"
}

///|
pub impl Codec for Double with fn to_payload(self) {
  Payload::Fory(@moonfory.dumps(self))
}

///|
pub impl Codec for Double with fn from_payload(payload) {
  payload.from_fory_bytes()
}

///|
pub impl Codec for Array[Double] with fn codec_name(_self) {
  "fory:f64[]"
}

///|
pub impl Codec for Array[Double] with fn to_payload(self) {
  Payload::Fory(@moonfory.dumps(self))
}

///|
pub impl Codec for Array[Double] with fn from_payload(payload) {
  payload.from_fory_bytes()
}

///|
pub impl Codec for @moonfory.Value with fn codec_name(_self) {
  "fory:value"
}

///|
pub impl Codec for @moonfory.Value with fn to_payload(self) {
  Payload::Fory(@moonfory.dumps(self))
}

///|
pub impl Codec for @moonfory.Value with fn from_payload(payload) {
  payload.from_fory_bytes()
}
