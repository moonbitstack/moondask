name = "moonbitstack/moondask"

version = "0.2.0"

readme = "README.md"

repository = "https://github.com/moonbitstack/moondask"

license = "Apache-2.0"

keywords = [
  "parallel",
  "parallelism",
  "task graph",
  "dag",
  "executor",
  "scheduler",
  "map reduce",
  "reduction",
  "fork join",
  "worker",
  "workers",
  "multiprocess",
  "multiprocessing",
  "process pool",
  "thread pool",
  "openmp",
  "omp",
  "parallel for",
  "parallel reduce",
  "tbb",
  "affinity",
  "chunked array",
  "monte carlo",
  "cluster",
  "distributed",
  "dask",
  "ray",
  "mpi",
  "nccl",
  "rabenseifner",
  "actor",
  "lineage",
]

description = "Task graphs and the executors that run them: a deterministic local scheduler, worker processes that cross a JSON boundary, and OpenMP-style C kernels behind a thread pool."

source = "src"

import {
  "moonbitlang/async@0.22.11",
  "moonbitstack/moonjson@0.8.0",
  "moonbitstack/moonsd@0.4.0",
  "moonbitstack/moonvec@0.3.0",
  "moonbitstack/moonvar@0.6.0",
  "moonbitstack/moonsync@0.4.0",
  "moonbitstack/moonfory@0.5.0",
  "moonbitstack/mooncli@0.4.0",
  "moonbitstack/moonknob@0.5.0",
  "moonbitstack/moonward@0.5.0",
  "moonbitstack/moonnum@0.7.0",
}
