///|
/// A String is not IntoIterator in Rust. Only use chars() when the signature
/// identifies a string. Arrays and maps keep their own iteration protocols.
priv struct ProjectLowering {
  strings : Array[String]
  context : ProjectContext
  raising : Bool
  slice_used : Ref[Bool]
}

///|
impl @syntax.MapVisitor for ProjectLowering with fn visit_Expr(self, expr) {
  let mapped = @syntax.MapVisitor::visit_Expr(
    @syntax.MapVisitor::base(self),
    expr,
  )
  match mapped {
    Return(return_value=Some(value), loc~) if self.raising => {
      let ok = @syntax.Expr::Apply(
        func=Ident(id={ name: Ident(name="Ok"), loc, }, loc~),
        args=@list.List([{ kind: Positional, value, }]),
        loc~,
      )
      Return(return_value=Some(ok), loc~)
    }
    Raise(err_value=Constr(constr~, ..), loc~) if self.context.unit_errors.contains(
        constr.name.name,
      ) => {
      let owner = self.context.unit_errors[constr.name.name]
      let variant = @syntax.Expr::Ident(
        id={ name: Dot(pkg=owner, id=constr.name.name), loc, },
        loc~,
      )
      let boxed = @syntax.Expr::Apply(
        func=Ident(id={ name: Dot(pkg="Box", id="new"), loc, }, loc~),
        args=@list.List([{ kind: Positional, value: variant, }]),
        loc~,
      )
      Raise(err_value=boxed, loc~)
    }
    Let(pattern=Var(binder), expr=Array(exprs~, ..) as init, body~, loc~) if exprs.is_empty() =>
      LetMut(binder~, ty=None, expr=init, body~, loc~)
    Record(type_name=None, fields~, trailing~, loc~) if !fields.is_empty() => {
      let matches = self.context.records.filter(fn(pair) {
        let (_, names) = pair
        names.length() == fields.length() &&
        fields.iter().all(fn(f) { names.contains(f.label.name) })
      })
      if matches.length() == 1 {
        let (owner, _) = matches[0]
        Record(
          type_name=Some({ name: Ident(name=owner), is_object: false, loc, }),
          fields~,
          trailing~,
          loc~,
        )
      } else {
        mapped
      }
    }
    ArrayGet(array~, index~, loc~) =>
      DotApply(
        self=ArrayGet(array~, index~, loc~),
        method_name={ name: "clone", loc, },
        args=@list.List([]),
        return_self=false,
        loc~,
      )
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
fn lower_project_item(
  item : @syntax.Impl,
  context : ProjectContext,
) -> @syntax.Impl {
  let strings = []
  if item is TopFuncDef(fun_decl~, ..) && fun_decl.decl_params is Some(params) {
    for param in params {
      if param is Positional(binder~, ty=Some(Name(constr_id~, ..))) &&
        constr_id.id is Ident(name="String") {
        strings.push(binder.name)
      }
    }
  }
  let raising = item
    is TopFuncDef(
      fun_decl={ error_type: DefaultErrorType(..) | ErrorType(..), .. },
      ..
    )
  let visitor = ProjectLowering::{
    strings,
    slice_used: context.slice_used,
    context,
    raising,
  }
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

///|
priv struct ProjectContext {
  records : Array[(String, Array[String])]
  unit_errors : Map[String, String]
  slice_used : Ref[Bool]
}

///|
fn project_context(impls : @syntax.Impls) -> ProjectContext {
  let records = []
  let unit_errors : Map[String, String] = Map([])
  for item in impls {
    if item is TopTypeDef(decl) {
      match decl.components {
        Record(fields~, ..) =>
          records.push(
            (decl.tycon, fields.iter().map(f => f.name.label).collect()),
          )
        Error(EnumPayload(variants)) =>
          for variant in variants {
            if variant.args is None {
              unit_errors[variant.name.name] = decl.tycon
            }
          }
        _ => ()
      }
    }
  }
  { records, unit_errors, slice_used: Ref(false), }
}

///|
/// Wrap the last value of a raising declaration, not a whole block that
/// contains an early return or a loop.
fn wrap_success(expr : @syntax.Expr) -> @syntax.Expr {
  match expr {
    Let(pattern~, expr~, body~, loc~) =>
      Let(pattern~, expr~, body=wrap_success(body), loc~)
    LetMut(binder~, ty~, expr~, body~, loc~) =>
      LetMut(binder~, ty~, expr~, body=wrap_success(body), loc~)
    Sequence(exprs~, last_expr~, loc~) =>
      Sequence(exprs~, last_expr=wrap_success(last_expr), loc~)
    Raise(..) | Return(..) => expr
    _ => {
      let loc = expr.loc()
      Apply(
        func=Ident(id={ name: Ident(name="Ok"), loc, }, loc~),
        args=@list.List([{ kind: Positional, value: expr, }]),
        loc~,
      )
    }
  }
}

///|
impl @syntax.MapVisitor for ProjectLowering with fn visit_DeclBody(self, body) {
  let mapped = @syntax.MapVisitor::visit_DeclBody(
    @syntax.MapVisitor::base(self),
    body,
  )
  if self.raising && mapped is DeclBody(expr~) {
    DeclBody(expr=wrap_success(expr))
  } else {
    mapped
  }
}
