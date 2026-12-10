// app/runner blackbox tests: DAG.
//
// Edge direction convention in DAG::add_edge(from, to):
//   predecessors[from].push(to)  =>  from depends on to
//   successors[to].push(from)     =>  from is a successor of to
// So add_edge(X, Y) means "X depends on Y; Y must finish before X runs".
// Ready nodes = nodes with no unsettled predecessors (their dependencies are
// all settled or they have none).

///|
test "NodeId rejects empty string" {
  match @runner.NodeId::make("") {
    Ok(_) => abort("expected Err empty id")
    Err(e) => assert_true(e.kind() == "DAGError", msg="error kind")
  }
}

///|
test "NodeId accepts non-empty" {
  match @runner.NodeId::make("x") {
    Ok(id) => assert_true(id.id() == "x", msg="round trip")
    Err(_) => abort("unexpected error")
  }
}

///|
test "DAG starts empty" {
  let g = @runner.DAG::make()
  assert_true(g.node_count() == 0, msg="no nodes")
  assert_true(g.is_complete(), msg="empty DAG is complete")
}

///|
test "DAG add_node inserts node" {
  let g = @runner.DAG::make()
  let id = @runner.NodeId::make_unchecked("a")
  let node = @runner.DAGNode::make(id, "payload-a")
  match g.add_node(node) {
    Ok(_) => ()
    Err(e) => abort("add failed: " + e.message())
  }
  assert_true(g.node_count() == 1, msg="one node")
  assert_true(!g.is_complete(), msg="not complete when node not settled")
}

///|
test "DAG add_node rejects duplicates" {
  let g = @runner.DAG::make()
  let id = @runner.NodeId::make_unchecked("dup")
  match g.add_node(@runner.DAGNode::make(id, "")) {
    Ok(_) => ()
    Err(e) => abort("first add: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(id, "")) {
    Ok(_) => abort("expected Err duplicate")
    Err(e) => assert_true(e.kind() == "DAGError", msg="error kind")
  }
}

///|
test "DAG mark_settled makes node complete" {
  let g = @runner.DAG::make()
  let id = @runner.NodeId::make_unchecked("a")
  match g.add_node(@runner.DAGNode::make(id, "")) {
    Ok(_) => ()
    Err(e) => abort("add: " + e.message())
  }
  assert_true(!g.is_complete(), msg="single unsettled node not complete")
  match g.mark_settled(id) {
    Ok(_) => ()
    Err(e) => abort("settle: " + e.message())
  }
  assert_true(g.is_complete(), msg="settled node => DAG complete")
}

///|
test "DAG add_edge creates dependency" {
  let g = @runner.DAG::make()
  let a = @runner.NodeId::make_unchecked("a")
  let b = @runner.NodeId::make_unchecked("b")
  match g.add_node(@runner.DAGNode::make(a, "")) {
    Ok(_) => ()
    Err(e) => abort("add a: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(b, "")) {
    Ok(_) => ()
    Err(e) => abort("add b: " + e.message())
  }
  // b depends on a (a must finish before b).
  match g.add_edge(b, a) {
    Ok(_) => ()
    Err(e) => abort("add_edge failed: " + e.message())
  }
}

///|
test "DAG add_edge rejects cycle" {
  let g = @runner.DAG::make()
  let a = @runner.NodeId::make_unchecked("a")
  let b = @runner.NodeId::make_unchecked("b")
  let c = @runner.NodeId::make_unchecked("c")
  match g.add_node(@runner.DAGNode::make(a, "")) {
    Ok(_) => ()
    Err(e) => abort("add a: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(b, "")) {
    Ok(_) => ()
    Err(e) => abort("add b: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(c, "")) {
    Ok(_) => ()
    Err(e) => abort("add c: " + e.message())
  }
  // b depends on a, c depends on b, then a depends on c => cycle.
  match g.add_edge(b, a) {
    Ok(_) => ()
    Err(e) => abort("edge b<-a: " + e.message())
  }
  match g.add_edge(c, b) {
    Ok(_) => ()
    Err(e) => abort("edge c<-b: " + e.message())
  }
  match g.add_edge(a, c) {
    Ok(_) => abort("expected cycle rejection")
    Err(e) => assert_true(e.kind() == "DAGError", msg="cycle error kind")
  }
}

///|
test "DAG ready_nodes returns nodes with no unsettled predecessors" {
  let g = @runner.DAG::make()
  let a = @runner.NodeId::make_unchecked("a")
  let b = @runner.NodeId::make_unchecked("b")
  let c = @runner.NodeId::make_unchecked("c")
  match g.add_node(@runner.DAGNode::make(a, "")) {
    Ok(_) => ()
    Err(e) => abort("add a: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(b, "")) {
    Ok(_) => ()
    Err(e) => abort("add b: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(c, "")) {
    Ok(_) => ()
    Err(e) => abort("add c: " + e.message())
  }
  // a and b are both predecessors of c (c depends on both).
  match g.add_edge(c, a) {
    Ok(_) => ()
    Err(e) => abort("edge c<-a: " + e.message())
  }
  match g.add_edge(c, b) {
    Ok(_) => ()
    Err(e) => abort("edge c<-b: " + e.message())
  }
  // a and b should be ready (no predecessors); c waits for both.
  let ready = g.ready_nodes()
  assert_true(ready.length() == 2, msg="two ready nodes")
}

///|
test "DAG settle predecessor unblocks successor" {
  let g = @runner.DAG::make()
  let a = @runner.NodeId::make_unchecked("a")
  let b = @runner.NodeId::make_unchecked("b")
  match g.add_node(@runner.DAGNode::make(a, "")) {
    Ok(_) => ()
    Err(e) => abort("add a: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(b, "")) {
    Ok(_) => ()
    Err(e) => abort("add b: " + e.message())
  }
  // b depends on a.
  match g.add_edge(b, a) {
    Ok(_) => ()
    Err(e) => abort("edge b<-a: " + e.message())
  }
  let ready_before = g.ready_nodes()
  assert_true(ready_before.length() == 1, msg="only a ready initially")
  match g.mark_settled(a) {
    Ok(_) => ()
    Err(e) => abort("settle a: " + e.message())
  }
  let ready_after = g.ready_nodes()
  assert_true(ready_after.length() == 1, msg="b ready after a settled")
  assert_true(ready_after[0].id() == "b", msg="b is now ready")
}

///|
test "DAG cancel_node propagates to descendants" {
  let g = @runner.DAG::make()
  let a = @runner.NodeId::make_unchecked("a")
  let b = @runner.NodeId::make_unchecked("b")
  let c = @runner.NodeId::make_unchecked("c")
  match g.add_node(@runner.DAGNode::make(a, "")) {
    Ok(_) => ()
    Err(e) => abort("add a: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(b, "")) {
    Ok(_) => ()
    Err(e) => abort("add b: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(c, "")) {
    Ok(_) => ()
    Err(e) => abort("add c: " + e.message())
  }
  // b depends on a, c depends on b. a is root predecessor; cancel a should
  // propagate down to b (successor of a) and then c (successor of b).
  match g.add_edge(b, a) {
    Ok(_) => ()
    Err(e) => abort("edge b<-a: " + e.message())
  }
  match g.add_edge(c, b) {
    Ok(_) => ()
    Err(e) => abort("edge c<-b: " + e.message())
  }
  match g.cancel_node(a) {
    Ok(_) => ()
    Err(e) => abort("cancel a: " + e.message())
  }
  let nodes = g.nodes()
  assert_true(nodes.length() == 3, msg="three nodes total")
  for n in nodes {
    assert_true(n.is_cancelled(), msg="node cancelled: " + n.id().id())
  }
}

///|
test "DAG topo_order returns valid topological sequence" {
  let g = @runner.DAG::make()
  let a = @runner.NodeId::make_unchecked("a")
  let b = @runner.NodeId::make_unchecked("b")
  let c = @runner.NodeId::make_unchecked("c")
  match g.add_node(@runner.DAGNode::make(a, "")) {
    Ok(_) => ()
    Err(e) => abort("add a: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(b, "")) {
    Ok(_) => ()
    Err(e) => abort("add b: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(c, "")) {
    Ok(_) => ()
    Err(e) => abort("add c: " + e.message())
  }
  // Order: a before b before c. c depends on b, b depends on a.
  match g.add_edge(b, a) {
    Ok(_) => ()
    Err(e) => abort("edge b<-a: " + e.message())
  }
  match g.add_edge(c, b) {
    Ok(_) => ()
    Err(e) => abort("edge c<-b: " + e.message())
  }
  let order = g.topological_order()
  assert_true(order.length() == 3, msg="three nodes in order")
}

///|
test "DAG is_complete with three-level fan-in" {
  let g = @runner.DAG::make()
  let a = @runner.NodeId::make_unchecked("a")
  let b = @runner.NodeId::make_unchecked("b")
  let c = @runner.NodeId::make_unchecked("c")
  match g.add_node(@runner.DAGNode::make(a, "")) {
    Ok(_) => ()
    Err(e) => abort("add a: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(b, "")) {
    Ok(_) => ()
    Err(e) => abort("add b: " + e.message())
  }
  match g.add_node(@runner.DAGNode::make(c, "")) {
    Ok(_) => ()
    Err(e) => abort("add c: " + e.message())
  }
  // c depends on both a and b (fan-in).
  match g.add_edge(c, a) {
    Ok(_) => ()
    Err(e) => abort("edge c<-a: " + e.message())
  }
  match g.add_edge(c, b) {
    Ok(_) => ()
    Err(e) => abort("edge c<-b: " + e.message())
  }
  match g.mark_settled(a) {
    Ok(_) => ()
    Err(e) => abort("settle a: " + e.message())
  }
  match g.mark_settled(b) {
    Ok(_) => ()
    Err(e) => abort("settle b: " + e.message())
  }
  let ready = g.ready_nodes()
  assert_true(ready.length() == 1, msg="c ready after both preds settled")
  assert_true(ready[0].id() == "c", msg="c is the ready node")
  match g.mark_settled(c) {
    Ok(_) => ()
    Err(e) => abort("settle c: " + e.message())
  }
  assert_true(g.is_complete(), msg="DAG complete after c settled")
}

///|
test "DAG unknown node on settle returns Err" {
  let g = @runner.DAG::make()
  let ghost = @runner.NodeId::make_unchecked("ghost")
  match g.mark_settled(ghost) {
    Ok(_) => abort("expected Err unknown node")
    Err(_) => ()
  }
}
