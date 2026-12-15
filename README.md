<div align="center">

<img src="docs/assets/logo.svg" alt="moondask" width="84" height="84" />

# moondask

<p>
<a href="https://moonbitstack.github.io/moondask/">Overview</a> ·
<a href="https://moonbitstack.github.io/moondask/guide.html">Guide</a> ·
<a href="https://moonbitstack.github.io/moondask/lab.html">Lab</a> ·
<a href="https://moonbitstack.github.io/moondask/api.html">API</a> ·
<a href="https://mooncakes.io/docs/moonbitstack/moondask">mooncakes</a>
</p>

[![mooncakes](https://img.shields.io/badge/mooncakes-moonbitstack%2Fmoondask-2f6f4e)](https://mooncakes.io/docs/moonbitstack/moondask)
[![license](https://img.shields.io/badge/license-Apache--2.0-2f6f4e)](LICENSE)

</div>

Task graphs, and the executors that run them. A graph is a plan: keys, the keys each one reads, and
what it does. It runs nowhere until an executor is handed one, so the same plan can be printed,
costed, moved between executors, and run twice. Swapping the executor is the only change between a
laptop and a cluster.

```moonbit
test {
  let graph = @moondask.Graph::new()
  graph.call("left", [], name="sum_range", args=Json::object({
    "start": Json::number(0.0),
    "count": Json::number(1000.0),
  }))
  graph.call("right", [], name="sum_range", args=Json::object({
    "start": Json::number(1000.0),
    "count": Json::number(1000.0),
  }))
  graph.call("total", ["left", "right"], name="add")
  assert_eq(graph.topological().join(" -> "), "left -> right -> total")
}
```

## Install

```bash
moon add moonbitstack/moondask
```

```moonbit
import {
  "moonbitstack/moondask",
  "moonbitstack/moondask/local",
}
```

## The five calls

Every executor answers the same five calls. `submit` hands over a graph, `Run::wait` waits,
`Run::cancel` stops it, `map` applies one task to many values, and `gather` reads the values of the
keys you ask for. Writing an executor means writing `run`; the rest follow from it.

```moonbit
test {
  let graph = @moondask.Graph::new()
  let parts = []
  for index in 0..<2 {
    let key = "chunk-\{index}"
    graph.call(key, [], name="echo", args=Json::number(index.to_double()))
    parts.push(key)
  }
  graph.call("total", parts, name="echo")
  // A plan that is only checked is a plan that has not run.
  assert_eq(graph.size(), 3)
}
```

`moondask/local` runs that plan in this process; `moondask/process` runs it on worker programs.

## Executors

| Executor | Where the work runs | What it is for |
|:--|:--|:--|
| `moondask/local` | the current process, one level of the graph at a time | plans, closures, tasks that suspend |
| `moondask/process` | a pool of worker programs, one request in flight per worker | parallel arithmetic, a graph bigger than one core |
| `moondask/cluster` | discovered worker endpoints (`moonsd`) with work stealing | distributed graphs and automatic failover |
| `moondask/omp` | C threads / OpenMP (`-fopenmp`) inside one call | `sum`, `dot`, `scale`, `axpy`, `min`, `max`, `fma`, `prefix_sum`, `sort`, `monte_carlo_pi` |
| `moondask/tbb` | portable parallel patterns across all targets | `parallel_for`, `parallel_reduce`, `parallel_scan`, `parallel_sort`, `Pipeline`, `FlowGraph`, `ScalablePool` |
| `moondask/actor` | supervised stateful actors and round-robin pools | stateful services with `OneForOne` restart policies |
| `moondask/mpi` | rank-to-rank and collective communication (`Comm`, `Fabric`) | `send`/`recv`, `bcast`, `scatter`, `gather`, `allreduce_f64`, `scan_f64`, `split` |
| `moondask/chunked` | chunked 1D arrays backed by `moonvec` | out-of-core / distributed `add`, `sub`, `mul`, `scale`, `sum`, `mean`, `min`, `max`, `dot` |

`moondask/local` starts the nodes of a level together up to its concurrency, so a task that suspends
overlaps with its neighbours. It is not parallel: a MoonBit closure never crosses a thread, so
arithmetic on one core is what it gives. It is the only executor that runs closures.

`moondask/process` sends each node to a worker program as one JSON line and reads one JSON line back,
so only named tasks travel: a node that carries a closure is refused before the run starts. Work is
handed out as dependencies finish, and a task whose worker dies goes back on the queue for another
worker, up to `retries` times. `moondask/worker` is the other end of that protocol, and
`src/cmd/worker` is a worker that serves the kernels in `moondask/kernels`.

`moondask/omp` is the one package with C in it: `sum`, `dot`, `scale`, `axpy` and a Monte Carlo
estimate of π over flat arrays of doubles, with the thread count, the splitting schedule and core
placement as knobs. Compiled with `-fopenmp` the loops are OpenMP's; without it the same loops run on
a pool of pthreads, or of Win32 threads; with one thread they run on the caller's. `backend()` says
which of the three a build took. Turning OpenMP on takes the flag in two places — the stub, and the
program that links it — because the runtime is pulled in at the last link.

## Interface

| Item | Signature | Notes |
|:--|:--|:--|
| `Key` | `String` | a node's name |
| `Task::call` | `(Key, Array[Key], name~ : String, args~ : Json) -> Task` | a named task: travels |
| `Task::closure` | `(Key, Array[Key], Handler) -> Task` | a closure: stays in the process |
| `Graph::new` | `() -> Graph` | an empty plan |
| `Graph::call` | `(Graph, Key, Array[Key], name~, args~) -> Unit raise` | add a named node |
| `Graph::map` | `(Graph, String, Array[Key], name~) -> Array[Key] raise` | one node per input |
| `Graph::topological` | `(Graph) -> Array[Key] raise` | a runnable order, ties by insertion |
| `Graph::levels` | `(Graph) -> Array[Array[Key]] raise` | the nodes that can run together |
| `Executor::run` | `(Self, Graph, cancel? : Cancel) -> Outcome raise` | the one method to write |
| `Executor::map` | `(Self, Array[Json], name~) -> Array[Json] raise` | one task over many values |
| `Executor::gather` | `(Self, Graph, keys~ : Array[Key]) -> Array[Json] raise` | run, then read |
| `submit` | `(&Executor, Graph) -> Run` | a plan and a stop flag |
| `Run::wait` | `(Run) -> Outcome raise` | run it, once |
| `Run::cancel` | `(Run) -> Unit` | stop before the nodes that have not started |
| `Outcome::get` | `(Outcome, Key) -> Json raise` | a value, or why there is none |
| `Outcome::to_json` | `(Outcome) -> Json` | the whole run, comparable |
| `Registry::add` | `(Registry, String, Handler) -> Unit` | the names a worker serves |
| `Inputs::dep` | `(Inputs, Key) -> Json raise` | a dependency's value |
| `Local::new` | `(registry? : Registry, concurrency? : Int) -> Local` | in-process executor |
| `Process::new` | `(worker~ : Array[String], workers~ : Int, retries~ : Int, timeout~ : Int) -> Process` | worker processes |
| `omp.sum` | `(FixedArray[Double], knobs~ : Knobs) -> Double` | a parallel reduction |
| `omp.Knobs` | `{ threads : Int, schedule : Schedule, affinity : Affinity }` | the knobs |
| `Refused` | suberror | `Duplicate`, `Missing`, `Cycle`, `Unknown`, `NotPortable`, `Invalid` |
| `Exceeded` | suberror | `Timeout`, `Retries`, `Capacity` |
| `Broken` | suberror | `MissingResult`, `Failed`, `Aborted`, `Stopped` |
| `Codec` | trait | Open binary/JSON payload codec (`Json`, `Bytes`, `String`, `Int64`, `Double`, `Array[Double]`, `@moonfory.Value`) |
| `Payload` | enum | `InMemory`, `Fory`, `BufferRef`, `Json` |
| `BufferHandle` | struct | Shared zero-copy handle (`id`, `offset`, `length`) |
| `omp.Grid3` / `omp.TileCtx` | struct | 3D tile grid & disjoint `@slice.MutByteSlice` tile dispatch (`omp.dispatch_grid`) |
| `mpi.Comm` slice collectives | async fn | `bcast_slice`, `reduce_scatter`, `allreduce_ring`, `allreduce_slice` |

## What a value is

Every value a node produces is JSON. That is what makes one graph runnable under any executor, and
what makes `Outcome::to_json` comparable between them. A task reads its own arguments and the values
of its dependencies through `Inputs`:

```moonbit
test {
  let inputs = @moondask.Inputs::new(
    args=Json::object({ "alpha": Json::number(2.0) }),
    deps=Map([("x", Json::array([Json::number(1.0), Json::number(2.0)]))]),
  )
  assert_eq(inputs.number("alpha"), 2.0)
  let x = @moondask.doubles(inputs.dep("x"))
  assert_eq(x.length(), 2)
}
```

A node whose dependencies produced nothing is skipped, and its dependents are skipped with it, so one
failed branch costs its own branch and nothing else.

## Failures

A task that raises is recorded against its key and the run continues. The fault a `run` raises is
about the graph: a duplicate key, a dependency no node provides, a cycle, or a closure handed to an
executor that cannot carry it.

```moonbit
test {
  let graph = @moondask.Graph::new()
  graph.call("a", ["b"], name="add")
  graph.call("b", ["a"], name="add")
  let why = try {
    graph.validate()
    "no problem"
  } catch {
    @moondask.Refused::Cycle(keys~) => keys.join(", ")
    _ => "another fault"
  }
  assert_eq(why, "a, b")
}
```

## In the browser

`moondask/examples/browser` compiles the library to JavaScript and exports one function. The
[lab](https://moonbitstack.github.io/moondask/lab.html) imports that module and shows what
it returns: the levels the graph was planned into, the tasks a work-stealing pool drained, and a
timed reduction. Nothing on the page recomputes any of it in hand-written JavaScript.

## Examples

| Example | What it shows |
|:--|:--|
| `src/examples/01-graph` | a plan, its order, its levels, and a cycle it refuses |
| `src/examples/02-local` | one process, per-node timings |
| `src/examples/03-worker-pool` | the same graph on one process and on four workers, timed |
| `src/examples/04-parallel-kernels` | one kernel at one, two, four and all cores, timed |
| `src/examples/05-tour` | the whole surface in one run |
| `src/examples/06-stage2-tour` | `tbb`, `cluster` + `moonsd`, `actor`, `mpi`, and `chunked` in one run |
| `src/examples/07-worker-cli` | `worker_cli_spec`, `parse_worker_args` (`Config < Env < Cli`), and `worker_completions` |

<!-- nocheck -->
```moonbit native
test "parse worker CLI args" {
  let _spec = @worker.worker_cli_spec()
  let _bash = @worker.worker_completions(@mooncli.Shell::Bash)
  guard @worker.parse_worker_args(["--concurrency", "2"]) is Run(cfg) else {
    fail("expected Run")
  }
  assert_eq(cfg.concurrency, 2)
}
```

```bash
moon run src/examples/05-tour --target native
```

## Limits

- A closure cannot leave the process it was made in, so `moondask/process` refuses a graph that holds
  one. Write those nodes as named tasks in a registry.
- `moondask/omp` needs a C compiler and native threads; `moondask/kernels` is the same arithmetic in
  plain MoonBit and runs on every target.
- The worker protocol is one request and one reply per line, so a worker holds one task at a time and
  a value has to fit in a line.
- Adding terms in a different order changes the last digits of a floating-point reduction. A graph
  gives the same bytes under any executor; splitting a sum differently does not.

## Conformance

- Formal SMT contracts in `src/laws` (`ring_next_rank`, `ring_prev_rank`, `tile_byte_offset`, `clamp_threads`) verified with `moon prove src/laws` (Z3).
- OpenMP native symbol and ABI checks verified via `python scripts/check_openmp.py`.
- Cross-target unit and async collective suites run across `native`, `wasm`, `wasm-gc`, and `js`.

## Licence

Apache-2.0.
