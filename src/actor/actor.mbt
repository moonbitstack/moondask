///|
/// Transport contract for invoking an actor method by actor ID.
pub(open) trait ActorTransport {
  async fn invoke(Self, id : String, method_name : String, args : Json) -> Json raise @moondask.Fault
}

///|
/// Pure state transition handler `(state, args) -> (new_state, reply)`.
pub type MethodFn = (Json, Json) -> (Json, Json) raise

///|
/// Supervision policy when an actor method raises an error.
#derive(Eq, Debug)
pub(all) enum RestartPolicy {
  Never
  OneForOne(max_restarts~ : Int32)
}

///|
/// Blueprint for spawning a stateful actor.
pub struct ActorSpec {
  name : String
  init : () -> Json
  methods : Map[String, MethodFn]
  policy : RestartPolicy
}

///|
pub fn ActorSpec::new(
  name : String,
  init : () -> Json,
  methods : Map[String, MethodFn],
  policy~ : RestartPolicy = OneForOne(max_restarts=3),
) -> ActorSpec {
  { name, init, methods, policy, }
}

///|
priv struct ActorRecord {
  spec : ActorSpec
  mut state : Json
  mut restarts : Int32
  mut alive : Bool
}

///|
/// In-process actor supervisor and registry.
pub struct ActorSystem {
  priv actors : Map[String, ActorRecord]
  priv mut next_id : Int32
}

///|
pub fn ActorSystem::new() -> ActorSystem {
  { actors: Map([]), next_id: 1, }
}

///|
pub fn ActorSystem::spawn(
  self : ActorSystem,
  spec : ActorSpec,
  id~ : String = "",
) -> ActorHandle {
  let actor_id = if id.is_empty() {
    let n = self.next_id
    self.next_id = n + 1
    "\{spec.name}-\{n}"
  } else {
    id
  }
  self.actors[actor_id] = {
    spec,
    state: (spec.init)(),
    restarts: 0,
    alive: true,
  }
  { id: actor_id, system: self, }
}

///|
pub fn ActorSystem::ids(self : ActorSystem) -> Array[String] {
  let out : Array[String] = []
  for id in self.actors.keys() {
    out.push(id)
  }
  out
}

///|
pub fn ActorSystem::state(self : ActorSystem, id : String) -> Json? {
  match self.actors.get(id) {
    Some(rec) => Some(rec.state)
    None => None
  }
}

///|
pub fn ActorSystem::restarts(self : ActorSystem, id : String) -> Int32 {
  match self.actors.get(id) {
    Some(rec) => rec.restarts
    None => 0
  }
}

///|
pub fn ActorSystem::stop(self : ActorSystem, id : String) -> Unit {
  match self.actors.get(id) {
    Some(rec) => rec.alive = false
    None => ()
  }
}

///|
pub fn ActorSystem::call(
  self : ActorSystem,
  id : String,
  method_name : String,
  args~ : Json = Json::null(),
) -> Json raise @moondask.Fault {
  let rec = match self.actors.get(id) {
    Some(r) => r
    None => raise @moondask.Fault::Unknown(name="actor:\{id}")
  }
  if !rec.alive {
    raise @moondask.Fault::Stopped
  }
  let handler = match rec.spec.methods.get(method_name) {
    Some(f) => f
    None =>
      raise @moondask.Fault::Unknown(name="\{rec.spec.name}.\{method_name}")
  }
  let res = Ok(handler(rec.state, args)) catch {
    error => Err(@moondask.describe(error))
  }
  match res {
    Ok((next_state, reply)) => {
      rec.state = next_state
      reply
    }
    Err(reason) => {
      match rec.spec.policy {
        Never => rec.alive = false
        OneForOne(max_restarts~) =>
          if rec.restarts < max_restarts {
            rec.restarts = rec.restarts + 1
            rec.state = (rec.spec.init)()
          } else {
            rec.alive = false
          }
      }
      raise @moondask.Fault::Failed(key=id, reason~)
    }
  }
}

///|
pub fn ActorSystem::cast(
  self : ActorSystem,
  id : String,
  method_name : String,
  args~ : Json = Json::null(),
) -> Unit raise @moondask.Fault {
  ignore(self.call(id, method_name, args~))
}

///|
pub impl ActorTransport for ActorSystem with fn invoke(
  self,
  id : String,
  method_name : String,
  args : Json,
) -> Json raise @moondask.Fault {
  self.call(id, method_name, args~)
}

///|
/// Handle to a spawned actor.
pub struct ActorHandle {
  id : String
  system : ActorSystem
}

///|
pub fn ActorHandle::id(self : ActorHandle) -> String {
  self.id
}

///|
pub fn ActorHandle::call(
  self : ActorHandle,
  method_name : String,
  args~ : Json = Json::null(),
) -> Json raise @moondask.Fault {
  self.system.call(self.id, method_name, args~)
}

///|
pub fn ActorHandle::cast(
  self : ActorHandle,
  method_name : String,
  args~ : Json = Json::null(),
) -> Unit raise @moondask.Fault {
  self.system.cast(self.id, method_name, args~)
}

///|
pub fn ActorHandle::stop(self : ActorHandle) -> Unit {
  self.system.stop(self.id)
}

///|
/// Round-robin pool of homogeneous actors (Ray `ActorPool` equivalent).
pub struct ActorPool {
  system : ActorSystem
  handles : Array[ActorHandle]
  mut cursor : Int32
}

///|
pub fn ActorPool::new(
  system : ActorSystem,
  size : Int32,
  spec : ActorSpec,
) -> ActorPool {
  let count = if size < 1 { 1 } else { size }
  let handles : Array[ActorHandle] = []
  for i in 0..<count {
    handles.push(system.spawn(spec, id="\{spec.name}-pool-\{i}"))
  }
  { system, handles, cursor: 0, }
}

///|
pub fn ActorPool::size(self : ActorPool) -> Int32 {
  self.handles.length()
}

///|
pub fn ActorPool::submit(
  self : ActorPool,
  method_name : String,
  args~ : Json = Json::null(),
) -> Json raise @moondask.Fault {
  let idx = self.cursor % self.handles.length()
  self.cursor = self.cursor + 1
  self.handles[idx].call(method_name, args~)
}

///|
pub async fn ActorPool::map(
  self : ActorPool,
  method_name : String,
  items : Array[Json],
) -> Array[Json] raise @moondask.Fault {
  let tasks = items.map(fn(item) {
    let idx = self.cursor % self.handles.length()
    self.cursor = self.cursor + 1
    let handle = self.handles[idx]
    async fn() {
      @async.pause()
      handle.call(method_name, args=item)
    }
  })
  @async.all(tasks, max_concurrent=self.handles.length()) catch {
    error => raise @moondask.Fault::Aborted(reason=@moondask.describe(error))
  }
}

///|
pub fn ActorPool::stop_all(self : ActorPool) -> Unit {
  for h in self.handles {
    h.stop()
  }
}
