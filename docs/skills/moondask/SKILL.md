---
name: moondask
description: "Run a task graph in one process, across worker processes, or on threads: build a dependency graph of keyed tasks, pick an executor, and read the results. Use when work has dependencies and should run in parallel."
---

# moondask

```bash
moon add moonbitstack/moondask
```

```moonbit
import {
  "moonbitstack/moondask",
  "moonbitstack/moondask/local",
}
```

Core packages: `moondask` (graph, `Executor`, worker protocol), `moondask/local` (in-process), `moondask/process` (worker processes, native), `moondask/cluster` (`moonsd` discovery + work stealing + TCP), `moondask/omp` (OpenMP/thread-pool C kernels, native), `moondask/tbb` (4-target `parallel_for`/`reduce`/`scan`/`sort`, `Pipeline`, `FlowGraph`, `ScalablePool`), `moondask/actor` (supervised actors + `ActorPool`), `moondask/mpi` (point-to-point + collectives + `split`), and `moondask/chunked` (`moonvec` chunked arrays).

## TBB parallel patterns and chunked arrays

```moonbit
test {
  let sum = @tbb.parallel_reduce(
    1,
    11,
    0,
    grain=4,
    fn(begin, end, acc) {
      let mut s = acc
      for i in begin..<end {
        s = s + i
      }
      s
    },
    fn(a, b) { a + b },
  )
  assert_eq(sum, 55)
  let ca = @chunked.ChunkedArray::arange(start=0.0, stop=6.0, chunk_size=2)
  assert_eq(ca.num_chunks(), 3)
}
```

## Run a graph in this process

```moonbit
test {
  let graph = @moondask.Graph::new()
  graph.call("a", [], name="one")
  graph.call("b", [], name="one")
  graph.call("total", ["a", "b"], name="add")
  let registry = @moondask.Registry::new()
  registry.add("one", fn(_inputs) { Json::number(1.0) })
  registry.add("add", fn(inputs) {
    let mut total = 0.0
    for key in inputs.deps.keys() {
      match inputs.dep(key) {
        Number(value, ..) => total = total + value
        _ => ()
      }
    }
    Json::number(total)
  })
  assert_eq(graph.topological().length(), 3)
  ignore(registry)
}
```

`@local.Local` is the only executor that runs closures, so `graph.closure(key, deps, fn)` is the
shortcut for work that has no name.

## Send the same graph to worker processes

A worker is a program that serves a registry over standard input and output; `moondask/worker` has
the loop, `@worker.worker_cli_spec` / `@worker.parse_worker_args` / `@worker.worker_completions`
handle its CLI (`src/examples/07-worker-cli`), and `src/cmd/worker` is a working one to copy.

<!-- nocheck -->
```moonbit native
test "worker CLI spec and completions" {
  let _ = @worker.worker_cli_spec()
  let _ = @worker.worker_completions(@mooncli.Shell::Bash)
  guard @worker.parse_worker_args(["--concurrency", "2"]) is Run(cfg) else {
    fail("expected Run")
  }
  assert_eq(cfg.concurrency, 2)
}
```

```moonbit
test {
  // In a program, not a test: `worker` is the command that starts one worker.
  let graph = @moondask.Graph::new()
  graph.call("a", [], name="sum_range", args=Json::object({
    "start": Json::number(0.0),
    "count": Json::number(1000.0),
  }))
  assert_eq(graph.size(), 1)
}
```

Only named tasks cross the boundary: a node built with `Graph::closure` is refused with
`Refused::NotPortable` before anything runs. A worker that dies holding a task is replaced and the task
is retried, up to `retries`; `Inputs::attempt` says which try a task is on.

## Make one loop faster

```moonbit native
test {
  let values = FixedArray::make(1000, 1.0)
  let total = @omp.sum(values, knobs=@omp.Knobs::new(threads=4))
  assert_eq(total, 1000.0)
}
```

`@omp.sum`, `dot`, `scale`, `axpy` and `monte_carlo_pi` take `Knobs { threads, schedule, affinity }`.
`@omp.backend()` reports whether the build used OpenMP, the thread pool, or one thread.

## Rules that catch people out

- Every value a node produces is JSON, and a task body has to be `fn(Inputs) -> Json raise`.
- A node with a dependency that produced nothing is skipped, and so are its dependents; the run still
  finishes and `Outcome::failures()` says what went wrong where.
- `Graph::call` and `Graph::add` raise `Refused::Duplicate` for a key already in the graph.
- `Executor::run` is async: call it from an `async fn`, or use `submit` and `Run::wait`.
- `moondask/process` and `moondask/omp` are native only; the graph and `moondask/kernels` run
  everywhere.
