///|
test "f64 codec and reduce operations roundtrip" {
  let vals = [1.5, -2.25, 3.75]
  let bytes = @mpi.encode_f64(vals)
  assert_eq(@mpi.decode_f64(bytes), vals)
  assert_eq(@mpi.apply_reduce(@mpi.Sum, [1.0, 2.0], [3.0, 4.0]), [4.0, 6.0])
  assert_eq(@mpi.apply_reduce(@mpi.Prod, [2.0, 3.0], [4.0, 5.0]), [8.0, 15.0])
  assert_eq(@mpi.apply_reduce(@mpi.Min, [2.0, 9.0], [4.0, 1.0]), [2.0, 1.0])
  assert_eq(@mpi.apply_reduce(@mpi.Max, [2.0, 9.0], [4.0, 1.0]), [4.0, 9.0])
}

///|
test "apply_reduce_slice supports f64 f32 i64 i32 i16 i8 u64 u32 u16 u8" {
  // F64 Sum & Max
  let a_f64 = @slice.MutByteSlice::alloc(16)
  a_f64.put_f64(0, 1.5)
  a_f64.put_f64(8, 9.0)
  let b_f64 = @slice.MutByteSlice::alloc(16)
  b_f64.put_f64(0, 2.5)
  b_f64.put_f64(8, 3.0)
  @mpi.apply_reduce_slice(@mpi.Sum, @moonvec.F64, a_f64, b_f64.to_bytes()[:])
  assert_eq(a_f64.get_f64(0), 4.0)
  assert_eq(a_f64.get_f64(8), 12.0)

  // F32 Prod
  let a_f32 = @slice.MutByteSlice::alloc(8)
  a_f32.put_f32(0, (2.0 : Float))
  a_f32.put_f32(4, (3.0 : Float))
  let b_f32 = @slice.MutByteSlice::alloc(8)
  b_f32.put_f32(0, (4.0 : Float))
  b_f32.put_f32(4, (5.0 : Float))
  @mpi.apply_reduce_slice(@mpi.Prod, @moonvec.F32, a_f32, b_f32.to_bytes()[:])
  assert_eq(a_f32.get_f32(0), (8.0 : Float))
  assert_eq(a_f32.get_f32(4), (15.0 : Float))

  // I64 Min
  let a_i64 = @slice.MutByteSlice::alloc(16)
  a_i64.put_i64(0, -10L)
  a_i64.put_i64(8, 20L)
  let b_i64 = @slice.MutByteSlice::alloc(16)
  b_i64.put_i64(0, 5L)
  b_i64.put_i64(8, 7L)
  @mpi.apply_reduce_slice(@mpi.Min, @moonvec.I64, a_i64, b_i64.to_bytes()[:])
  assert_eq(a_i64.get_i64(0), -10L)
  assert_eq(a_i64.get_i64(8), 7L)

  // I32 Sum, I16 Max, I8 Min
  let a_i32 = @slice.MutByteSlice::alloc(8)
  a_i32.put_i32(0, 10)
  a_i32.put_i32(4, -3)
  let b_i32 = @slice.MutByteSlice::alloc(8)
  b_i32.put_i32(0, 32)
  b_i32.put_i32(4, 8)
  @mpi.apply_reduce_slice(@mpi.Sum, @moonvec.I32, a_i32, b_i32.to_bytes()[:])
  assert_eq(a_i32.get_i32(0), 42)
  assert_eq(a_i32.get_i32(4), 5)

  let a_i16 = @slice.MutByteSlice::alloc(4)
  a_i16.put_i16(0, -5)
  a_i16.put_i16(2, 120)
  let b_i16 = @slice.MutByteSlice::alloc(4)
  b_i16.put_i16(0, 12)
  b_i16.put_i16(2, 40)
  @mpi.apply_reduce_slice(@mpi.Max, @moonvec.I16, a_i16, b_i16.to_bytes()[:])
  assert_eq(a_i16.get_i16(0), 12)
  assert_eq(a_i16.get_i16(2), 120)

  let a_i8 = @slice.MutByteSlice::alloc(2)
  a_i8.put_i8(0, -12)
  a_i8.put_i8(1, 50)
  let b_i8 = @slice.MutByteSlice::alloc(2)
  b_i8.put_i8(0, 4)
  b_i8.put_i8(1, -3)
  @mpi.apply_reduce_slice(@mpi.Min, @moonvec.I8, a_i8, b_i8.to_bytes()[:])
  assert_eq(a_i8.get_i8(0), -12)
  assert_eq(a_i8.get_i8(1), -3)

  // U64, U32, U16, U8
  let a_u64 = @slice.MutByteSlice::alloc(8)
  a_u64.put_u64(0, 100UL)
  let b_u64 = @slice.MutByteSlice::alloc(8)
  b_u64.put_u64(0, 23UL)
  @mpi.apply_reduce_slice(@mpi.Sum, @moonvec.U64, a_u64, b_u64.to_bytes()[:])
  assert_eq(a_u64.get_u64(0), 123UL)

  let a_u32 = @slice.MutByteSlice::alloc(4)
  a_u32.put_u32(0, 12U)
  let b_u32 = @slice.MutByteSlice::alloc(4)
  b_u32.put_u32(0, 4U)
  @mpi.apply_reduce_slice(@mpi.Prod, @moonvec.U32, a_u32, b_u32.to_bytes()[:])
  assert_eq(a_u32.get_u32(0), 48U)

  let a_u16 = @slice.MutByteSlice::alloc(2)
  a_u16.put_u16(0, 60000)
  let b_u16 = @slice.MutByteSlice::alloc(2)
  b_u16.put_u16(0, 1000)
  @mpi.apply_reduce_slice(@mpi.Max, @moonvec.U16, a_u16, b_u16.to_bytes()[:])
  assert_eq(a_u16.get_u16(0), 60000)

  let a_u8 = @slice.MutByteSlice::alloc(1)
  a_u8.put_u8(0, 200)
  let b_u8 = @slice.MutByteSlice::alloc(1)
  b_u8.put_u8(0, 250)
  @mpi.apply_reduce_slice(@mpi.Max, @moonvec.U8, a_u8, b_u8.to_bytes()[:])
  assert_eq(a_u8.get_u8(0), 250)
}
