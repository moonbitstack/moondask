// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Strongly-typed stateful actor keeping state `S` in memory without JSON
/// boxing on the hot path, while optionally checkpointing through
/// `@moondask.Codec` and `@moondask.Payload`.
pub struct TypedActor[S, M, R] {
  priv name : String
  priv init : () -> S
  priv mut state : S
  priv handler : (S, M) -> (S, R) raise
  priv policy : RestartPolicy
  priv mut restarts : Int32
  priv mut alive : Bool
  priv mut snapshot : @moondask.Payload?
}

///|
/// Spawn a new `TypedActor` with an initial state factory, transition handler,
/// and supervision restart policy.
pub fn[S, M, R] TypedActor::new(
  name : String,
  init : () -> S,
  handler : (S, M) -> (S, R) raise,
  policy~ : RestartPolicy = OneForOne(max_restarts=3),
) -> TypedActor[S, M, R] {
  {
    name,
    init,
    state: init(),
    handler,
    policy,
    restarts: 0,
    alive: true,
    snapshot: None,
  }
}

///|
/// Actor name label.
pub fn[S, M, R] TypedActor::name(self : TypedActor[S, M, R]) -> String {
  self.name
}

///|
/// Current typed actor state.
pub fn[S, M, R] TypedActor::state(self : TypedActor[S, M, R]) -> S {
  self.state
}

///|
/// Total number of `OneForOne` restarts triggered so far.
pub fn[S, M, R] TypedActor::restarts(self : TypedActor[S, M, R]) -> Int32 {
  self.restarts
}

///|
/// Return true while the actor is accepting messages.
pub fn[S, M, R] TypedActor::is_alive(self : TypedActor[S, M, R]) -> Bool {
  self.alive
}

///|
/// Stop the actor so subsequent calls raise `Broken::Stopped`.
pub fn[S, M, R] TypedActor::stop(self : TypedActor[S, M, R]) -> Unit {
  self.alive = false
}

///|
/// Save a zero-JSON `@moondask.Payload` snapshot of the current state for
/// crash recovery.
pub fn[S : @moondask.Codec, M, R] TypedActor::checkpoint(
  self : TypedActor[S, M, R],
) -> @moondask.Payload raise {
  let snap = self.state.to_payload()
  self.snapshot = Some(snap)
  snap
}

///|
/// Invoke the actor directly in memory with zero JSON boxing.
pub fn[S, M, R] TypedActor::call(
  self : TypedActor[S, M, R],
  msg : M,
) -> R raise {
  if !self.alive {
    raise @moondask.Broken::Stopped
  }
  let res = Ok((self.handler)(self.state, msg)) catch {
    error => Err(@moondask.describe(error))
  }
  match res {
    Ok((next_state, reply)) => {
      self.state = next_state
      reply
    }
    Err(reason) => {
      match self.policy {
        Never => self.alive = false
        OneForOne(max_restarts~) =>
          if self.restarts < max_restarts {
            self.restarts = self.restarts + 1
            self.state = (self.init)()
          } else {
            self.alive = false
          }
      }
      raise @moondask.Broken::Failed(key=self.name, reason~)
    }
  }
}

///|
/// Invoke a checkpoint-aware actor directly in memory, restoring the latest
/// saved `@moondask.Payload` snapshot on failure when available.
pub fn[S : @moondask.Codec, M, R] TypedActor::call_checked(
  self : TypedActor[S, M, R],
  msg : M,
) -> R raise {
  if !self.alive {
    raise @moondask.Broken::Stopped
  }
  let res = Ok((self.handler)(self.state, msg)) catch {
    error => Err(@moondask.describe(error))
  }
  match res {
    Ok((next_state, reply)) => {
      self.state = next_state
      reply
    }
    Err(reason) => {
      match self.policy {
        Never => self.alive = false
        OneForOne(max_restarts~) =>
          if self.restarts < max_restarts {
            self.restarts = self.restarts + 1
            self.state = match self.snapshot {
              Some(snap) => S::from_payload(snap)
              None => (self.init)()
            }
          } else {
            self.alive = false
          }
      }
      raise @moondask.Broken::Failed(key=self.name, reason~)
    }
  }
}

///|
/// Fire-and-forget message send discarding the reply value.
pub fn[S, M, R] TypedActor::cast(
  self : TypedActor[S, M, R],
  msg : M,
) -> Unit raise {
  ignore(self.call(msg))
}

///|
/// Invoke the actor through a `@moondask.Payload` boundary using `Codec`
/// without requiring JSON intermediate objects.
pub fn[S : @moondask.Codec, M : @moondask.Codec, R : @moondask.Codec] TypedActor::call_payload(
  self : TypedActor[S, M, R],
  payload : @moondask.Payload,
) -> @moondask.Payload raise {
  let msg = M::from_payload(payload)
  let reply = self.call_checked(msg)
  reply.to_payload()
}

///|
/// Round-robin pool of homogeneous `TypedActor` instances.
pub struct TypedActorPool[S, M, R] {
  priv actors : Array[TypedActor[S, M, R]]
  priv mut cursor : Int32
}

///|
/// Create a pool of `size` independent `TypedActor` workers.
pub fn[S, M, R] TypedActorPool::new(
  size : Int32,
  name : String,
  init : () -> S,
  handler : (S, M) -> (S, R) raise,
  policy~ : RestartPolicy = OneForOne(max_restarts=3),
) -> TypedActorPool[S, M, R] {
  let count = if size < 1 { 1 } else { size }
  let actors : Array[TypedActor[S, M, R]] = []
  for i in 0..<count {
    actors.push(TypedActor::new("\{name}-\{i}", init, handler, policy~))
  }
  { actors, cursor: 0, }
}

///|
/// Number of actors in the pool.
pub fn[S, M, R] TypedActorPool::size(self : TypedActorPool[S, M, R]) -> Int32 {
  self.actors.length()
}

///|
/// Submit a single message to the next actor in round-robin order.
pub fn[S, M, R] TypedActorPool::submit(
  self : TypedActorPool[S, M, R],
  msg : M,
) -> R raise {
  let idx = self.cursor % self.actors.length()
  self.cursor = self.cursor + 1
  self.actors[idx].call(msg)
}

///|
/// Dispatch a batch of messages across the actor pool in order.
pub fn[S, M, R] TypedActorPool::map(
  self : TypedActorPool[S, M, R],
  items : Array[M],
) -> Array[R] raise {
  let out : Array[R] = []
  for item in items {
    out.push(self.submit(item))
  }
  out
}

///|
/// Sum of restarts across all actors in the pool.
pub fn[S, M, R] TypedActorPool::total_restarts(
  self : TypedActorPool[S, M, R],
) -> Int32 {
  let mut total = 0
  for actor in self.actors {
    total = total + actor.restarts()
  }
  total
}

///|
/// Stop every actor in the pool.
pub fn[S, M, R] TypedActorPool::stop_all(
  self : TypedActorPool[S, M, R],
) -> Unit {
  for actor in self.actors {
    actor.stop()
  }
}
