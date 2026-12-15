// Blackbox L0 tests for Mermaid subset validation and serialization.

///|
/// Parse a diagram that must be rejected and return the diagnostic.
fn mermaid_error(source : String) -> @document.DocumentError {
  match @document.parse_mermaid(source) {
    Ok(_) => abort("test fixture: expected a mermaid validation error")
    Err(e) => e
  }
}

///|
test "mermaid accepts the five supported diagram kinds" {
  let flowchart = match
    @document.parse_mermaid("flowchart TD\n  A[Start] --> B[End]") {
    Ok(d) => d
    Err(e) => abort("test fixture: legal flowchart rejected: " + e.message())
  }
  assert_true(
    flowchart.kind() == @document.MermaidKind::Flowchart,
    msg="flowchart",
  )
  let sequence = match
    @document.parse_mermaid("sequenceDiagram\n  participant A\n  A->>B: hello") {
    Ok(d) => d
    Err(e) => abort("test fixture: legal sequence rejected: " + e.message())
  }
  assert_true(
    sequence.kind() == @document.MermaidKind::Sequence,
    msg="sequence",
  )
  let class_diagram = match
    @document.parse_mermaid("classDiagram\n  class Animal\n  Animal <|-- Dog") {
    Ok(d) => d
    Err(e) =>
      abort("test fixture: legal class diagram rejected: " + e.message())
  }
  assert_true(
    class_diagram.kind() == @document.MermaidKind::Class,
    msg="class diagram",
  )
  let state = match @document.parse_mermaid("stateDiagram\n  [*] --> Still") {
    Ok(d) => d
    Err(e) =>
      abort("test fixture: legal state diagram rejected: " + e.message())
  }
  assert_true(state.kind() == @document.MermaidKind::State, msg="state diagram")
  let er = match
    @document.parse_mermaid("erDiagram\n  CUSTOMER ||--o{ ORDER : places") {
    Ok(d) => d
    Err(e) => abort("test fixture: legal er diagram rejected: " + e.message())
  }
  assert_true(er.kind() == @document.MermaidKind::Er, msg="er diagram")
}

///|
test "mermaid kind has canonical header keywords" {
  assert_true(
    @document.MermaidKind::Flowchart.to_string() == "flowchart",
    msg="flowchart",
  )
  assert_true(
    @document.MermaidKind::Sequence.to_string() == "sequenceDiagram",
    msg="sequenceDiagram",
  )
  assert_true(
    @document.MermaidKind::Class.to_string() == "classDiagram",
    msg="classDiagram",
  )
  assert_true(
    @document.MermaidKind::State.to_string() == "stateDiagram",
    msg="stateDiagram",
  )
  assert_true(
    @document.MermaidKind::Er.to_string() == "erDiagram",
    msg="erDiagram",
  )
}

///|
test "mermaid rejects unsupported diagram kinds" {
  let graph = mermaid_error("graph TD\n  A --> B")
  assert_true(graph.message().contains("not supported"), msg=graph.message())
  let state_v2 = mermaid_error("stateDiagram-v2\n  [*] --> A")
  assert_true(
    state_v2.message().contains("not supported"),
    msg=state_v2.message(),
  )
}

///|
test "mermaid rejects click directives, callbacks and href tokens" {
  let click = mermaid_error("flowchart TD\n  A --> B\n  click A callback")
  assert_true(click.message().contains("click"), msg=click.message())
  let callback = mermaid_error("sequenceDiagram\n  A->>B: callback()")
  assert_true(callback.message().contains("callback"), msg=callback.message())
  let href = mermaid_error("flowchart TD\n  A --> B\n  href A \"https://e\"")
  assert_true(href.message().contains("href"), msg=href.message())
}

///|
test "mermaid rejects init and other directive blocks" {
  let init = mermaid_error(
    "flowchart TD\n  %%{init: {'securityLevel': 'loose'}}%%\n  A --> B",
  )
  assert_true(init.message().contains("directive"), msg=init.message())
  let wrap = mermaid_error("flowchart TD\n  %%{wrap}%%\n  A --> B")
  assert_true(wrap.message().contains("directive"), msg=wrap.message())
}

///|
test "mermaid rejects javascript and data URIs" {
  let script = mermaid_error(
    "flowchart TD\n  A[go] --> B\n  A-->javascript:alert(1)",
  )
  assert_true(script.message().contains("javascript"), msg=script.message())
  let data = mermaid_error("flowchart TD\n  A --> data:text/html,x")
  assert_true(data.message().contains("data:"), msg=data.message())
}

///|
test "mermaid rejects raw HTML but accepts inheritance arrows" {
  let html = mermaid_error("flowchart TD\n  A[<img src=x>] --> B")
  assert_true(html.message().contains("raw HTML"), msg=html.message())
  let script = mermaid_error("flowchart TD\n  A[<script>] --> B")
  assert_true(script.message().contains("raw HTML"), msg=script.message())
  // `<|--` is Mermaid syntax, not HTML, and must pass.
  match @document.parse_mermaid("classDiagram\n  Animal <|-- Dog") {
    Ok(_) => ()
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "mermaid rejects an empty source" {
  let empty = mermaid_error("")
  assert_true(
    empty.message().contains("must not be empty"),
    msg=empty.message(),
  )
  let blank = mermaid_error("   \n\n  \t\n")
  assert_true(
    blank.message().contains("must not be empty"),
    msg=blank.message(),
  )
}

///|
test "mermaid serialization is deterministic and normalized" {
  let messy = match
    @document.parse_mermaid("  flowchart TD\r\n    A --> B   \r\n\r\n") {
    Ok(d) => d
    Err(e) => abort("test fixture: legal flowchart rejected: " + e.message())
  }
  let clean = match @document.parse_mermaid("flowchart TD\nA --> B\n") {
    Ok(d) => d
    Err(e) => abort("test fixture: legal flowchart rejected: " + e.message())
  }
  assert_true(messy == clean, msg="normalized diagrams must be Eq")
  assert_true(messy.source() == "flowchart TD\nA --> B\n", msg=messy.source())
  assert_true(messy.source() == clean.source(), msg="same serialization")
}

///|
test "mermaid fenced output is exactly one mermaid code block" {
  let diagram = match @document.parse_mermaid("flowchart LR\nA --> B") {
    Ok(d) => d
    Err(e) => abort("test fixture: legal flowchart rejected: " + e.message())
  }
  let fenced = diagram.render_fenced()
  assert_true(fenced == "```mermaid\nflowchart LR\nA --> B\n```\n", msg=fenced)
  assert_true(fenced.has_prefix("```mermaid\n"), msg="must be a mermaid fence")
}

///|
test "mermaid lines are exposed in canonical order" {
  let diagram = match
    @document.parse_mermaid("flowchart TD\nA --> B\nB --> C") {
    Ok(d) => d
    Err(e) => abort("test fixture: legal flowchart rejected: " + e.message())
  }
  let lines = diagram.lines()
  assert_true(lines.length() == 3, msg="header plus two edges")
  assert_true(lines[0] == "flowchart TD", msg=lines[0])
  assert_true(lines[2] == "B --> C", msg=lines[2])
}

///|
test "validate_markdown_mermaid accepts valid blocks and skips ordinary fences" {
  let markdown = "# 标题\n\n```mermaid\nflowchart TD\n  A --> B\n```\n\n" +
    "```moonbit\nfn f() -> Int { 1 }\n```\n\n" +
    "````markdown\n```mermaid\npie title literal example\n```\n````\n\n" +
    "~~~\n```mermaid\npie\n```\n~~~\n"
  let report = @document.validate_markdown_mermaid(markdown)
  assert_true(report.is_ok(), msg=report.render())
  assert_true(report.errors().length() == 0, msg="no errors")
}

///|
test "validate_markdown_mermaid reports invalid blocks with start line and location" {
  let markdown = "# 标题\n\n```mermaid\npie\n  \"a\": 1\n```\n\n" +
    "```mermaid\nflowchart TD\n  click A callback\n```\n"
  let report = @document.validate_markdown_mermaid(markdown)
  assert_true(!report.is_ok(), msg="invalid blocks must fail")
  assert_true(report.errors().length() == 2, msg=report.render())
  assert_true(
    report.errors()[0].code() == @document.ValidationCode::MermaidInvalid,
    msg="first issue code",
  )
  assert_true(
    report.errors()[0].location() == "mermaid[0]",
    msg="first issue location",
  )
  assert_true(
    report.errors()[0].detail().contains("mermaid block at line 3"),
    msg=report.errors()[0].detail(),
  )
  assert_true(
    report.errors()[1].location() == "mermaid[1]",
    msg="second issue location",
  )
  assert_true(
    report.errors()[1].detail().contains("mermaid block at line 8"),
    msg=report.errors()[1].detail(),
  )
  assert_true(
    @document.validate_markdown_mermaid(markdown) == report,
    msg="deterministic report",
  )
}

///|
test "validate_markdown_mermaid reports an unterminated fence" {
  let markdown = "# 标题\n\n```mermaid\nflowchart TD\n  A --> B\n"
  let report = @document.validate_markdown_mermaid(markdown)
  assert_true(report.errors().length() == 1, msg=report.render())
  assert_true(
    report.errors()[0].code() == @document.ValidationCode::MermaidUnterminated,
    msg="unterminated code",
  )
  assert_true(
    report.errors()[0].location() == "mermaid[0]",
    msg="unterminated location",
  )
  assert_true(
    report.errors()[0].detail().contains("unterminated mermaid block at line 3"),
    msg=report.errors()[0].detail(),
  )
}

///|
test "validate_markdown_mermaid blocks unmatched shorter fences inside a mermaid block" {
  let markdown = "````mermaid\nflowchart TD\n````\n"
  let report = @document.validate_markdown_mermaid(markdown)
  assert_true(report.is_ok(), msg=report.render())
  let wrapped = "````mermaid\nflowchart TD\n  A --> B\n```\n````\n"
  assert_true(
    @document.validate_markdown_mermaid(wrapped).is_ok(),
    msg="shorter fence does not terminate a four-backtick mermaid block",
  )
}
