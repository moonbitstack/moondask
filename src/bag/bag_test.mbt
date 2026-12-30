// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
async test "bag 16-partition frequencies match reference dict" {
  let words : Array[String] = []
  let vocab = ["alpha", "beta", "gamma", "delta", "epsilon"]
  for i in 0..<160 {
    words.push(vocab[i % vocab.length()])
  }
  let bag = @bag.DaskBag::from_array(words, partition_size=10)
  inspect(bag.num_partitions(), content="16")
  inspect(bag.len(), content="160")
  let exec = @local.Local::new(concurrency=4)
  let freq = bag.frequencies(exec)
  for w in vocab {
    inspect(freq.get(w).unwrap_or(0), content="32")
  }
  let uniq = bag.distinct().collect()
  inspect(uniq.length(), content="5")
}

///|
async test "delayed pure map zip flat_map compute" {
  let exec = @local.Local::new(concurrency=2)
  let a = @moondask.DaskDelayed::pure(10L)
  let b = @moondask.DaskDelayed::pure(25L)
  let c = a.map(fn(x) { x * 2L }).zip(b, fn(x, y) { x + y })
  let res = c.compute(exec)
  inspect(res, content="45")
  let d = a.flat_map(fn(x) raise { @moondask.DaskDelayed::pure(x + 7L) })
  inspect(d.compute(exec), content="17")
}
