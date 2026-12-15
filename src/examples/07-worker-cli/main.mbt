// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn main {
  try {
    let spec = @worker.worker_cli_spec()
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
    let outcome = @worker.parse_worker_args(["--port", "9500"], env~, config~)
    match outcome {
      Run(cfg) => {
        let mode_str = match cfg.mode {
          Stdio => "stdio"
          Tcp(host~, port~) => "tcp://\{host}:\{port}"
        }
        println(
          "worker_cli_spec: \{spec.name} name=\{cfg.name} concurrency=\{cfg.concurrency} mode=\{mode_str}",
        )
      }
      Help(_) | Version(_) => println("help or version")
    }
    let bash = @worker.worker_completions(@mooncli.Shell::Bash)
    println("bash completions: \{bash.length()} chars")
  } catch {
    _ => println("error: cli refused")
  }
}
