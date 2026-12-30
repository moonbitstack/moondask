// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Single timed execution event emitted by a DAG scheduler, worker, or spill
/// operation.
#derive(Eq, Debug)
pub(all) struct TraceSpan {
  key : String
  phase : String
  start_us : Int64
  dur_us : Int64
  worker : String
  mem_bytes : Int64
}

///|
/// Open telemetry hook enabling zero-bloat integration with external tracers
/// (e.g. `moontel` / `moonlens`) without pulling OTel dependencies into
/// `moondask`.
pub(open) trait TraceSink {
  fn record_span(Self, span : TraceSpan) -> Unit
}

///|
/// Deterministic DAG profiler collecting execution spans, identifying the
/// critical-path bottleneck, and exporting Chrome Trace JSON / folded-stack
/// flamegraph text.
pub struct DagProfiler {
  events : Array[TraceSpan]
}

///|
pub fn DagProfiler::new() -> DagProfiler {
  { events: [], }
}

///|
pub impl TraceSink for DagProfiler with fn record_span(self, span : TraceSpan) {
  self.events.push(span)
}

///|
pub fn DagProfiler::record(
  self : DagProfiler,
  key : String,
  phase : String,
  start_us : Int64,
  dur_us : Int64,
  worker~ : String = "local-0",
  mem_bytes~ : Int64 = 0L,
) -> Unit {
  self.events.push({ key, phase, start_us, dur_us, worker, mem_bytes, })
}

///|
/// Ingest per-task timings from a completed `@moondask.Outcome`.
pub fn DagProfiler::record_outcome(
  self : DagProfiler,
  outcome : @moondask.Outcome,
  worker~ : String = "local-0",
) -> Unit {
  let mut cursor = 0L
  for key in outcome.keys() {
    let dur = outcome.timing_us(key).unwrap_or(0L)
    self.record(key, "compute", cursor, dur, worker~)
    cursor = cursor + dur
  }
}

///|
pub fn DagProfiler::spans(self : DagProfiler) -> Array[TraceSpan] {
  self.events.copy()
}

///|
/// Sum of all recorded span durations in microseconds.
pub fn DagProfiler::total_us(self : DagProfiler) -> Int64 {
  let mut total = 0L
  for sp in self.events {
    total = total + sp.dur_us
  }
  total
}

///|
/// Key of the single longest-duration span (primary bottleneck), if any.
pub fn DagProfiler::critical_path_key(self : DagProfiler) -> String? {
  if self.events.is_empty() {
    return None
  }
  let mut best = self.events[0]
  for i in 1..<self.events.length() {
    if self.events[i].dur_us > best.dur_us {
      best = self.events[i]
    }
  }
  Some(best.key)
}

///|
/// Export recorded spans as a Chrome Trace Event JSON string suitable for
/// Perfetto / Chrome tracing / `moonlens`.
pub fn DagProfiler::export_chrome_trace(self : DagProfiler) -> String {
  let arr : Array[Json] = []
  for sp in self.events {
    arr.push(
      Json::object({
        "name": Json::string(sp.key),
        "cat": Json::string(sp.phase),
        "ph": Json::string("X"),
        "ts": Json::number(sp.start_us.to_double()),
        "dur": Json::number(sp.dur_us.to_double()),
        "pid": Json::number(1.0),
        "tid": Json::string(sp.worker),
        "args": Json::object({
          "mem_bytes": Json::number(sp.mem_bytes.to_double()),
        }),
      }),
    )
  }
  @moonjson.dumps(Json::object({ "traceEvents": Json::array(arr) }))
}

///|
/// Export recorded spans as Brendan Gregg folded-stack flamegraph lines:
/// `<worker>;<phase>;<key> <dur_us>`.
pub fn DagProfiler::export_flamegraph_folded(self : DagProfiler) -> String {
  let lines : Array[String] = []
  for sp in self.events {
    lines.push("\{sp.worker};\{sp.phase};\{sp.key} \{sp.dur_us}")
  }
  lines.join("\n")
}
