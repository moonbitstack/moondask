///|
/// The plan the site pours: one named task per shard, one normalising task on
/// top of each, and a single reduction that reads them all.
fn build_plan(
  chunks : Int32,
) -> (Int32, Array[Array[String]], Array[String]) raise @moondask.Fault {
  let g = @moondask.Graph::new()
  let mapped : Array[String] = []
  let mut i = 0
  while i < chunks {
    let k = "shard-\{i}"
    g.call(k, [], name="sum_range")
    let f = "norm-\{i}"
    g.call(f, [k], name="scale")
    mapped.push(f)
    i = i + 1
  }
  g.call("allreduce", mapped, name="reduce")
  (g.size(), g.levels(), g.topological())
}

///|
/// Drain a deque the way a pool does: the owner pulls the bottom of its own
/// queue, every other worker steals the top. Returns how many steals landed.
fn drain_deque(
  deque : @tbb.Deque[Int32],
  loads : Array[Int32],
  workers : Int32,
) -> Int32 {
  let mut stolen = 0
  let mut round = 0
  while !deque.is_empty() {
    let worker = round % workers
    if worker == 0 {
      match deque.pop_bottom() {
        Some(_) => loads[worker] = loads[worker] + 1
        None => ()
      }
    } else {
      match deque.steal_top() {
        Some(_) => {
          loads[worker] = loads[worker] + 1
          stolen = stolen + 1
        }
        None => ()
      }
    }
    round = round + 1
  }
  stolen
}

///|
#export_name("simulate_vessel")
pub fn simulate_vessel(chunks : Int32, workers : Int32) -> String {
  let safe_chunks = if chunks < 2 {
    2
  } else if chunks > 16 {
    16
  } else {
    chunks
  }
  let safe_workers = if workers < 1 {
    1
  } else if workers > 8 {
    8
  } else {
    workers
  }

  let plan_res = Ok(build_plan(safe_chunks)) catch { e => Err(e) }
  match plan_res {
    Err(f) =>
      (
        Json::object({
          "ok": Json::boolean(false),
          "error": Json::string(f.message()),
        }) : Json).stringify()
    Ok((total_nodes, levels, topo)) => {
      // One deque per level, drained by the pool. The counts are the real
      // thing: they come from the same Deque the package ships.
      let tasks_per_level = safe_chunks * 2
      let deque : @tbb.Deque[Int32] = @tbb.Deque::new()
      let mut pushed = 0
      while pushed < tasks_per_level * levels.length() {
        deque.push_bottom(pushed)
        pushed = pushed + 1
      }
      let loads : Array[Int32] = []
      let mut w = 0
      while w < 8 {
        loads.push(0)
        w = w + 1
      }
      let stolen = drain_deque(deque, loads, safe_workers)

      // A real parallel reduction, timed, so the throughput on the page is
      // measured rather than assumed. One untimed pass first, so the number
      // does not read the cost of a cold code path.
      ignore(
        @tbb.parallel_reduce(
          0,
          1024,
          0,
          grain=256,
          fn(lo, hi, acc) {
            let mut s = acc
            let mut k = lo
            while k < hi {
              s = s + k % 7
              k = k + 1
            }
            s
          },
          fn(a, b) { a + b },
        ),
      )
      let items = 262144
      // Three passes, keeping the shortest: a single pass measures the browser
      // collecting garbage as much as the reduction.
      let mut micros : Int64 = -1
      let mut total = 0
      let mut pass = 0
      while pass < 3 {
        let started = @bench.monotonic_clock_start()
        total = @tbb.parallel_reduce(
          0,
          items,
          0,
          grain=1024,
          fn(lo, hi, acc) {
            let mut s = acc
            let mut k = lo
            while k < hi {
              s = s + k % 7
              k = k + 1
            }
            s
          },
          fn(a, b) { a + b },
        )
        let spent = @bench.monotonic_clock_end(started).to_int64()
        if micros < 0 || spent < micros {
          micros = spent
        }
        pass = pass + 1
      }
      let per_ms = if micros > 0 {
        items.to_double() * 1000.0 / micros.to_double()
      } else {
        0.0
      }

      // The bowl fills to what the pool can hold and never past it: the reading
      // saturates instead of spilling.
      let capacity = safe_workers * 12
      let raw = pushed.to_double() / capacity.to_double() * 74.0 + 24.0
      let fill_pct = if raw > 99.0 { 99.0 } else { raw.round() }

      // Each cup is a worker's share of one queue's worth of tasks. A pool that
      // balances leaves every cup at the same height, and an idle worker's cup
      // shows it.
      let cup_capacity = 24
      let fills : Array[Json] = []
      let mut wi = 0
      while wi < safe_workers {
        let level = loads[wi].to_double() / cup_capacity.to_double() * 88.0 +
          6.0
        fills.push(
          Json::number(if level > 99.0 { 99.0 } else { level.round() }),
        )
        wi = wi + 1
      }

      let lv_strs : Array[String] = []
      let mut li = 0
      while li < levels.length() {
        lv_strs.push("L\{li}  " + levels[li].join("  "))
        li = li + 1
      }

      (
        Json::object({
          "ok": Json::boolean(true),
          "nodeCount": Json::number(total_nodes.to_double()),
          "levelCount": Json::number(levels.length().to_double()),
          "tasks": Json::number(pushed.to_double()),
          "stolen": Json::number(stolen.to_double()),
          "loads": Json::array(loads.map(fn(n) { Json::number(n.to_double()) })),
          "fills": Json::array(fills),
          "fillPct": Json::number(fill_pct),
          "kernelItems": Json::number(items.to_double()),
          "checksum": Json::number(total.to_double()),
          "micros": Json::number(micros.to_double()),
          "elemsPerMs": Json::number(per_ms.round()),
          "levelsText": Json::string(lv_strs.join("\n")),
          "topoPreview": Json::string(topo.join(" → ")),
        }) : Json).stringify()
    }
  }
}
