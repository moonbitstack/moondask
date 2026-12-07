///|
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
    Err(f) => {
      let j : Json = {
        "ok": Json::boolean(false),
        "error": Json::string(f.message()),
      }
      j.stringify()
    }
    Ok((total_nodes, levels, topo)) => {
      // Simulate work-stealing deque theft & parallel_reduce checksum
      let dq : @tbb.Deque[Int32] = @tbb.Deque::new()
      let mut t = 0
      while t < safe_chunks {
        dq.push_bottom(t + 1)
        t = t + 1
      }
      let mut stolen = 0
      let mut w = 1
      while w < safe_workers {
        match dq.steal_top() {
          Some(_) => stolen = stolen + 1
          None => ()
        }
        w = w + 1
      }

      let sum = @tbb.parallel_reduce(
        0,
        safe_chunks * 100,
        0,
        grain=64,
        fn(lo, hi, acc) {
          let mut s = acc
          let mut k = lo
          while k < hi {
            s = s + 1
            k = k + 1
          }
          s
        },
        fn(a, b) { a + b },
      )

      // Meniscus saturation: rises smoothly toward 98% without ever spilling (>100%)
      let ratio = safe_chunks.to_double() / (safe_workers.to_double() * 2.5)
      let fill_pct = if ratio > 0.98 {
        98.0
      } else if ratio < 0.28 {
        28.0
      } else {
        (ratio * 100.0).round()
      }

      let lv_strs : Array[String] = []
      let mut li = 0
      while li < levels.length() {
        lv_strs.push("L\{li}: [" + levels[li].join(", ") + "]")
        li = li + 1
      }

      let j : Json = {
        "ok": Json::boolean(true),
        "nodeCount": Json::number(total_nodes.to_double()),
        "levelCount": Json::number(levels.length().to_double()),
        "stolenCount": Json::number(stolen.to_double()),
        "kernelItems": Json::number(sum.to_double()),
        "meniscusPct": Json::number(fill_pct),
        "levelsText": Json::string(lv_strs.join("\n")),
        "topoPreview": Json::string(topo.join(" → ")),
      }
      j.stringify()
    }
  }
}
