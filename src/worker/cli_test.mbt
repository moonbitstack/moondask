// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "parse_worker_args applies defaults and Preset < Config < Env < Cli precedence" {
  guard @worker.parse_worker_args([]) is Run(def) else { fail("expected Run") }
  assert_eq(def, {
    mode: Stdio,
    name: "worker",
    concurrency: 1,
    heartbeat_ms: 5000,
  })

  let config : Map[String, String] = Map([
    ("mode", "tcp"),
    ("host", "0.0.0.0"),
    ("port", "9401"),
    ("concurrency", "4"),
  ])
  let env : Map[String, String] = Map([
    ("MOONDASK_PORT", "9402"),
    ("MOONDASK_WORKER_NAME", "env-worker"),
  ])
  guard @worker.parse_worker_args(["--port", "9500"], env~, config~) is Run(cfg) else {
    fail("expected Run")
  }
  assert_eq(cfg, {
    mode: Tcp(host="0.0.0.0", port=9500),
    name: "env-worker",
    concurrency: 4,
    heartbeat_ms: 5000,
  })
}

///|
test "parse_worker_args handles Help, Version, completions, and rejects invalid inputs" {
  guard @worker.parse_worker_args(["--help"]) is Help(h) else {
    fail("expected Help")
  }
  assert_true(h.contains("moondask-worker"))
  guard @worker.parse_worker_args(["--version"]) is Version(v) else {
    fail("expected Version")
  }
  assert_true(v.contains("0.1.1"))
  assert_true(
    @worker.worker_completions(@mooncli.Shell::Bash).contains("moondask-worker"),
  )

  let bad_mode = Some(@worker.parse_worker_args(["--mode", "udp"])) catch {
    _ => None
  }
  assert_true(bad_mode is None)

  let bad_port = Some(@worker.parse_worker_args(["--port", "70000"])) catch {
    _ => None
  }
  assert_true(bad_port is None)

  let bad_conc = Some(@worker.parse_worker_args(["--concurrency", "0"])) catch {
    _ => None
  }
  assert_true(bad_conc is None)
}
