///|
/// Print an expression as Rust.
pub fn rust_print_expr(
  buf : StringBuilder,
  expr : @syntax.Expr,
  indent~ : Int32 = 0,
) -> Unit {
  match expr {
    // Literals
    Constant(c~, ..) => rust_print_constant(buf, c)
    Unit(..) => buf.write_string("()")

    // Identifiers
    Ident(id~, ..) => rust_print_var(buf, id)
    Constr(constr~, ..) => rust_print_constructor(buf, constr)

    // Collections
    Array(exprs~, ..) => {
      buf.write_string("vec![")
      let mut first = true
      for e in exprs {
        if !first {
          buf.write_string(", ")
        }
        first = false
        rust_print_expr(buf, e)
      }
      buf.write_char(']')
    }
    ArraySpread(elems~, ..) => {
      buf.write_string("vec![")
      let mut first = true
      for e in elems {
        if !first {
          buf.write_string(", ")
        }
        first = false
        match e {
          Regular(expr) => rust_print_expr(buf, expr)
          Spread(..) =>
            rust_todo(
              buf,
              "array spread in literal",
              reason="MoonBit `[..expr]` spread has no direct vec! equivalent.",
              hint="Use `let mut v = vec![...]; v.extend(other);` to concatenate.",
            )
        }
      }
      buf.write_char(']')
    }
    Tuple(exprs~, ..) => {
      buf.write_char('(')
      let mut first = true
      for e in exprs {
        if !first {
          buf.write_string(", ")
        }
        first = false
        rust_print_expr(buf, e)
      }
      buf.write_char(')')
    }

    // Function application
    Apply(
      func=Constr(
        constr={
          name: { name: "StringBuilder", .. },
          extra_info: NoExtraInfo,
          ..
        },
        ..
      ),
      args~,
      ..
    ) if args.is_empty() => buf.write_string("String::new()")
    Apply(func~, args~, ..) => {
      // Check if this is a MoonBit builtin with a Rust mapping
      let call_kind = match func {
        Ident(id~, ..) =>
          match id.name {
            Ident(name~) => rust_lookup_call(name)
            _ => RustCallKind::None
          }
        _ => RustCallKind::None
      }
      match call_kind {
        Macro(macro_name) => {
          buf.write_string(macro_name)
          buf.write_string("!(")
          if (
              macro_name == "println" ||
              macro_name == "print" ||
              macro_name == "eprintln" ||
              macro_name == "eprint" ||
              macro_name == "panic"
            ) &&
            !args.is_empty() {
            buf.write_string("\"{}\", ")
          }
          rust_print_arguments(buf, args)
          buf.write_char(')')
        }
        Func(func_name) => {
          buf.write_string(func_name)
          buf.write_char('(')
          rust_print_arguments(buf, args)
          buf.write_char(')')
        }
        PrefixOp(op) => {
          buf.write_string(op)
          rust_print_arguments(buf, args)
        }
        Statement(stmt) => {
          buf.write_string(stmt)
          buf.write_char(' ')
          rust_print_arguments(buf, args)
        }
        None => {
          rust_print_expr(buf, func)
          buf.write_char('(')
          rust_print_arguments(buf, args)
          buf.write_char(')')
        }
      }
    }

    // Operators
    Infix(op={ name: Ident(name="..<" | "..=" as range), .. }, lhs~, rhs~, ..) => {
      rust_print_expr(buf, lhs, indent~)
      buf.write_string(if range == "..<" { ".." } else { "..=" })
      rust_print_expr(buf, rhs, indent~)
    }
    Infix(op~, lhs~, rhs~, ..) => {
      rust_print_expr(buf, lhs, indent~)
      buf.write_char(' ')
      rust_print_var(buf, op)
      buf.write_char(' ')
      rust_print_expr(buf, rhs, indent~)
      if lhs is DotApply(method_name={ name: "$unit", .. }, ..) &&
        rhs is Constant(c=Char(_), ..) {
        buf.write_string(" as u16")
      }
    }
    Unary(op~, expr~, ..) => {
      rust_print_var(buf, op)
      rust_print_expr(buf, expr)
    }
    Pipe(lhs~, rhs~, ..) => {
      // Desugar pipe: lhs |> rhs  =>  rhs(lhs)
      rust_print_expr(buf, rhs)
      buf.write_char('(')
      rust_print_expr(buf, lhs)
      buf.write_char(')')
    }
    RevPipe(lhs~, rhs~, ..) => {
      rust_print_expr(buf, lhs)
      buf.write_char('(')
      rust_print_expr(buf, rhs)
      buf.write_char(')')
    }

    // Array operations
    ArrayGet(array~, index~, ..) => {
      rust_print_expr(buf, array)
      buf.write_char('[')
      rust_print_expr(buf, index)
      buf.write_char(']')
    }
    ArrayGetSlice(array~, start_index~, end_index~, ..) => {
      rust_print_expr(buf, array)
      buf.write_char('[')
      match start_index {
        Some(e) => rust_print_expr(buf, e)
        None => ()
      }
      buf.write_string("..")
      match end_index {
        Some(e) => rust_print_expr(buf, e)
        None => ()
      }
      buf.write_char(']')
    }
    ArraySet(array~, index~, value~, ..) => {
      rust_print_expr(buf, array)
      buf.write_char('[')
      rust_print_expr(buf, index)
      buf.write_string("] = ")
      rust_print_expr(buf, value)
    }
    ArrayAugmentedSet(op~, array~, index~, value~, ..) => {
      rust_print_expr(buf, array)
      buf.write_char('[')
      rust_print_expr(buf, index)
      buf.write_string("] ")
      rust_print_var(buf, op)
      buf.write_string("= ")
      rust_print_expr(buf, value)
    }

    // Control flow
    If(cond~, ifso~, ifnot~, ..) => {
      buf.write_string("if ")
      rust_print_condition(buf, cond)
      buf.write_string(" {\n")
      rust_print_indent(buf, indent + 1)
      rust_print_expr(buf, ifso, indent=indent + 1)
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      buf.write_char('}')
      match ifnot {
        Some(e) => {
          buf.write_string(" else {\n")
          rust_print_indent(buf, indent + 1)
          rust_print_expr(buf, e, indent=indent + 1)
          buf.write_char('\n')
          rust_print_indent(buf, indent)
          buf.write_char('}')
        }
        None => ()
      }
    }
    Match(expr~, cases~, ..) => {
      buf.write_string("match ")
      rust_print_expr(buf, expr, indent~)
      buf.write_string(" {\n")
      for c in cases {
        rust_print_indent(buf, indent + 1)
        rust_print_pattern(buf, c.pattern)
        match c.guard_ {
          Some(g) => {
            buf.write_string(" if ")
            rust_print_expr(buf, g, indent~)
          }
          None => ()
        }
        buf.write_string(" => ")
        rust_print_expr(buf, c.body, indent=indent + 1)
        buf.write_string(",\n")
      }
      rust_print_indent(buf, indent)
      buf.write_char('}')
    }
    While(loop_cond~, loop_body~, while_else~, label~, ..) => {
      match label {
        Some(l) =>
          buf.write_string(
            "/* NOTE: MoonBit loop label `\{l.name}~` has no Rust equivalent. Use Rust loop labels `'\{l.name}: while` if needed. */ ",
          )
        None => ()
      }
      buf.write_string("while ")
      rust_print_condition(buf, loop_cond)
      buf.write_string(" {\n")
      rust_print_indent(buf, indent + 1)
      rust_print_expr(buf, loop_body, indent=indent + 1)
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      buf.write_char('}')
      match while_else {
        Some(e) => {
          buf.write_string(
            " /* while-else: Rust has no while-else. This block runs when the loop condition is initially false or loop completes without break. */;\n",
          )
          rust_print_indent(buf, indent)
          rust_print_expr(buf, e, indent~)
        }
        None => ()
      }
    }
    ForEach(patterns~, expr~, body~, else_block~, label~, ..) => {
      match label {
        Some(l) =>
          buf.write_string(
            "/* NOTE: MoonBit loop label `\{l.name}~`. Use Rust loop label `'\{l.name}: for` if needed. */ ",
          )
        None => ()
      }
      buf.write_string("for ")
      let binder_count = patterns.length()
      if binder_count > 1 {
        buf.write_char('(')
      }
      let mut first = true
      for pattern in patterns {
        if !first {
          buf.write_string(", ")
        }
        first = false
        rust_print_pattern(buf, pattern)
      }
      if binder_count > 1 {
        buf.write_char(')')
      }
      buf.write_string(" in ")
      rust_print_expr(buf, expr, indent~)
      buf.write_string(" {\n")
      rust_print_indent(buf, indent + 1)
      rust_print_expr(buf, body, indent=indent + 1)
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      buf.write_char('}')
      match else_block {
        Some(e) => {
          buf.write_string(
            " /* for-else: Rust has no for-else. This block runs when the iterator is empty or loop completes without break. */;\n",
          )
          rust_print_indent(buf, indent)
          rust_print_expr(buf, e, indent~)
        }
        None => ()
      }
    }
    For(binders~, condition~, continue_block~, body~, for_else~, label~, ..) => {
      // Desugar: for i = 0; cond; i = i + 1 { body }
      //       → { let mut i = 0; while cond { body; i = i + 1; } }
      match label {
        Some(l) =>
          buf.write_string(
            "/* NOTE: loop label `\{l.name}~`. Use `'\{l.name}: while` in Rust. */ ",
          )
        None => ()
      }
      // Emit binders as let mut
      for b in binders {
        buf.write_string("let mut ")
        buf.write_string(b.0.name)
        buf.write_string(" = ")
        rust_print_expr(buf, b.1, indent~)
        buf.write_string(";\n")
        rust_print_indent(buf, indent)
      }
      buf.write_string("while ")
      match condition {
        Some(c) => rust_print_expr(buf, c, indent~)
        None => buf.write_string("true")
      }
      buf.write_string(" {\n")
      rust_print_indent(buf, indent + 1)
      rust_print_expr(buf, body, indent=indent + 1)
      // Emit continue block (update expressions)
      if !continue_block.is_empty() {
        buf.write_string(";\n")
        for cb in continue_block {
          rust_print_indent(buf, indent + 1)
          buf.write_string(cb.0.name)
          buf.write_string(" = ")
          rust_print_expr(buf, cb.1, indent=indent + 1)
          buf.write_string(";\n")
        }
      } else {
        buf.write_char('\n')
      }
      rust_print_indent(buf, indent)
      buf.write_char('}')
      match for_else {
        Some(e) => {
          buf.write_string(" /* for-else: */ ;\n")
          rust_print_indent(buf, indent)
          rust_print_expr(buf, e, indent~)
        }
        None => ()
      }
    }
    // Functions / closures
    Function(func~, ..) => {
      buf.write_string("|")
      rust_print_closure_params(buf, func.parameters)
      buf.write_string("| ")
      match func.return_type {
        Some(t) => {
          buf.write_string("-> ")
          rust_print_type(buf, t)
          buf.write_char(' ')
        }
        None => ()
      }
      buf.write_string("{\n")
      rust_print_indent(buf, indent + 1)
      rust_print_expr(buf, func.body, indent=indent + 1)
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      buf.write_char('}')
    }

    // Let bindings
    Let(pattern~, expr~, body~, ..) => {
      if expr
        is Apply(
          func=Constr(
            constr={
              name: { name: "StringBuilder", .. },
              extra_info: NoExtraInfo,
              ..
            },
            ..
          ),
          ..
        ) {
        buf.write_string("let mut ")
      } else {
        buf.write_string("let ")
      }
      // Handle type-annotated patterns: let x : T = ... => let x: T = ...
      match pattern {
        Constraint(pat~, ty~, ..) => {
          rust_print_pattern(buf, pat)
          buf.write_string(": ")
          rust_print_type(buf, ty)
        }
        _ => rust_print_pattern(buf, pattern)
      }
      buf.write_string(" = ")
      rust_print_expr(buf, expr, indent~)
      buf.write_string(";\n")
      rust_print_indent(buf, indent)
      rust_print_expr(buf, body, indent~)
    }
    LetMut(binder~, ty~, expr~, body~, ..) => {
      buf.write_string("let mut ")
      buf.write_string(binder.name)
      match ty {
        Some(t) => {
          buf.write_string(": ")
          rust_print_type(buf, t)
        }
        None => ()
      }
      buf.write_string(" = ")
      rust_print_expr(buf, expr)
      buf.write_string(";\n")
      rust_print_indent(buf, indent)
      rust_print_expr(buf, body, indent~)
    }
    LetFn(name~, func~, body~, ..) => {
      buf.write_string("let ")
      buf.write_string(name.name)
      buf.write_string(" = |")
      rust_print_closure_params(buf, func.parameters)
      buf.write_string("| ")
      match func.return_type {
        Some(t) => {
          buf.write_string("-> ")
          rust_print_type(buf, t)
          buf.write_char(' ')
        }
        None => ()
      }
      buf.write_string("{\n")
      rust_print_indent(buf, indent + 1)
      rust_print_expr(buf, func.body, indent=indent + 1)
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      buf.write_string("};\n")
      rust_print_indent(buf, indent)
      rust_print_expr(buf, body, indent~)
    }
    LetAnd(..) =>
      rust_todo(
        buf,
        "simultaneous let bindings (let ... and ...)",
        reason="MoonBit `let ... and ...` binds multiple values simultaneously.",
        hint="Split into sequential `let` bindings if they don't depend on each other, or use a tuple `let (a, b) = ...`.",
      )

    // Sequences
    Sequence(exprs~, last_expr~, ..) => {
      for e in exprs {
        rust_print_expr(buf, e, indent~)
        buf.write_string(";\n")
        rust_print_indent(buf, indent)
      }
      rust_print_expr(buf, last_expr, indent~)
    }

    // Records
    Record(type_name~, fields~, ..) => {
      match type_name {
        Some(tn) => {
          rust_print_type_name(buf, tn)
          buf.write_char(' ')
        }
        None => ()
      }
      buf.write_string("{ ")
      let mut first = true
      for f in fields {
        if !first {
          buf.write_string(", ")
        }
        first = false
        if f.is_pun {
          buf.write_string(f.label.name)
        } else {
          buf.write_string(f.label.name)
          buf.write_string(": ")
          rust_print_expr(buf, f.expr)
        }
      }
      buf.write_string(" }")
    }
    RecordUpdate(type_name~, record~, fields~, ..) => {
      match type_name {
        Some(tn) => {
          rust_print_type_name(buf, tn)
          buf.write_char(' ')
        }
        None => ()
      }
      buf.write_string("{ ")
      let mut first = true
      for f in fields {
        if !first {
          buf.write_string(", ")
        }
        first = false
        if f.is_pun {
          buf.write_string(f.label.name)
        } else {
          buf.write_string(f.label.name)
          buf.write_string(": ")
          rust_print_expr(buf, f.expr)
        }
      }
      buf.write_string(", ..")
      rust_print_expr(buf, record)
      buf.write_string(" }")
    }
    Field(record~, accessor~, ..) => {
      rust_print_expr(buf, record)
      buf.write_char('.')
      match accessor {
        Label(label) => buf.write_string(label.name)
        Index(tuple_index~, ..) => buf.write_string(tuple_index.to_string())
        Newtype(..) => buf.write_string("0") // newtype field access -> .0
      }
    }
    Method(type_name~, method_name~, ..) => {
      rust_print_type_name(buf, type_name)
      buf.write_string("::")
      buf.write_string(method_name.name)
    }
    DotApply(
      self~,
      method_name={ name: "replace", .. },
      args~,
      return_self=false,
      ..
    ) if args.length() == 2 => {
      rust_print_expr(buf, self)
      buf.write_string(".replacen(")
      rust_print_arguments(buf, args)
      buf.write_string(", 1)")
    }
    DotApply(
      self~,
      method_name={ name: "to_int", .. },
      args~,
      return_self=false,
      ..
    ) if args.is_empty() => {
      buf.write_char('(')
      rust_print_expr(buf, self)
      buf.write_string(" as i32)")
    }
    DotApply(
      self=DotApply(method_name={ name: "cloned", .. }, ..) as receiver,
      method_name={ name: "map", .. },
      args~,
      ..
    ) => {
      rust_print_expr(buf, receiver)
      buf.write_string(".map(")
      rust_print_arguments(buf, args)
      buf.write_char(')')
    }
    DotApply(
      self~,
      method_name={ name: "to_double", .. },
      args=Empty,
      return_self=false,
      ..
    ) => {
      buf.write_char('(')
      rust_print_expr(buf, self)
      buf.write_string(" as f64)")
    }
    DotApply(
      self=DotApply(method_name={ name: "chars", .. }, ..) as iter,
      method_name={ name: "filter", .. },
      args=More({ value: Function(func~, ..), .. }, tail=Empty),
      ..
    ) => {
      rust_print_expr(buf, iter)
      buf.write_string(".filter(|&")
      rust_print_closure_params(buf, func.parameters)
      buf.write_string("| { ")
      rust_print_expr(buf, func.body)
      buf.write_string(" })")
    }
    DotApply(self~, method_name={ name: "$usize", .. }, ..) => {
      buf.write_string("((")
      rust_print_expr(buf, self)
      buf.write_string(") as usize)")
    }
    DotApply(self~, method_name={ name: "$i32", .. }, ..) => {
      buf.write_string("((")
      rust_print_expr(buf, self)
      buf.write_string(") as i32)")
    }
    DotApply(
      self~,
      method_name={ name: "$unit", .. },
      args=More({ value, .. }, ..),
      ..
    ) => {
      rust_print_expr(buf, self)
      buf.write_string(".encode_utf16().nth((")
      rust_print_expr(buf, value)
      buf.write_string(") as usize).expect(\"string index out of bounds\")")
    }
    DotApply(
      self~,
      method_name={ name: "$trim" | "$trim_start" | "$trim_end" as op, .. },
      args=More({ value, .. }, ..),
      ..
    ) => {
      rust_print_expr(buf, self)
      buf.write_string(
        match op {
          "$trim_start" => ".trim_start_matches("
          "$trim_end" => ".trim_end_matches("
          _ => ".trim_matches("
        },
      )
      buf.write_string("|ch| ")
      rust_print_expr(buf, value)
      buf.write_string(".contains(ch))")
    }
    DotApply(self~, method_name={ name: "$await", .. }, ..) => {
      rust_print_expr(buf, self)
      buf.write_string(".await")
    }
    DotApply(self~, method_name={ name: "$propagate", .. }, ..) => {
      rust_print_expr(buf, self)
      buf.write_char('?')
    }
    DotApply(self~, method_name~, args~, return_self~, ..) => {
      rust_print_expr(buf, self)
      buf.write_char('.')
      let mapped = if is_split_iterator(self) &&
        ["filter", "map", "collect", "all", "any"].contains(method_name.name) {
        if method_name.name == "collect" {
          "collect::<Vec<_>>"
        } else {
          method_name.name
        }
      } else {
        rust_lookup_method(method_name.name)
      }
      if mapped.length() > 0 {
        buf.write_string(mapped)
      } else {
        buf.write_string(method_name.name)
      }
      buf.write_char('(')
      rust_print_arguments(buf, args)
      buf.write_char(')')
      if return_self {
        buf.write_string(
          " /* NOTE: MoonBit `.method().` (trailing dot) returns self for chaining. In Rust, the method must return Self. */",
        )
      }
    }

    // Mutation and assignment
    Mutate(record~, accessor~, field~, augmented_by~, ..) => {
      rust_print_expr(buf, record)
      buf.write_char('.')
      match accessor {
        Label(label) => buf.write_string(label.name)
        Index(tuple_index~, ..) => buf.write_string(tuple_index.to_string())
        Newtype(..) => buf.write_string("0")
      }
      match augmented_by {
        Some(op) => {
          buf.write_char(' ')
          rust_print_var(buf, op)
          buf.write_string("= ")
        }
        None => buf.write_string(" = ")
      }
      rust_print_expr(buf, field)
    }
    Assign(var_~, expr~, augmented_by~, ..) => {
      rust_print_var(buf, var_)
      match augmented_by {
        Some(op) => {
          buf.write_char(' ')
          rust_print_var(buf, op)
          buf.write_string("= ")
        }
        None => buf.write_string(" = ")
      }
      rust_print_expr(buf, expr)
    }

    // Type constraints
    Constraint(expr~, ty~, ..) => {
      rust_print_expr(buf, expr)
      buf.write_string(" as ")
      rust_print_type(buf, ty)
    }
    As(expr~, trait_~, ..) => {
      rust_print_expr(buf, expr)
      buf.write_string(" as ")
      rust_print_type_name(buf, trait_)
    }
    Is(expr~, pat~, ..) => {
      buf.write_string("matches!(")
      rust_print_expr(buf, expr)
      buf.write_string(", ")
      rust_print_pattern(buf, pat)
      buf.write_char(')')
    }

    // Control flow keywords
    Return(return_value~, ..) => {
      buf.write_string("return")
      match return_value {
        Some(e) => {
          buf.write_char(' ')
          rust_print_expr(buf, e)
        }
        None => ()
      }
    }
    Raise(err_value~, ..) => {
      buf.write_string("return Err(")
      rust_print_expr(buf, err_value)
      buf.write_char(')')
    }
    Break(arg~, label~, ..) => {
      if label is Some(_) {
        buf.write_char('\u0000')
      }
      buf.write_string("break")
      match arg {
        Some(e) => {
          buf.write_char(' ')
          rust_print_expr(buf, e)
        }
        None => ()
      }
    }
    Continue(args~, label~, ..) => {
      if !args.is_empty() || label is Some(_) {
        buf.write_char('\u0000')
      }
      buf.write_string("continue")
    }

    // Error handling
    Try(body~, catch_~, try_else~, ..) =>
      if !catch_.is_empty() || try_else is Some(_) {
        buf.write_string("match ")
        rust_print_expr(buf, body, indent~)
        buf.write_string(" {\n")
        if !catch_.is_empty() {
          rust_print_indent(buf, indent + 1)
          buf.write_string("Err(e) => match e {\n")
          for c in catch_ {
            rust_print_indent(buf, indent + 2)
            rust_print_pattern(buf, c.pattern)
            buf.write_string(" => ")
            rust_print_expr(buf, c.body, indent=indent + 2)
            buf.write_string(",\n")
          }
          rust_print_indent(buf, indent + 1)
          buf.write_string("},\n")
        }
        match try_else {
          Some(cases) => {
            rust_print_indent(buf, indent + 1)
            buf.write_string("Ok(v) => match v {\n")
            for c in cases {
              rust_print_indent(buf, indent + 2)
              rust_print_pattern(buf, c.pattern)
              buf.write_string(" => ")
              rust_print_expr(buf, c.body, indent=indent + 2)
              buf.write_string(",\n")
            }
            rust_print_indent(buf, indent + 1)
            buf.write_string("},\n")
          }
          None => {
            rust_print_indent(buf, indent + 1)
            buf.write_string("Ok(v) => v,\n")
          }
        }
        rust_print_indent(buf, indent)
        buf.write_char('}')
      } else {
        rust_print_expr(buf, body, indent~)
      }
    TryOperator(body~, kind~, ..) => {
      // Unwrap Group(Brace) wrapper that parser adds around try body
      let inner = match body {
        Group(expr~, group~, ..) if group is Brace => expr
        _ => body
      }
      match kind {
        Exclamation => {
          rust_print_expr(buf, inner)
          buf.write_string(".unwrap()")
        }
      }
    }

    // Guard
    Guard(cond=Is(expr~, pat~, ..), otherwise~, body~, ..) => {
      buf.write_string("let ")
      rust_print_pattern(buf, pat)
      buf.write_string(" = ")
      rust_print_expr(buf, expr)
      buf.write_string(" else {\n")
      rust_print_indent(buf, indent + 1)
      match otherwise {
        Some(exit) => rust_print_expr(buf, exit, indent=indent + 1)
        None => buf.write_string("panic!(\"guard failed\")")
      }
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      buf.write_string("};\n")
      rust_print_indent(buf, indent)
      rust_print_expr(buf, body, indent~)
    }
    Guard(cond~, otherwise~, body~, ..) => {
      buf.write_string("if !(")
      rust_print_expr(buf, cond)
      buf.write_string(") {\n")
      match otherwise {
        Some(e) => {
          rust_print_indent(buf, indent + 1)
          rust_print_expr(buf, e, indent=indent + 1)
        }
        None => {
          rust_print_indent(buf, indent + 1)
          buf.write_string("panic!(\"guard failed\")")
        }
      }
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      buf.write_string("}\n")
      rust_print_indent(buf, indent)
      rust_print_expr(buf, body, indent~)
    }
    Defer(
      expr=DotApply(self=action, method_name={ name: "$receiver", .. }, ..),
      body~,
      ..
    ) => {
      buf.write_string(
        "let mut __mbt_scope = MbtScope::new(self, |__mbt_target| { ",
      )
      rust_print_expr(buf, action)
      buf.write_string("; });\n")
      rust_print_indent(buf, indent)
      rust_print_expr(buf, body, indent~)
    }
    Defer(expr~, body~, ..) => {
      let cleanup = StringBuilder::StringBuilder()
      rust_print_expr(cleanup, expr, indent~)
      rust_todo(buf, "defer expression", hint="Run at scope exit: \{cleanup}")
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      rust_print_expr(buf, body, indent~)
    }

    // Hole
    Hole(kind~, ..) => {
      buf.write_char('\u0000')
      match kind {
        Synthesized => buf.write_string("todo!()")
        Incomplete => buf.write_string("todo!(\"...\")")
        Todo => buf.write_string("todo!()")
      }
    }

    // Map
    Map(elems~, ..) => {
      buf.write_string("HashMap::from([")
      let mut first = true
      for e in elems {
        if !first {
          buf.write_string(", ")
        }
        first = false
        buf.write_char('(')
        rust_print_constant(buf, e.key)
        buf.write_string(", ")
        rust_print_expr(buf, e.expr)
        buf.write_char(')')
      }
      buf.write_string("])")
    }

    // Group
    Group(expr~, group~, ..) =>
      match group {
        Paren => {
          buf.write_char('(')
          rust_print_expr(buf, expr)
          buf.write_char(')')
        }
        Brace => {
          buf.write_string("{\n")
          rust_print_indent(buf, indent + 1)
          rust_print_expr(buf, expr, indent=indent + 1)
          buf.write_char('\n')
          rust_print_indent(buf, indent)
          buf.write_char('}')
        }
      }

    // String interpolation
    Interp(elems~, ..) => {
      buf.write_string("format!(\"")
      let args : Array[StringBuilder] = []
      for e in elems {
        match e {
          Literal(repr~, ..) => buf.write_string(repr)
          Expr(expr~, ..) => {
            buf.write_string("{}")
            let arg_buf = StringBuilder::StringBuilder()
            rust_print_expr(arg_buf, expr)
            args.push(arg_buf)
          }
          Source(src) => {
            buf.write_string("{}")
            let arg_buf = StringBuilder::StringBuilder()
            if interpolation_expr(src.source) is Some(expr) {
              rust_print_expr(arg_buf, expr)
            } else {
              rust_todo(arg_buf, "unparsed interpolation", hint=src.source)
            }
            args.push(arg_buf)
          }
        }
      }
      buf.write_char('"')
      for arg in args {
        buf.write_string(", ")
        buf.write_string(arg.to_string())
      }
      buf.write_char(')')
    }
    MultilineString(elems~, ..) => {
      // Convert to concat! of lines or a single string
      buf.write_string("concat!(")
      let mut first = true
      for e in elems {
        if !first {
          buf.write_string(", \"\\n\", ")
        }
        first = false
        match e {
          String(s) => {
            buf.write_char('"')
            buf.write_string(s)
            buf.write_char('"')
          }
          Interp(interp_elems) => {
            // Lines with interpolation become format!()
            buf.write_string("&format!(\"")
            let args : Array[StringBuilder] = []
            for ie in interp_elems {
              match ie {
                Literal(repr~, ..) => buf.write_string(repr)
                Expr(expr~, ..) => {
                  buf.write_string("{}")
                  let arg_buf = StringBuilder::StringBuilder()
                  rust_print_expr(arg_buf, expr)
                  args.push(arg_buf)
                }
                Source(_) => ()
              }
            }
            buf.write_char('"')
            for arg in args {
              buf.write_string(", ")
              buf.write_string(arg.to_string())
            }
            buf.write_char(')')
          }
        }
      }
      buf.write_char(')')
    }
    LexScan(..) =>
      rust_todo(
        buf,
        "lexmatch expression",
        reason="MoonBit `lexmatch` is a lexer DSL with regex patterns. No Rust equivalent.",
        hint="Use a lexer library (logos, nom) or manual regex matching with the `regex` crate.",
      )
    RegexMatch(..) =>
      rust_todo(
        buf,
        "is lexmatch expression",
        reason="MoonBit `expr lexmatch? pat` checks if input matches a lex pattern.",
        hint="Use `regex::Regex::is_match()` or a manual prefix check.",
      )
    ListComprehension(..) =>
      rust_todo(
        buf,
        "list comprehension",
        hint="Use a Rust iterator and collect its output.",
      )
    BytesInterp(..) =>
      rust_todo(
        buf,
        "byte string interpolation",
        hint="Build the output with a byte buffer.",
      )
    LabelledBlock(label~, body~, ..) => {
      buf.write_char('\'')
      buf.write_string(rust_convert_name(label.name))
      buf.write_string(": { ")
      rust_print_expr(buf, body, indent~)
      buf.write_string(" }")
    }
    ErrDefer(expr~, body~, ..) => {
      let cleanup = StringBuilder::StringBuilder()
      rust_print_expr(cleanup, expr, indent~)
      rust_todo(buf, "error defer", hint="Run on error: \{cleanup}")
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      rust_print_expr(buf, body, indent~)
    }
    Quantifier(..) | Implies(..) | ProofAssert(..) | ProofLet(..) =>
      rust_todo(
        buf,
        "proof expression",
        hint="Represent the condition in Rust or verify it separately.",
      )
    TemplateWriting(..) =>
      rust_todo(
        buf,
        "template writing",
        hint="Use write! with the Rust output buffer.",
      )
    StaticAssert(body~, ..) => {
      buf.write_char('\u0000')
      rust_print_expr(buf, body)
    }
  }
}

///|
fn rust_print_var(buf : StringBuilder, v : @syntax.Var) -> Unit {
  match v.name {
    Ident(name~) => buf.write_string(name)
    Dot(pkg~, id~) => {
      buf.write_string(rust_path_segment(pkg))
      buf.write_string("::")
      buf.write_string(rust_path_segment(id))
    }
  }
}

///|
fn rust_print_arguments(
  buf : StringBuilder,
  args : @list.List[@syntax.Argument],
) -> Unit {
  let mut first = true
  for arg in args {
    if !first {
      buf.write_string(", ")
    }
    first = false
    match arg.kind {
      Positional => ()
      Labelled(_) => () // Rust has no labeled args; just pass the value
      LabelledPun(_) => () // For pun, the value IS the label name; just print value
      LabelledOption(..) => ()
      LabelledOptionPun(label~, ..) => {
        buf.write_string("Some(")
        buf.write_string(label.name)
        buf.write_char(')')
        continue // skip value printing
      }
    }
    rust_print_expr(buf, arg.value)
  }
}

///|
fn rust_print_closure_params(
  buf : StringBuilder,
  params : @list.List[@syntax.Parameter],
) -> Unit {
  let mut first = true
  for p in params {
    if !first {
      buf.write_string(", ")
    }
    first = false
    match p {
      Positional(binder~, ty~) | Labelled(binder~, ty~) => {
        buf.write_string(binder.name)
        match ty {
          Some(t) => {
            buf.write_string(": ")
            rust_print_type(buf, t)
          }
          None => ()
        }
      }
      DiscardPositional(ty~, ..) => {
        buf.write_char('_')
        match ty {
          Some(t) => {
            buf.write_string(": ")
            rust_print_type(buf, t)
          }
          None => ()
        }
      }
      Optional(binder~, ty~, ..) | QuestionOptional(binder~, ty~) => {
        buf.write_string(binder.name)
        match ty {
          Some(t) => {
            buf.write_string(": Option<")
            rust_print_type(buf, t)
            buf.write_char('>')
          }
          None => ()
        }
      }
    }
  }
}

///|
fn is_split_iterator(expr : @syntax.Expr) -> Bool {
  match expr {
    DotApply(method_name={ name: "split" | "chars" | "cloned", .. }, ..) => true
    DotApply(self~, method_name={ name: "filter" | "map", .. }, ..) =>
      is_split_iterator(self)
    _ => false
  }
}

///|
/// A matches! invocation discards every binder at the end of the macro.
/// In a condition Rust 2024 let chains extend each binding over the remaining
/// conjuncts and the consequent. Keep disjunctions inside expressions.
fn rust_print_condition(buf : StringBuilder, expr : @syntax.Expr) -> Unit {
  match expr {
    Infix(op={ name: Ident(name="&&"), .. }, lhs~, rhs~, ..) => {
      rust_print_condition(buf, lhs)
      buf.write_string(" && ")
      rust_print_condition(buf, rhs)
    }
    Is(expr~, pat~, ..) => {
      buf.write_string("let ")
      rust_print_pattern(buf, pat)
      buf.write_string(" = ")
      rust_print_expr(buf, expr)
    }
    _ => rust_print_expr(buf, expr)
  }
}
