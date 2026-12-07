///|
#derive(Eq, Debug, Hash)
pub(all) struct NodeId(Int32)

///|
priv enum NodeKind[T] {
  Broadcast
  Function((T) -> T)
  Buffer
  Limiter(Int32)
  Join((T, T) -> T)
}

///|
priv struct FlowNode[T] {
  kind : NodeKind[T]
  edges : Array[NodeId]
  inbox : Array[T]
  outbox : Array[T]
  mut active : Int32
  join_left : Array[T]
  join_right : Array[T]
  mut left_pred : Int32
}

///|
/// Dataflow graph supporting broadcast, function, buffer, limiter, and 2-input join nodes.
pub struct FlowGraph[T] {
  priv nodes : Array[FlowNode[T]]
}

///|
pub fn[T] FlowGraph::new() -> FlowGraph[T] {
  { nodes: [], }
}

///|
fn[T] FlowGraph::push_node(self : FlowGraph[T], kind : NodeKind[T]) -> NodeId {
  let id = NodeId(self.nodes.length())
  self.nodes.push({
    kind,
    edges: [],
    inbox: [],
    outbox: [],
    active: 0,
    join_left: [],
    join_right: [],
    left_pred: -1,
  })
  id
}

///|
pub fn[T] FlowGraph::add_broadcast(self : FlowGraph[T]) -> NodeId {
  self.push_node(Broadcast)
}

///|
pub fn[T] FlowGraph::add_function(
  self : FlowGraph[T],
  body : (T) -> T,
) -> NodeId {
  self.push_node(Function(body))
}

///|
pub fn[T] FlowGraph::add_buffer(self : FlowGraph[T]) -> NodeId {
  self.push_node(Buffer)
}

///|
pub fn[T] FlowGraph::add_limiter(self : FlowGraph[T], limit~ : Int32) -> NodeId {
  let cap = if limit < 1 { 1 } else { limit }
  self.push_node(Limiter(cap))
}

///|
pub fn[T] FlowGraph::add_join(
  self : FlowGraph[T],
  combine : (T, T) -> T,
) -> NodeId {
  self.push_node(Join(combine))
}

///|
pub fn[T] FlowGraph::connect(
  self : FlowGraph[T],
  from : NodeId,
  to : NodeId,
) -> Unit {
  let NodeId(src) = from
  let NodeId(dst) = to
  if src < 0 ||
    src >= self.nodes.length() ||
    dst < 0 ||
    dst >= self.nodes.length() {
    return
  }
  self.nodes[src].edges.push(to)
  match self.nodes[dst].kind {
    Join(_) =>
      if self.nodes[dst].left_pred < 0 {
        self.nodes[dst].left_pred = src
      }
    _ => ()
  }
}

///|
fn[T] FlowGraph::deliver(
  self : FlowGraph[T],
  from : Int32,
  to : NodeId,
  value : T,
) -> Unit {
  let NodeId(dst) = to
  let node = self.nodes[dst]
  match node.kind {
    Join(_) =>
      if from == node.left_pred || node.left_pred < 0 {
        node.join_left.push(value)
      } else {
        node.join_right.push(value)
      }
    _ => node.inbox.push(value)
  }
}

///|
pub fn[T] FlowGraph::try_put(
  self : FlowGraph[T],
  node : NodeId,
  value : T,
) -> Bool {
  let NodeId(idx) = node
  if idx < 0 || idx >= self.nodes.length() {
    return false
  }
  self.nodes[idx].inbox.push(value)
  true
}

///|
pub fn[T] FlowGraph::run_all(self : FlowGraph[T]) -> Unit {
  for ;; {
    let mut progressed = false
    for idx in 0..<self.nodes.length() {
      let node = self.nodes[idx]
      match node.kind {
        Broadcast =>
          if !node.inbox.is_empty() {
            progressed = true
            let batch = node.inbox.copy()
            node.inbox.clear()
            for item in batch {
              if node.edges.is_empty() {
                node.outbox.push(item)
              } else {
                for edge in node.edges {
                  self.deliver(idx, edge, item)
                }
              }
            }
          }
        Function(body) =>
          if !node.inbox.is_empty() {
            progressed = true
            let batch = node.inbox.copy()
            node.inbox.clear()
            for item in batch {
              let out = body(item)
              if node.edges.is_empty() {
                node.outbox.push(out)
              } else {
                for edge in node.edges {
                  self.deliver(idx, edge, out)
                }
              }
            }
          }
        Buffer =>
          if !node.inbox.is_empty() {
            progressed = true
            let batch = node.inbox.copy()
            node.inbox.clear()
            for item in batch {
              if node.edges.is_empty() {
                node.outbox.push(item)
              } else {
                for edge in node.edges {
                  self.deliver(idx, edge, item)
                }
              }
            }
          }
        Limiter(cap) =>
          while !node.inbox.is_empty() && node.active < cap {
            progressed = true
            let item = node.inbox.remove(0)
            node.active = node.active + 1
            if node.edges.is_empty() {
              node.outbox.push(item)
            } else {
              for edge in node.edges {
                self.deliver(idx, edge, item)
              }
            }
            node.active = node.active - 1
          }
        Join(combine) =>
          while !node.join_left.is_empty() && !node.join_right.is_empty() {
            progressed = true
            let left = node.join_left.remove(0)
            let right = node.join_right.remove(0)
            let out = combine(left, right)
            if node.edges.is_empty() {
              node.outbox.push(out)
            } else {
              for edge in node.edges {
                self.deliver(idx, edge, out)
              }
            }
          }
      }
    }
    if !progressed {
      break
    }
  }
}

///|
pub fn[T] FlowGraph::drain(self : FlowGraph[T], node : NodeId) -> Array[T] {
  let NodeId(idx) = node
  if idx < 0 || idx >= self.nodes.length() {
    return []
  }
  let out = self.nodes[idx].outbox.copy()
  self.nodes[idx].outbox.clear()
  out
}
