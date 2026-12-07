///|
test "cluster stats starts empty" {
  let stats = @cluster.ClusterStats::empty()
  inspect(stats.dispatches, content="0")
  inspect(stats.steals, content="0")
  inspect(stats.retries, content="0")
}
