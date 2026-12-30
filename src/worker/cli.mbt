// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Transport mode for a `moondask` worker process.
#derive(Eq, Debug)
pub(all) enum WorkerMode {
  Stdio
  Tcp(host~ : String, port~ : Int32)
}

///|
/// Resolved worker runtime configuration from `Preset < Config < Env < Cli`.
#derive(Eq, Debug)
pub(all) struct WorkerConfig {
  mode : WorkerMode
  name : String
  concurrency : Int32
  heartbeat_ms : Int32
}

///|
/// Outcome of parsing worker CLI arguments with `mooncli`.
#derive(Eq, Debug)
pub(all) enum WorkerCliOutcome {
  Run(WorkerConfig)
  Help(String)
  Version(String)
}

///|
/// Declarative `mooncli` specification for the `moondask` worker binary.
pub fn worker_cli_spec(version~ : String = "0.1.1") -> @mooncli.Spec {
  @mooncli.Spec::of(
    "moondask-worker",
    version~,
    about="Run a moondask kernel worker over stdio or TCP.",
    options=[
      @mooncli.OptSpec::of(
        "mode",
        short='m',
        long="mode",
        about="worker transport: stdio or tcp",
        env="MOONDASK_MODE",
        config_key="mode",
        default_val="stdio",
      ),
      @mooncli.OptSpec::of(
        "host",
        short='h',
        long="host",
        about="bind host for tcp mode",
        env="MOONDASK_HOST",
        config_key="host",
        default_val="127.0.0.1",
      ),
      @mooncli.OptSpec::of(
        "port",
        short='p',
        long="port",
        about="bind port for tcp mode (1..65535)",
        env="MOONDASK_PORT",
        config_key="port",
        default_val="9400",
      ),
      @mooncli.OptSpec::of(
        "name",
        short='n',
        long="name",
        about="logical worker identifier",
        env="MOONDASK_WORKER_NAME",
        config_key="name",
        default_val="worker",
      ),
      @mooncli.OptSpec::of(
        "concurrency",
        short='c',
        long="concurrency",
        about="maximum concurrent tasks (>= 1)",
        env="MOONDASK_CONCURRENCY",
        config_key="concurrency",
        default_val="1",
      ),
      @mooncli.OptSpec::of(
        "heartbeat-ms",
        long="heartbeat-ms",
        about="cluster heartbeat interval in milliseconds (>= 100)",
        env="MOONDASK_HEARTBEAT_MS",
        config_key="heartbeat-ms",
        default_val="5000",
      ),
    ],
  )
}

///|
/// Parse worker CLI arguments with layered `Preset < Config < Env < Cli` overrides.
pub fn parse_worker_args(
  argv : ArrayView[String],
  env~ : Map[String, String] = Map([]),
  config~ : Map[String, String] = Map([]),
) -> WorkerCliOutcome raise @mooncli.Refused {
  match worker_cli_spec().parse(argv, env~, config~) {
    Help(text) => Help(text)
    Complete(candidates) =>
      Help(candidates.map(fn(c) { c.value }).join("\n"))
    Version(text) => Version(text)
    Run(resolved) => {
      let mode_str = resolved.require_string("mode")
      let host = resolved.require_string("host")
      let port = resolved.get_int("port").unwrap_or(9400)
      if port < 1 || port > 65535 {
        raise @mooncli.Refused::InvalidValue(
          key="port",
          expected="1..65535",
          got=port.to_string(),
        )
      }
      let mode = match mode_str {
        "stdio" => WorkerMode::Stdio
        "tcp" => WorkerMode::Tcp(host~, port~)
        other =>
          raise @mooncli.Refused::InvalidValue(
            key="mode",
            expected="stdio or tcp",
            got=other,
          )
      }
      let concurrency = resolved.get_int("concurrency").unwrap_or(1)
      if concurrency < 1 {
        raise @mooncli.Refused::InvalidValue(
          key="concurrency",
          expected=">= 1",
          got=concurrency.to_string(),
        )
      }
      let heartbeat_ms = resolved.get_int("heartbeat-ms").unwrap_or(5000)
      if heartbeat_ms < 100 {
        raise @mooncli.Refused::InvalidValue(
          key="heartbeat-ms",
          expected=">= 100",
          got=heartbeat_ms.to_string(),
        )
      }
      let name = resolved.require_string("name")
      Run({ mode, name, concurrency, heartbeat_ms, })
    }
  }
}

///|
/// Generate shell completions for `moondask-worker`.
pub fn worker_completions(shell : @mooncli.Shell) -> String {
  @mooncli.complete(worker_cli_spec(), shell)
}
