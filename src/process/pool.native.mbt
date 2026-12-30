///|
using @moondask {
  type Cancel,
  type Graph,
  type Outcome,
  type Refused,
  type Reply,
  type Request,
  type Task,
  trait Executor,
}

///|
/// Runs a graph across a pool of worker programs, one process per worker.
///
/// Only named tasks travel: a request carries the task's name, its arguments and
/// the values of its dependencies, all as JSON, and a reply carries the value or
/// the reason it raised. A node whose body is a closure cannot be sent, so a
/// graph holding one is refused before anything starts.
pub struct Process {
  worker : Array[String]
  workers : Int32
  retries : Int32
  timeout : Int32
}

///|
/// `worker` is the command that starts one worker, as the shell would see it.
/// `retries` is how many times one task may be put back after a worker died.
/// `timeout` is per-request deadline in milliseconds (`0` means no limit).
pub fn Process::new(
  worker~ : Array[String],
  workers~ : Int32 = 1,
  retries~ : Int32 = 2,
  timeout~ : Int32 = 0,
) -> Process {
  if worker.is_empty() {
    abort("a worker command is required")
  }
  {
    worker,
    workers: if workers < 1 {
      1
    } else {
      workers
    },
    retries: if retries < 0 {
      0
    } else {
      retries
    },
    timeout: if timeout < 0 {
      0
    } else {
      timeout
    },
  }
}

///|
/// How many workers run at once.
pub fn Process::workers(self : Process) -> Int32 {
  self.workers
}

///|
/// The command one worker is started with.
pub fn Process::worker(self : Process) -> Array[String] {
  self.worker.copy()
}

///|
/// Whether the bodies of a graph can leave this process.
pub fn Process::accepts(self : Process, graph : Graph) -> Bool {
  let _ = self
  for key in graph.keys() {
    if !@moondask.portable(graph.get(key).unwrap().body) {
      return false
    }
  }
  true
}

///|
pub impl Executor for Process with fn label(_self) {
  "process"
}

///|
pub extend Process with Executor::{label, run, map, gather}

///|
pub impl Executor for Process with fn run(self, graph, cancel?) -> Outcome raise {
  let cancel = cancel.unwrap_or(Cancel::new())
  for key in graph.keys() {
    if !@moondask.portable(graph.get(key).unwrap().body) {
      raise Refused::NotPortable(key~)
    }
  }
  let started = @bench.monotonic_clock_start()
  let board = Board::new(graph)
  let queue = @aqueue.Queue::Queue(kind=@aqueue.Unbounded)
  let grouped = Ok(
    @async.with_task_group(group => {
      for _ in 0..<self.workers {
        group.spawn_bg(async fn() { self.slot(group, board, queue, cancel) })
      }
      board.seed(queue)
    }),
  ) catch {
    error => Err(error)
  }
  let outcome = board.to_outcome()
  outcome.elapsed_us = @bench.monotonic_clock_end(started).to_int64()
  match (grouped, board.fatal) {
    (Err(error), _) => raise Refused::Unknown(name=@moondask.describe(error))
    (_, Some(reason)) => raise Refused::Unknown(name=reason)
    (_, None) => outcome
  }
}

///|
/// A worker process and the two pipes it is spoken to through.
priv struct Worker {
  process : @subprocess.Process
  incoming : @subprocess.ReadFromProcess
  outgoing : @subprocess.WriteToProcess
}

///|
/// What came back for a request.
priv enum Incoming {
  Line(String)
  Ended
  Late
}

///|
/// Start one worker and wire its two pipes.
async fn Process::start(
  self : Process,
  group : @async.TaskGroup[Unit],
) -> Result[Worker, String] {
  let (incoming, child_stdout) = @subprocess.read_from_process()
  let (child_stdin, outgoing) = @subprocess.write_to_process()
  let command = self.worker[0]
  let args = self.worker[1:].to_owned()
  let process = Ok(
    @subprocess.spawn(
      group,
      command,
      args,
      stdin=child_stdin,
      stdout=child_stdout,
      stderr=@stdio.stderr,
    ),
  ) catch {
    error => Err(@moondask.describe(error))
  }
  match process {
    Ok(process) => Ok({ process, incoming, outgoing, })
    Err(reason) => {
      incoming.close()
      outgoing.close()
      Err(reason)
    }
  }
}

///|
/// Close input first so a well-behaved worker exits cleanly, then cancel and
/// close the response pipe.
fn Worker::stop(self : Worker) -> Unit {
  self.outgoing.close()
  self.process.cancel()
  self.incoming.close()
}

///|
/// One line from a worker, or the news that it will not come.
async fn Worker::next(self : Worker, timeout : Int32) -> Incoming {
  if timeout <= 0 {
    return next_blocking(self)
  } else {
    next_timed(self, timeout)
  }
}

///|
async fn next_blocking(worker : Worker) -> Incoming {
  match read_line(worker) {
    Some(text) => Line(text)
    None => Ended
  }
}

///|
async fn next_timed(worker : Worker, timeout : Int32) -> Incoming {
  let line : String?? = @async.with_timeout_opt(timeout, async fn() -> String? {
    read_line(worker)
  })
  match line {
    Some(Some(text)) => Line(text)
    Some(None) => Ended
    None => Late
  }
}

///|
async fn read_line(worker : Worker) -> String? {
  worker.incoming.read_until("\n")
}

///|
/// One worker's place in the run: take a task, hand it to this worker, record
/// what comes back, and do it again until the queue is empty and shut.
async fn Process::slot(
  self : Process,
  group : @async.TaskGroup[Unit],
  board : Board,
  queue : @aqueue.Queue[Task],
  cancel : Cancel,
) -> Unit {
  let mut live : Worker? = None
  for ;; {
    if cancel.is_stopped() && !board.cancelled {
      board.cancelled = true
      board.close(queue)
    }
    let task = queue.get() catch { _ => break }
    let worker = match live {
      Some(worker) => worker
      None =>
        match self.start(group) {
          Ok(worker) => {
            live = Some(worker)
            worker
          }
          Err(reason) => {
            board.fatal = Some(reason)
            board.close(queue)
            break
          }
        }
    }
    let started = @bench.monotonic_clock_start()
    let attempt = board.attempts.get(task.key).unwrap_or(0)
    let id = board.take_id()
    let request = Ok(Request::of(id, attempt + 1, task, board.results)) catch {
      error => Err(@moondask.describe(error))
    }
    match request {
      Err(reason) => {
        board.resolve(queue, task.key, Err(reason), 0)
        continue
      }
      Ok(request) => {
        let sent = try {
          worker.outgoing.write(@moondask.encode(request.to_json()) + "\n")
          true
        } catch {
          _ => false
        }
        let incoming = if sent { worker.next(self.timeout) } else { Ended }
        let micros = @bench.monotonic_clock_end(started).to_int64()
        match incoming {
          Line(text) =>
            match read_reply(text) {
              Ok(reply) => board.resolve(queue, task.key, reply.outcome, micros)
              Err(reason) => board.resolve(queue, task.key, Err(reason), micros)
            }
          Ended | Late => {
            worker.stop()
            live = None
            let attempt = board.attempts.get(task.key).unwrap_or(0) + 1
            board.attempts[task.key] = attempt
            if attempt > self.retries {
              let reason = if incoming is Late {
                "the worker did not answer within \{self.timeout} ms"
              } else {
                "the worker exited while running this task"
              }
              board.resolve(queue, task.key, Err(reason), micros)
            } else {
              board.put(queue, task)
            }
          }
        }
      }
    }
  }
  match live {
    Some(worker) => worker.stop()
    None => ()
  }
}

///|
fn read_reply(text : String) -> Result[Reply, String] {
  Ok(Reply::from_json(@moondask.decode(text))) catch {
    error => Err(@moondask.describe(error))
  }
}
