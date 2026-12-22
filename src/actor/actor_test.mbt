///|
test "actor system spawns and stops actors" {
  let sys = @actor.ActorSystem::new()
  let methods : Map[String, @actor.MethodFn] = Map([])
  methods["get"] = fn(state, _args) { (state, state) }
  let spec = @actor.ActorSpec::new(
    "counter",
    fn() { Json::number(0.0) },
    methods,
  )
  let h = sys.spawn(spec, id="c1")
  inspect(h.id(), content="c1")
  inspect(sys.restarts("c1"), content="0")
  inspect(sys.state("c1") is Some(_), content="true")
  h.stop()
  inspect(sys.ids().length(), content="1")
}

///|
test "typed actor avoids JSON boxing, checkpoints, restarts, and pools" {
  let actor : @actor.TypedActor[Int64, Int64, Int64] = @actor.TypedActor::new(
    "typed-acc",
    fn() { 0L },
    fn(state, delta) raise {
      if delta < 0L {
        raise @moondask.Refused::Invalid(reason="negative delta")
      }
      let next = state + delta
      (next, next)
    },
    policy=@actor.OneForOne(max_restarts=2),
  )
  assert_eq(try! actor.call(5L), 5L)
  actor.cast(10L)
  assert_eq(actor.state(), 15L)
  ignore(try! actor.checkpoint())
  let boom = Ok(actor.call_checked(-1L)) catch { e => Err(e) }
  assert_true(boom is Err(_))
  assert_eq(actor.restarts(), 1)
  // Restored from checkpoint snapshot (15), not reset to init (0).
  assert_eq(actor.state(), 15L)
  let reply_payload = try! actor.call_payload(@moondask.Codec::to_payload(7L))
  let reply : Int64 = try! @moondask.Codec::from_payload(reply_payload)
  assert_eq(reply, 22L)
  assert_true(actor.is_alive())

  let pool : @actor.TypedActorPool[Int64, Int64, Int64] = @actor.TypedActorPool::new(
    2,
    "worker",
    fn() { 0L },
    fn(state, x) { (state + x, state + x) },
  )
  assert_eq(pool.size(), 2)
  let out = try! pool.map([1L, 2L, 3L, 4L])
  assert_eq(out, [1L, 2L, 4L, 6L])
  assert_eq(pool.total_restarts(), 0)
  pool.stop_all()
}
