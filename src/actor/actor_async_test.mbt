///|
async test "stateful actor maintains state and restarts under supervision" {
  let sys = @actor.ActorSystem::new()
  let methods : Map[String, @actor.MethodFn] = Map([])
  methods["inc"] = fn(state, args) {
    let cur = match state {
      Number(v, ..) => v
      _ => 0.0
    }
    let delta = match args {
      Number(d, ..) => d
      _ => 1.0
    }
    let next = Json::number(cur + delta)
    (next, next)
  }
  methods["boom"] = fn(_state, _args) raise {
    raise @moondask.Broken::Aborted(reason="boom")
  }
  let spec = @actor.ActorSpec::new(
    "counter",
    fn() { Json::number(0.0) },
    methods,
    policy=@actor.OneForOne(max_restarts=1),
  )
  let h = sys.spawn(spec, id="c1")
  inspect(
    h.call("inc", args=Json::number(2.0)) == Json::number(2.0),
    content="true",
  )
  h.cast("inc", args=Json::number(3.0))
  inspect(
    h.call("inc", args=Json::number(1.0)) == Json::number(6.0),
    content="true",
  )

  // First failure triggers restart and resets state to 0.
  let first_err = Ok(h.call("boom")) catch { _ => Err(()) }
  inspect(first_err is Err(_), content="true")
  inspect(sys.restarts("c1"), content="1")
  inspect(
    h.call("inc", args=Json::number(4.0)) == Json::number(4.0),
    content="true",
  )

  // Second failure exceeds max_restarts=1 and stops the actor.
  let second_err = Ok(h.call("boom")) catch { _ => Err(()) }
  inspect(second_err is Err(_), content="true")
  let stopped = Ok(h.call("inc")) catch {
    @moondask.Broken::Stopped => Err("stopped")
    _ => Err("other")
  }
  inspect(stopped is Err("stopped"), content="true")
}

///|
async test "actor pool maps work across actors" {
  let sys = @actor.ActorSystem::new()
  let methods : Map[String, @actor.MethodFn] = Map([])
  methods["sq"] = fn(state, args) {
    let x = match args {
      Number(v, ..) => v
      _ => 0.0
    }
    (state, Json::number(x * x))
  }
  let spec = @actor.ActorSpec::new("worker", fn() { Json::null() }, methods)
  let pool = @actor.ActorPool::new(sys, 3, spec)
  let out = pool.map("sq", [
    Json::number(2.0),
    Json::number(3.0),
    Json::number(4.0),
    Json::number(5.0),
  ])
  assert_eq(out, [
    Json::number(4.0),
    Json::number(9.0),
    Json::number(16.0),
    Json::number(25.0),
  ])
  pool.stop_all()
}
