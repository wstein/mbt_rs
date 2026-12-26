///|
/// Absolute scalar offsets in the original syntax tree. The lossless layer
/// converts to storage offsets only when slicing the physical document.
priv struct ControlIR {
  start : Int32
  stop : Int32
  node : RustControl
}

///|
priv enum RustControl {
  Counted(
    Array[(String, @syntax.Expr)],
    @syntax.Expr?,
    @syntax.Expr,
    (String, @syntax.Expr)?,
    @syntax.Expr?,
  )
  Conditional(@syntax.Expr, @syntax.Expr, @syntax.Expr?)
  Exit
  Next
  Handle(@syntax.Expr, Array[RustArm], SuccessEdge)
  Fail(@syntax.Expr)
  Scope(@syntax.Expr, @syntax.Expr)
  Unsupported(String)
}

///|
/// A jump to the head of a Rust while skips a counted loop's update.
/// Keep these edges explicit, even when the target cannot be constructed.
fn plan_control(expr : @syntax.Expr) -> ControlIR {
  let loc = expr.loc()
  let node : RustControl = match expr {
    For(
      binders~,
      condition~,
      continue_block~,
      body~,
      for_else~,
      label=None,
      where_clause=None,
      ..
    ) => {
      let edges = ProjectAudit::{
        sites: None,
        reject: None,
        breaks: 0,
        continues: 0,
      }
      @syntax.IterVisitor::visit_Expr(edges, body)
      if edges.breaks > 0 && for_else is Some(_) {
        Unsupported("break bypasses nobreak")
      } else if edges.continues > 0 && !continue_block.is_empty() {
        Unsupported("continue must execute the step")
      } else {
        let init = binders
          .iter()
          .map(fn(pair) { (pair.0.name, pair.1) })
          .collect()
        match continue_block {
          Empty => Counted(init, condition, body, None, for_else)
          More(pair, tail=Empty) =>
            Counted(
              init,
              condition,
              body,
              Some((pair.0.name, pair.1)),
              for_else,
            )
          More(_, tail=_) => Unsupported("steps must run simultaneously")
        }
      }
    }
    While(loop_cond~, loop_body~, while_else~, label=None, ..) => {
      let edges = ProjectAudit::{
        sites: None,
        reject: None,
        breaks: 0,
        continues: 0,
      }
      @syntax.IterVisitor::visit_Expr(edges, loop_body)
      if edges.breaks > 0 && while_else is Some(_) {
        Unsupported("break bypasses nobreak")
      } else {
        Conditional(loop_cond, loop_body, while_else)
      }
    }
    Break(arg=None, label=None, ..) => Exit
    Continue(args=Empty, label=None, ..) => Next
    Try(body~, catch_~, try_else~, ..) =>
      if catch_.is_empty() ||
        catch_.iter().any(fn(c) { c.guard_ is Some(_) }) ||
        (
          try_else is Some(cases) &&
          (cases.is_empty() || cases.iter().any(fn(c) { c.guard_ is Some(_) }))
        ) {
        Unsupported("guarded or incomplete result arm")
      } else {
        let ok : SuccessEdge = match try_else {
          Some(branches) => Cases(lower_arms(branches))
          None => Identity
        }
        Handle(body, lower_arms(catch_), ok)
      }
    Raise(err_value~, ..) => Fail(err_value)
    Defer(
      expr=DotApply(self=action, method_name={ name: "$receiver", .. }, ..),
      body~,
      ..
    ) => Scope(action, body)
    _ => Unsupported("unrepresented control transfer")
  }
  { start: loc.start.cnum, stop: loc.end.cnum, node, }
}

///|
fn render_control(
  buf : RustWriter,
  control : ControlIR,
  indent : Int32,
) -> Unit {
  guard control.start <= control.stop else {
    buf.missing_control("inverted source span for a control expression")
    return
  }
  match control.node {
    Counted(initial, condition, body, step, normal) => {
      for binding in initial {
        buf.write_string("let mut ")
        buf.write_string(binding.0)
        buf.write_string(" = ")
        rust_print_expr(buf, binding.1, indent~)
        buf.write_string(";\n")
        rust_print_indent(buf, indent)
      }
      buf.write_string("while ")
      match condition {
        Some(predicate) => rust_print_expr(buf, predicate, indent~)
        None => buf.write_string("true")
      }
      buf.write_string(" {\n")
      rust_print_indent(buf, indent + 1)
      rust_print_expr(buf, body, indent=indent + 1)
      if step is Some((name, value)) {
        buf.write_string(";\n")
        rust_print_indent(buf, indent + 1)
        buf.write_string(name)
        buf.write_string(" = ")
        rust_print_expr(buf, value, indent=indent + 1)
        buf.write_char(';')
      }
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      buf.write_char('}')
      if normal is Some(result) {
        buf.write_string(";\n")
        rust_print_indent(buf, indent)
        rust_print_expr(buf, result, indent~)
      }
    }
    Conditional(predicate, body, normal) => {
      buf.write_string("while ")
      rust_print_condition(buf, predicate)
      buf.write_string(" {\n")
      rust_print_indent(buf, indent + 1)
      rust_print_expr(buf, body, indent=indent + 1)
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      buf.write_char('}')
      if normal is Some(result) {
        buf.write_string(";\n")
        rust_print_indent(buf, indent)
        rust_print_expr(buf, result, indent~)
      }
    }
    Exit => buf.write_string("break")
    Next => buf.write_string("continue")
    Handle(input, errors, success) => {
      buf.write_string("match ")
      rust_print_expr(buf, input, indent~)
      buf.write_string(" {\n")
      rust_print_indent(buf, indent + 1)
      buf.write_string("Err(e) => match e {\n")
      render_branches(buf, errors, indent)
      rust_print_indent(buf, indent + 1)
      match success {
        Identity => buf.write_string("Ok(v) => v,\n")
        Cases(branches) => {
          buf.write_string("Ok(v) => match v {\n")
          render_branches(buf, branches, indent)
        }
      }
      rust_print_indent(buf, indent)
      buf.write_char('}')
    }
    Fail(value) => {
      buf.write_string("return Err(")
      rust_print_expr(buf, value)
      buf.write_char(')')
    }
    Scope(action, body) => {
      buf.write_string(
        "let mut __mbt_scope = MbtScope::new(self, |__mbt_target| { ",
      )
      rust_print_expr(buf, action)
      buf.write_string("; });\n")
      rust_print_indent(buf, indent)
      rust_print_expr(buf, body, indent~)
    }
    Unsupported(reason) => buf.missing_control(reason)
  }
}

///|
priv struct RustArm {
  test_pattern : @syntax.Pattern
  value : @syntax.Expr
}

///|
priv enum SuccessEdge {
  Identity
  Cases(Array[RustArm])
}

///|
fn lower_arms(cases : @list.List[@syntax.Case]) -> Array[RustArm] {
  cases
  .iter()
  .map(fn(arm) { RustArm::{ test_pattern: arm.pattern, value: arm.body, } })
  .collect()
}

///|
fn render_branches(
  buf : RustWriter,
  arms : Array[RustArm],
  indent : Int32,
) -> Unit {
  for arm in arms {
    rust_print_indent(buf, indent + 2)
    rust_print_pattern(buf, arm.test_pattern)
    buf.write_string(" => ")
    rust_print_expr(buf, arm.value, indent=indent + 2)
    buf.write_string(",\n")
  }
  rust_print_indent(buf, indent + 1)
  buf.write_string("},\n")
}

///|
/// Keep an executable stop at a missing jump, loop or handler. A comment
/// alone could leave a legal empty statement and change the result.
fn RustWriter::missing_control(self : RustWriter, reason : String) -> Unit {
  self.incomplete(reason)
  self.write_string("todo!(\"TODO: \{reason}\")")
}
