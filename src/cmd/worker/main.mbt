///|
/// Serve the kernel registry over stdio (or print CLI help/version) using
/// `mooncli` layered configuration.
fn main {
  let args = @env.args()
  let argv = if args.length() > 1 { args[1:] } else { args[0:0] }
  let env = @env.get_env_vars()
  let outcome = @serve.parse_worker_args(argv, env~) catch {
    e => {
      println("moondask-worker: \{e}")
      return
    }
  }
  match outcome {
    Help(text) | Version(text) => println(text)
    Run(_) =>
      @async.run_async_main(async fn() {
        @serve.serve_stdio(@kernels.registry())
      })
  }
}
