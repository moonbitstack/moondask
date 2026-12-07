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
