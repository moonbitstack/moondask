///|
test "ring rank navigation and tile bounds" {
  assert_eq(@laws.ring_next_rank(0, 4), 1)
  assert_eq(@laws.ring_next_rank(3, 4), 0)
  assert_eq(@laws.ring_prev_rank(0, 4), 3)
  assert_eq(@laws.ring_prev_rank(2, 4), 1)
  assert_eq(@laws.tile_byte_offset(16, 32, 64), 48)
  assert_eq(@laws.clamp_threads(0, 8), 1)
  assert_eq(@laws.clamp_threads(16, 8), 8)
  assert_eq(@laws.clamp_threads(4, 8), 4)
}
