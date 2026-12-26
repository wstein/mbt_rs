///|
/// A String is not IntoIterator in Rust. Only use chars() when the signature
/// identifies a string. Arrays and maps keep their own iteration protocols.
priv struct ProjectLoops {
  strings : Array[String]
}

///|
impl @syntax.MapVisitor for ProjectLoops with fn visit_Expr(self, expr) {
  let mapped = @syntax.MapVisitor::visit_Expr(
    @syntax.MapVisitor::base(self),
    expr,
  )
  match mapped {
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
fn project_loops(item : @syntax.Impl) -> @syntax.Impl {
  let strings = []
  if item is TopFuncDef(fun_decl~, ..) && fun_decl.decl_params is Some(params) {
    for param in params {
      if param is Positional(binder~, ty=Some(Name(constr_id~, ..))) &&
        constr_id.id is Ident(name="String") {
        strings.push(binder.name)
      }
    }
  }
  let visitor = ProjectLoops::{ strings, }
  @syntax.MapVisitor::visit_Impl(visitor, item)
}
