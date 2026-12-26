///|
/// Gate the original tree before rewriting. The visitor handles every child;
/// the match lists every field, including spans and punctuation, to make a
/// parser schema change a compile-time review point. The printer may use a
/// partial pattern only after this gate. A negative decision replaces the
/// whole declaration, including branches that would otherwise be unreachable.
priv struct SourceAudit {
  mut reject : Bool
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_Expr(self, expr) {
  let supported = match expr {
    Apply(func=_, args=_, loc=_) => true
    Infix(op=_, lhs=_, rhs=_, loc=_) => true
    Unary(op=_, expr=_, loc=_) => true
    Array(exprs=_, is_iter~, loc=_) => !is_iter
    ArraySpread(elems=_, is_iter~, loc=_) => !is_iter
    ListComprehension(kind=_, guard_=_, body=_, is_iter=_, loc=_) => false
    ArrayGet(array=_, index=_, loc=_) => true
    ArrayGetSlice(array=_, start_index=_, end_index=_, index_loc=_, loc=_) =>
      true
    ArraySet(array=_, index=_, value=_, loc=_) => true
    ArrayAugmentedSet(op=_, array=_, index=_, value=_, loc=_) => false
    Constant(c=_, loc=_) => true
    MultilineString(elems=_, loc=_) => true
    Interp(elems=_, loc=_) => true
    BytesInterp(elems=_, loc=_) => false
    Constraint(expr=_, ty=_, loc=_) => true
    Constr(constr=_, loc=_) => true
    LabelledBlock(label=_, body=_, loc=_) => false
    While(loop_cond=_, loop_body=_, while_else=_, label~, loc=_) =>
      label is None
    Function(func=_, loc=_) => true
    Ident(id=_, loc=_) => true
    If(cond=_, ifso=_, ifnot=_, loc=_) => true
    Guard(cond=_, otherwise=_, body=_, exclamation~, guard_loc=_, loc=_) =>
      !exclamation
    Is(expr=_, pat=_, loc=_) => true
    RegexMatch(expr=_, pat=_, bindings=_, loc=_) => false
    Defer(expr=_, body=_, loc=_) => true
    ErrDefer(expr=_, body=_, loc=_) => false
    LetFn(name=_, func=_, body=_, loc=_) => false
    LetAnd(bindings=_, body=_, loc=_) => false
    Let(pattern=_, expr=_, body=_, loc=_) => true
    Sequence(exprs=_, last_expr=_, loc=_) => true
    Tuple(exprs=_, loc=_) => true
    Record(type_name=_, fields=_, trailing=_, loc=_) => true
    RecordUpdate(type_name=_, record=_, fields=_, loc=_) => false
    Field(record=_, accessor=_, loc=_) => true
    Method(type_name=_, method_name=_, loc=_) => true
    DotApply(self=_, method_name=_, args=_, return_self~, loc=_) => !return_self
    As(expr=_, trait_=_, loc=_) => false
    Mutate(record=_, accessor=_, field=_, augmented_by~, loc=_) =>
      augmented_by is None
    Match(expr=_, cases=_, match_loc=_, loc=_) => true
    LexScan(streaming=_, strategy=_, expr=_, match_loc=_, cases=_, loc=_) =>
      false
    LetMut(binder=_, ty=_, expr=_, body=_, loc=_) => true
    Pipe(lhs=_, rhs=_, loc=_) => false
    RevPipe(lhs=_, rhs=_, loc=_) => false
    Assign(var_=_, expr=_, augmented_by=_, loc=_) => true
    Hole(loc=_, kind=_) => false
    Return(return_value=_, loc=_) => true
    Raise(err_value=_, loc=_) => true
    Quantifier(kind=_, binder=_, binder_ty=_, body=_, loc=_) => false
    Implies(lhs=_, rhs=_, loc=_) => false
    ProofAssert(expr=_, loc=_) => false
    ProofLet(binder=_, expr=_, loc=_) => false
    Unit(loc=_, faked=_) => true
    Break(arg~, label~, loc=_) => arg is None && label is None
    Continue(args~, label~, loc=_) => args.is_empty() && label is None
    For(
      binders=_,
      condition=_,
      continue_block~,
      body=_,
      for_else=_,
      where_clause~,
      label~,
      loc=_,
    ) => continue_block.length() <= 1 && where_clause is None && label is None
    ForEach(
      patterns=_,
      expr=_,
      init~,
      continue_block~,
      body=_,
      else_block=_,
      where_clause~,
      label~,
      loc=_,
    ) =>
      init.is_empty() &&
      continue_block.is_empty() &&
      where_clause is None &&
      label is None
    Try(
      body=_,
      catch_~,
      try_else~,
      has_try=_,
      try_loc=_,
      catch_loc=_,
      else_loc=_,
      loc=_,
    ) =>
      !catch_.is_empty() &&
      catch_
      .iter()
      .all(fn(c) {
        c.guard_ is None && (c.pattern is Any(loc=_) || c.pattern is Var(_))
      }) &&
      (
        try_else is None ||
        (
          try_else is Some(cases) &&
          cases.iter().all(fn(c) { c.guard_ is None })
        )
      )
    TryOperator(body=_, kind~, try_loc=_, loc=_) => kind is Exclamation
    Map(elems=_, loc=_) => true
    Group(expr=_, group=_, loc=_) => true
    TemplateWriting(expr=_, template=_, is_conditional=_, loc=_) => false
    StaticAssert(asserts=_, body=_) => false
  }
  if !supported {
    self.reject = true
  }
  @syntax.IterVisitor::visit_Expr(@syntax.IterVisitor::base(self), expr)
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_Impl(self, item) {
  let supported = match item {
    TopExpr(expr=_, is_main~, is_async~, loc=_) => is_main && is_async is None
    TopTest(expr=_, name=_, params~, is_async~, loc=_, attrs~, doc=_) =>
      params is None && is_async is None && attrs.is_empty()
    TopTypeDef(_) => true
    TopFuncDef(fun_decl=_, decl_body~, where_clause~, loc=_) =>
      where_clause is None && decl_body is DeclBody(expr=_)
    TopLetDef(
      binder=_,
      ty=_,
      expr=_,
      vis=_,
      is_constant=_,
      loc=_,
      attrs~,
      doc=_,
      is_declare~,
    ) => !is_declare && attrs.is_empty()
    TopTrait(_) => false
    TopImpl(
      self_ty=_,
      trait_=_,
      method_name=_,
      quantifiers=_,
      method_quantifiers=_,
      params=_,
      ret_ty=_,
      err_ty=_,
      nocancel_=_,
      body=_,
      vis=_,
      loc=_,
      attrs=_,
      doc=_,
    ) => false
    TopView(
      quantifiers=_,
      source_ty=_,
      view_type_name=_,
      view_type_loc=_,
      view_constrs=_,
      view_func_name=_,
      parameters=_,
      params_loc=_,
      body=_,
      vis=_,
      loc=_,
      attrs=_,
      doc=_,
    ) => false
    TopImplRelation(
      self_ty=_,
      trait_=_,
      quantifiers=_,
      vis=_,
      attrs=_,
      loc=_,
      doc=_,
      is_declare=_,
    ) => false
    TopUsing(pkg=_, names=_, vis=_, attrs=_, loc=_, doc=_) => false
    TopExtend(type_name=_, trait_=_, names=_, vis=_, attrs=_, loc=_, doc=_) =>
      false
    TopImport(kind=_, packages=_, loc=_, doc=_) => false
  }
  if !supported {
    self.reject = true
  }
  @syntax.IterVisitor::visit_Impl(@syntax.IterVisitor::base(self), item)
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_FunDecl(self, decl) {
  let {
    type_name: _,
    name: _,
    is_async: _,
    decl_params: _,
    params_loc: _,
    quantifiers: _,
    return_type: _,
    error_type,
    nocancel_,
    vis: _,
    attrs,
    doc: _,
    loc: _,
  } = decl
  if !attrs.is_empty() || nocancel_ is Some(_) || error_type is MaybeError(..) {
    self.reject = true
  }
  @syntax.IterVisitor::visit_FunDecl(@syntax.IterVisitor::base(self), decl)
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_TypeDecl(self, decl) {
  let {
    tycon: _,
    tycon_loc: _,
    params: _,
    components,
    attrs,
    doc: _,
    type_vis: _,
    deriving,
    loc: _,
    is_declare,
  } = decl
  if is_declare || !attrs.is_empty() || !deriving.is_empty() {
    self.reject = true
  }
  match components {
    Record(fields=_, constr_decl=None)
    | Variant(_)
    | Error(_)
    | Alias(_)
    | TupleStruct(_) => ()
    Abstract
    | ExtensibleEnum(_)
    | ExtendEnum(target=_, constructors=_)
    | Record(fields=_, constr_decl=Some(_)) => self.reject = true
  }
  @syntax.IterVisitor::visit_TypeDecl(@syntax.IterVisitor::base(self), decl)
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_InterpElem(self, part) {
  match part {
    Literal(repr=_, loc=_) => ()
    Expr(expr~, loc=_) => @syntax.IterVisitor::visit_Expr(self, expr)
    Source(fragment) =>
      if interpolation_expr(fragment.source) is Some(parsed) {
        @syntax.IterVisitor::visit_Expr(self, parsed)
      } else {
        self.reject = true
      }
  }
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_Type(self, ty) {
  let supported = match ty {
    Any(loc=_) => false
    Arrow(args=_, res=_, err~, is_async~, nocancel_~, loc=_) =>
      is_async is None && nocancel_ is None && err is NoErrorType
    Tuple(tys=_, loc=_) => true
    Name(constr_id=_, tys=_, loc=_) => true
    Option(ty=_, loc=_, question_loc=_) => true
    Object(_) => false
  }
  if !supported {
    self.reject = true
  }
  @syntax.IterVisitor::visit_Type(@syntax.IterVisitor::base(self), ty)
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_Pattern(self, pat) {
  let supported = match pat {
    Alias(pat=_, alias_=_, loc=_) => true
    Any(loc=_) => true
    Array(pats=_, loc=_) => true
    Constant(c=_, loc=_) => true
    Constraint(pat=_, ty=_, loc=_) => true
    Constr(constr=_, args=_, is_open~, loc=_) => !is_open
    ConstrAny(type_name=_, loc=_) => false
    ConstrUnknown(type_name=_, loc=_) => false
    Or(pat1=_, pat2=_, loc=_) => true
    Tuple(pats=_, loc=_) => true
    Var(_) => true
    Record(fields=_, is_closed=_, loc=_) => true
    Map(elems=_, is_closed=_, loc=_) => false
    Range(lhs=_, rhs=_, kind=_, loc=_) => false
    With(pat=_, bindings=_, loc=_) => false
    SpecialConstr(binder=_, args=_, loc=_) => false
  }
  if !supported {
    self.reject = true
  }
  @syntax.IterVisitor::visit_Pattern(@syntax.IterVisitor::base(self), pat)
}

///|
fn audited_source(item : @syntax.Impl) -> Bool {
  let audit = SourceAudit::{ reject: false, }
  @syntax.IterVisitor::visit_Impl(audit, item)
  !audit.reject
}

///|
/// A closure cannot use the adapter protocol for a named function. In
/// particular there is no entry point at which to apply parameter defaults.
impl @syntax.IterVisitor for SourceAudit with fn visit_Func(self, func) {
  let {
    parameters,
    params_loc: _,
    body: _,
    return_type: _,
    error_type,
    kind: _,
    is_async,
    nocancel_,
    loc: _,
  } = func
  if is_async is Some(_) || nocancel_ is Some(_) || !(error_type is NoErrorType) {
    self.reject = true
  }
  for param in parameters {
    match param {
      Positional(binder=_, ty=_) | DiscardPositional(ty=_, loc=_) => ()
      Labelled(binder=_, ty=_)
      | Optional(binder=_, default=_, ty=_)
      | QuestionOptional(binder=_, ty=_) => self.reject = true
    }
  }
  @syntax.IterVisitor::visit_Func(@syntax.IterVisitor::base(self), func)
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_ConstrDecl(self, decl) {
  let { name: _, args: _, tag, loc: _, attrs, doc: _, } = decl
  if tag is Some(_) || !attrs.is_empty() {
    self.reject = true
  }
  @syntax.IterVisitor::visit_ConstrDecl(@syntax.IterVisitor::base(self), decl)
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_FieldDecl(self, field) {
  let { name: _, ty: _, mut_: _, vis: _, loc: _, attrs, doc: _, } = field
  if !attrs.is_empty() {
    self.reject = true
  }
  @syntax.IterVisitor::visit_FieldDecl(@syntax.IterVisitor::base(self), field)
}
