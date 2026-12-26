///|
/// A String is not IntoIterator in Rust. Only use chars() when the signature
/// identifies a string. Arrays and maps keep their own iteration protocols.
priv struct ProjectLoops {
  strings : Array[String]
  slice_used : Ref[Bool]
}

///|
impl @syntax.MapVisitor for ProjectLoops with fn visit_Expr(self, expr) {
  let mapped = @syntax.MapVisitor::visit_Expr(
    @syntax.MapVisitor::base(self),
    expr,
  )
  match mapped {
    If(
      cond~,
      ifso=Constant(c=String(_), ..) as literal,
      ifnot=Some(DotApply(method_name={ name: "to_owned", .. }, ..)) as other,
      loc~,
    ) => {
      let owned = @syntax.Expr::DotApply(
        self=literal,
        method_name={ name: "to_owned", loc, },
        args=@list.List([]),
        return_self=false,
        loc~,
      )
      If(cond~, ifso=owned, ifnot=other, loc~)
    }
    DotApply(
      self=Ident(id={ name: Ident(name~), .. }, ..) as input,
      method_name={ name: "length", .. },
      args~,
      return_self=false,
      loc~,
    ) if self.strings.contains(name) && args.is_empty() => {
      let units = @syntax.Expr::DotApply(
        self=input,
        method_name={ name: "encode_utf16", loc, },
        args~,
        return_self=false,
        loc~,
      )
      DotApply(
        self=units,
        method_name={ name: "count", loc, },
        args~,
        return_self=false,
        loc~,
      )
    }
    ArrayGetSlice(
      array=Ident(id={ name: Ident(name~), .. }, ..) as input,
      start_index~,
      end_index~,
      loc~,
      ..
    ) if self.strings.contains(name) => {
      self.slice_used.val = true
      let borrowed = @syntax.Expr::DotApply(
        self=input,
        method_name={ name: "as_str", loc, },
        args=@list.List([]),
        return_self=false,
        loc~,
      )
      let start = start_index.unwrap_or(
        @syntax.Expr::Constant(c=Int("0"), loc~),
      )
      let end = end_index.unwrap_or(
        @syntax.Expr::Ident(id={ name: Ident(name="usize::MAX"), loc, }, loc~),
      )
      Apply(
        func=Ident(id={ name: Ident(name="mbt_string_slice"), loc, }, loc~),
        args=@list.List([
          { kind: Positional, value: borrowed, },
          { kind: Positional, value: start, },
          { kind: Positional, value: end, },
        ]),
        loc~,
      )
    }
    Interp(elems~, loc~) => {
      let parts = elems.map(fn(elem) {
        if elem is Source(src) {
          if interpolation_expr(src.source) is Some(expr) {
            return @syntax.InterpElem::Expr(
              expr=@syntax.MapVisitor::visit_Expr(self, expr),
              loc=src.loc,
            )
          }
        }
        elem
      })
      Interp(elems=parts, loc~)
    }
    ForEach(
      expr=Ident(id={ name: Ident(name~), .. }, ..) as input,
      patterns~,
      init~,
      continue_block~,
      body~,
      else_block~,
      where_clause~,
      label~,
      loc~,
    ) if self.strings.contains(name) => {
      let chars = @syntax.Expr::DotApply(
        self=input,
        method_name={ name: "chars", loc, },
        args=@list.List([]),
        return_self=false,
        loc~,
      )
      ForEach(
        patterns~,
        expr=chars,
        init~,
        continue_block~,
        body~,
        else_block~,
        where_clause~,
        label~,
        loc~,
      )
    }
    _ => mapped
  }
}

///|
fn project_loops(item : @syntax.Impl, slice_used : Ref[Bool]) -> @syntax.Impl {
  let strings = []
  if item is TopFuncDef(fun_decl~, ..) && fun_decl.decl_params is Some(params) {
    for param in params {
      if param is Positional(binder~, ty=Some(Name(constr_id~, ..))) &&
        constr_id.id is Ident(name="String") {
        strings.push(binder.name)
      }
    }
  }
  let visitor = ProjectLoops::{ strings, slice_used, }
  @syntax.MapVisitor::visit_Impl(visitor, item)
}

///|
/// The syntax parser keeps interpolations as source fragments. Parse one
/// expression in a function context and reject extra declarations.
fn interpolation_expr(source : String) -> @syntax.Expr? {
  let (parsed, errors) = @moonbitlang/parser.parse_string(
    "fn interpolation() { " + source + " }",
  )
  if errors.is_empty() &&
    parsed is More(TopFuncDef(decl_body=DeclBody(expr~), ..), tail=Empty) {
    Some(expr)
  } else {
    None
  }
}
