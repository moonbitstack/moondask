// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Core contracts, four-state payloads, faults, limits, and worker protocol.
pub using @spec {
  trait Codec,
  type AsyncHandler,
  type Body,
  type Broken,
  type BufferHandle,
  type Cancel,
  type ClusterLimits,
  type Exceeded,
  type Handler,
  type Inputs,
  type Key,
  type Outcome,
  type Payload,
  type Refused,
  type Registry,
  type Reply,
  type Request,
  type Task,
  apply,
  args_of,
  decode,
  deps_of,
  describe,
  doubles,
  encode,
  numbers,
  portable,
}

///|
/// Task graphs, executors, lineage recovery, delayed values, and optimizer.
pub using @dag {
  trait Executor,
  type CheckpointCache,
  type DaskDelayed,
  type Graph,
  type Run,
  cull_graph,
  fuse_linear_chains,
  optimize_graph,
  recompute_lineage,
  submit,
}
