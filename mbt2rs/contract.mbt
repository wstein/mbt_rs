///|
/// Gate the original tree before rewriting. The visitor handles every child;
/// the match lists every field, including spans and punctuation, to make a
/// parser schema change a compile-time review point. The printer may use a
/// partial pattern only after this gate. A negative decision replaces the
/// whole declaration, including branches that would otherwise be unreachable.
priv struct SourceAudit {
  mut reject : String?
  sites : DraftSites?
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_Expr(self, expr) {
  // Record each spelling before the checked rewrite renames the method.
  // Recovery can retain unverified receivers as well as approved text calls.
  if self.sites is Some(sites) &&
    expr
    is DotApply(
      method_name={ name: "trim" | "trim_start" | "trim_end" as name, .. },
      args~,
      ..
    ) {
    sites.add(
      expr_position(expr),
      if args.is_empty() {
        "\{name}: check the MoonBit character set; plain Rust whitespace also includes U+0085"
      } else {
        "\{name}: check the explicit MoonBit character set against the receiver type"
      },
    )
  }
  let supported = match expr {
    Apply(func=_, args=_, loc=_) => true
    Infix(op=_, lhs=_, rhs=_, loc=_) => true
    Unary(op~, expr=_, loc=_) => !(op.name is Ident(name="-"))
    Array(exprs=_, is_iter~, loc=_) => !is_iter
    ArraySpread(elems=_, is_iter~, loc=_) => !is_iter
    ListComprehension(kind=_, guard_=_, body=_, is_iter=_, loc=_) => false
    ArrayGet(array=_, index=_, loc=_) => true
    ArrayGetSlice(array=_, start_index=_, end_index=_, index_loc=_, loc=_) =>
      true
    ArraySet(array~, index=_, value=_, loc=_) => !indexed_receiver(array)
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
    DotApply(self=receiver, method_name~, args=_, return_self~, loc=_) =>
      !return_self &&
      !(method_name.name is ("to_upper" | "to_lower")) &&
      (
        !indexed_receiver(receiver) ||
        method_name.name
        is ("to_int" | "length" | "to_owned" | "clone" | "split")
      )
    As(expr=_, trait_=_, loc=_) => false
    Mutate(record~, accessor=_, field=_, augmented_by~, loc=_) =>
      augmented_by is None && !indexed_receiver(record)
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
      body~,
      catch_~,
      try_else~,
      has_try=_,
      try_loc=_,
      catch_loc=_,
      else_loc=_,
      loc=_,
    ) =>
      !raises_in_body(body) &&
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
  if !supported && (self.reject is None || self.sites is Some(_)) {
    self.refuse(
      expr_position(expr),
      match expr {
        DotApply(method_name~, return_self~, ..) => {
          let issue = if return_self {
            "a cascading call must return its receiver"
          } else if method_name.name is ("to_upper" | "to_lower") {
            "case conversion rules may differ between runtimes"
          } else {
            match method_name.name {
              "push"
              | "pop"
              | "clear"
              | "set"
              | "remove"
              | "sort"
              | "reverse" => "a call on an indexed copy may lose writes"
              _ => "indexed element type not verified for method lookup"
            }
          }
          "method \{method_name.name}: " + issue
        }
        Mutate(augmented_by=Some(_), ..) =>
          "compound field update: evaluation order not verified"
        Mutate(..) => "indexed field update may mutate a copy"
        Unary(..) => "unary minus has no verified wrapping semantics"
        While(..) => "labelled while has no verified Rust jump target"
        Guard(..) => "guard! has no verified failure semantics"
        ArraySet(..) => "indexed update may mutate a copy"
        Try(..) =>
          "try requires a non-raising body and unguarded catch-all error arms"
        ForEach(..) =>
          "foreach has an unsupported initialiser, update, else, label or where clause"
        For(..) => "for has multiple steps, a label or a where clause"
        Break(..) => "break with a value or label has no supported target"
        Continue(..) => "continue arguments or labels have no supported target"
        ArrayAugmentedSet(..) =>
          "augmented indexed update cannot preserve evaluation order"
        _ => syntax_gap(expr.json_repr())
      },
    )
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
  if !supported && (self.reject is None || self.sites is Some(_)) {
    self.refuse(
      (item.loc().start.lnum, item.loc().start.cnum),
      match item {
        TopFuncDef(where_clause=Some(_), ..) =>
          "function where clause lacks a Rust constraint mapping"
        TopFuncDef(..) => "function has no MoonBit body for project lowering"
        TopExpr(..) => "top-level expression must be a synchronous main"
        TopTest(..) => "test has unsupported parameters, effects or attributes"
        TopLetDef(..) =>
          "declared or attributed global binding cannot be emitted"
        _ => syntax_gap(item.json_repr())
      },
    )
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
    self.refuse(
      (decl.loc.start.lnum, decl.loc.start.cnum),
      "function attribute, cancellation mode or conditional error type has no Rust equivalent",
    )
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
    self.refuse(
      (decl.loc.start.lnum, decl.loc.start.cnum),
      "declared type, type attributes or deriving rules lack project support",
    )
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
    | Record(fields=_, constr_decl=Some(_)) =>
      self.refuse(
        (decl.loc.start.lnum, decl.loc.start.cnum),
        "extensible enum or explicit record constructor cannot be represented",
      )
  }
  @syntax.IterVisitor::visit_TypeDecl(@syntax.IterVisitor::base(self), decl)
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_InterpElem(self, part) {
  match part {
    Literal(repr=_, loc=_) => ()
    Expr(expr~, loc=_) => @syntax.IterVisitor::visit_Expr(self, expr)
    Source(fragment) =>
      if interpolation_expr(
          fragment.source,
          start=(fragment.loc.start.lnum, fragment.loc.start.cnum),
        )
        is Some(parsed) {
        @syntax.IterVisitor::visit_Expr(self, parsed)
      } else {
        self.refuse(
          (fragment.loc.start.lnum, fragment.loc.start.cnum),
          "could not parse interpolation as a single expression",
        )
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
  if !supported && (self.reject is None || self.sites is Some(_)) {
    self.refuse(
      (ty.loc().start.lnum, ty.loc().start.cnum),
      match ty {
        Any(..) => "type hole requires inference"
        Arrow(..) => "effectful function type lacks a Rust call protocol"
        Object(_) => "trait object type has no verified Rust representation"
        _ => "no safe Rust representation for this type"
      },
    )
  }
  @syntax.IterVisitor::visit_Type(@syntax.IterVisitor::base(self), ty)
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_Pattern(self, pat) {
  let issue : String? = match pat {
    Alias(pat=_, alias_=_, loc=_) => None
    Any(loc=_) => None
    Array(pats=_, loc=_) => None
    Constant(c=_, loc=_) => None
    Constraint(pat=_, ty=_, loc=_) => None
    Constr(constr=_, args=_, is_open~, loc=_) =>
      if is_open {
        Some("open constructor pattern is not supported")
      } else {
        None
      }
    ConstrAny(type_name=_, loc=_) =>
      Some("constructor wildcard pattern is not supported")
    ConstrUnknown(type_name=_, loc=_) =>
      Some("unknown constructor pattern is not supported")
    Or(pat1=_, pat2=_, loc=_) => None
    Tuple(pats=_, loc=_) => None
    Var(_) => None
    Record(fields=_, is_closed=_, loc=_) => None
    Map(elems=_, is_closed=_, loc=_) => Some("map pattern is not supported")
    Range(lhs=_, rhs=_, kind=_, loc=_) => Some("range pattern is not supported")
    With(pat=_, bindings=_, loc=_) =>
      Some("pattern with extra bindings is not supported")
    SpecialConstr(binder=_, args=_, loc=_) =>
      Some("special constructor pattern is not supported")
  }
  if issue is Some(problem) {
    self.refuse((pat.loc().start.lnum, pat.loc().start.cnum), problem)
  }
  @syntax.IterVisitor::visit_Pattern(@syntax.IterVisitor::base(self), pat)
}

///|
fn audited_source(
  item : @syntax.Impl,
  reason~ : Ref[String] = Ref(""),
  sites~ : DraftSites? = None,
) -> Bool {
  let audit = SourceAudit::{ reject: None, sites, }
  @syntax.IterVisitor::visit_Impl(audit, item)
  if audit.reject is Some(problem) {
    reason.val = problem
    if sites is None {
      return false
    }
  }
  let evidence = LocalMapProof::{
    owner: None,
    consumed: false,
    reject: None,
    loop_depth: 0,
    sites,
  }
  @syntax.IterVisitor::visit_Impl(evidence, item)
  if evidence.reject is Some(problem) {
    reason.val = problem
    return false
  }
  audit.reject is None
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
    self.refuse(
      (func.loc.start.lnum, func.loc.start.cnum),
      "closure effects require a named adapter",
    )
  }
  for param in parameters {
    match param {
      Positional(binder=_, ty=_) | DiscardPositional(ty=_, loc=_) => ()
      Labelled(binder=_, ty=_)
      | Optional(binder=_, default=_, ty=_)
      | QuestionOptional(binder=_, ty=_) =>
        self.refuse(
          (param.loc().start.lnum, param.loc().start.cnum),
          "closure parameters must be positional",
        )
    }
  }
  @syntax.IterVisitor::visit_Func(@syntax.IterVisitor::base(self), func)
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_ConstrDecl(self, decl) {
  let { name: _, args: _, tag, loc: _, attrs, doc: _, } = decl
  if tag is Some(_) || !attrs.is_empty() {
    self.refuse(
      (decl.loc.start.lnum, decl.loc.start.cnum),
      "constructor tag or attribute would be lost",
    )
  }
  @syntax.IterVisitor::visit_ConstrDecl(@syntax.IterVisitor::base(self), decl)
}

///|
impl @syntax.IterVisitor for SourceAudit with fn visit_FieldDecl(self, field) {
  let { name: _, ty: _, mut_: _, vis: _, loc: _, attrs, doc: _, } = field
  if !attrs.is_empty() {
    self.refuse(
      (field.loc.start.lnum, field.loc.start.cnum),
      "field attribute would be lost",
    )
  }
  @syntax.IterVisitor::visit_FieldDecl(@syntax.IterVisitor::base(self), field)
}

///|
/// A nested write would target the clone emitted for a read. Follow field
/// paths and source grouping so parentheses do not change the decision.
fn indexed_receiver(e : @syntax.Expr) -> Bool {
  match e {
    ArrayGet(..) => true
    Group(expr~, ..) | Constraint(expr~, ..) | Field(record=expr, ..) =>
      indexed_receiver(expr)
    _ => false
  }
}

///|
priv struct BodyRaises {
  mut found : Bool
}

///|
impl @syntax.IterVisitor for BodyRaises with fn visit_Expr(self, e) {
  match e {
    Raise(..) => self.found = true
    Function(..) => ()
    _ => @syntax.IterVisitor::visit_Expr(@syntax.IterVisitor::base(self), e)
  }
}

///|
fn raises_in_body(body : @syntax.Expr) -> Bool {
  let scan = BodyRaises::{ found: false, }
  @syntax.IterVisitor::visit_Expr(scan, body)
  scan.found
}

///|
/// A Map is a reference in the source language. For now require a fresh,
/// typed local binding, scalar payloads, and an observed use at every read.
/// A plain variable occurrence could be an alias, argument or escape.
/// End the Rust lifetime at the first consuming iteration.
priv struct LocalMapProof {
  mut owner : String?
  mut consumed : Bool
  mut reject : String?
  sites : DraftSites?
  mut loop_depth : Int32
}

///|
impl @syntax.IterVisitor for LocalMapProof with fn visit_Type(self, ty) {
  if ty is Name(constr_id={ id: Ident(name="Map") | Dot(id="Map", ..), .. }, ..) {
    self.refuse(
      (ty.loc().start.lnum, ty.loc().start.cnum),
      "Map type escapes the owned local runtime",
    )
  }
  @syntax.IterVisitor::visit_Type(@syntax.IterVisitor::base(self), ty)
}

///|
impl @syntax.IterVisitor for LocalMapProof with fn visit_Expr(self, e) {
  if self.reject is Some(_) && self.sites is None {
    return
  }
  match e {
    Let(
      pattern=Constraint(
        pat=Var(binder),
        ty=Name(constr_id={ id: Ident(name="Map"), .. }, tys~, ..),
        ..
      ),
      expr=init,
      body~,
      ..
    ) => {
      guard self.owner is None &&
        tys
        is More(
          Name(constr_id={ id: Ident(name="String"), .. }, tys=Empty, ..),
          tail=More(
            Name(
              constr_id={ id: Ident(name="Int" | "Int32"), .. },
              tys=Empty,
              ..
            ),
            tail=Empty,
          ),
        ) &&
        (
          init
          is Apply(
            func=Constr(
              constr={ name: { name: "Map", .. }, extra_info: NoExtraInfo, .. },
              ..
            ),
            args=More(
              { kind: Positional, value: Array(exprs=Empty, ..), },
              tail=Empty,
            ),
            ..
          ) ||
          (
            init is Map(elems~, ..) &&
            elems
            .iter()
            .all(fn(pair) {
              pair.key is String(_) && pair.expr is Constant(c=Int(_), ..)
            })
          )
        ) else {
        self.refuse(
          expr_position(e),
          "local Map requires fresh storage and String keys with Int values",
        )
        if self.sites is Some(_) {
          @syntax.IterVisitor::visit_Expr(@syntax.IterVisitor::base(self), e)
        }
        return
      }
      self.owner = Some(binder.name)
      self.consumed = false
      @syntax.IterVisitor::visit_Expr(self, body)
      self.owner = None
      return
    }
    Map(..) | Constr(constr={ name: { name: "Map", .. }, .. }, ..) =>
      self.refuse(
        expr_position(e),
        "Map construction requires a typed local owner",
      )
    Ident(id={ name: Ident(name~), .. }, ..) if self.owner == Some(name) =>
      self.refuse(
        expr_position(e),
        "Map reference can alias or escape its owner",
      )
    ArraySet(
      array=Ident(id={ name: Ident(name~), .. }, ..),
      index=Constant(c=String(_), ..),
      value~,
      ..
    ) if self.owner == Some(name) => {
      if self.consumed {
        self.refuse(expr_position(e), "Map write after consuming iteration")
      }
      @syntax.IterVisitor::visit_Expr(self, value)
      return
    }
    DotApply(
      self=Ident(id={ name: Ident(name~), .. }, ..),
      method_name={ name: "length" | "is_empty", .. },
      args=Empty,
      return_self=false,
      ..
    )
    | DotApply(
      self=Ident(id={ name: Ident(name~), .. }, ..),
      method_name={ name: "get", .. },
      args=More(
        { kind: Positional, value: Constant(c=String(_), ..), },
        tail=Empty,
      ),
      return_self=false,
      ..
    ) if self.owner == Some(name) => {
      if self.consumed {
        self.refuse(expr_position(e), "Map read after consuming iteration")
      }
      return
    }
    ForEach(
      expr=Ident(id={ name: Ident(name~), .. }, ..),
      patterns~,
      body~,
      else_block=None,
      init=Empty,
      continue_block=Empty,
      where_clause=None,
      label=None,
      ..
    ) if self.owner == Some(name) => {
      if self.consumed || self.loop_depth != 0 || patterns.length() != 2 {
        self.refuse(
          expr_position(e),
          "Map iteration must consume the owner once outside a loop with two binders",
        )
      }
      self.consumed = true
      @syntax.IterVisitor::visit_Expr(self, body)
      return
    }
    DotApply(method_name={ name: "copy", .. }, ..) if self.owner is Some(_) =>
      self.refuse(expr_position(e), "Map copy may alias shared state")
    Assign(var_={ name: Ident(name~), .. }, ..) if self.owner == Some(name) =>
      self.refuse(expr_position(e), "Map owner cannot be reassigned")
    Function(..) | LetFn(..) if self.owner is Some(_) =>
      self.refuse(expr_position(e), "closure can capture the local Map owner")
    _ => ()
  }
  let nested = e is (For(..) | ForEach(..) | While(..))
  if nested {
    self.loop_depth += 1
  }
  @syntax.IterVisitor::visit_Expr(@syntax.IterVisitor::base(self), e)
  if nested {
    self.loop_depth -= 1
  }
}

///|
/// A reused spelling would make the ownership certificate ambiguous.
impl @syntax.IterVisitor for LocalMapProof with fn visit_Binder(self, binder) {
  if self.owner == Some(binder.name) {
    self.refuse(
      (binder.loc.start.lnum, binder.loc.start.cnum),
      "Map owner name is shadowed",
    )
  }
}

///|
/// The syntax interface supplies stable variant names. Use only the tag,
/// never a dump of arguments or a slice of the caller's source text.
fn syntax_gap(node : Json) -> String {
  if node is Object(fields) && fields.get("kind") is Some(String(tag)) {
    "no faithful Rust lowering for " + tag
  } else {
    "source expression has no syntax tag"
  }
}

///|
fn SourceAudit::refuse(
  self : SourceAudit,
  position : (Int32, Int32),
  reason : String,
) -> Unit {
  if self.sites is Some(sites) {
    sites.add(position, reason)
  }
  if self.reject is None {
    self.reject = Some(reason)
  }
}

///|
fn LocalMapProof::refuse(
  self : LocalMapProof,
  position : (Int32, Int32),
  reason : String,
) -> Unit {
  if self.sites is Some(sites) {
    sites.add(position, reason)
  }
  if self.reject is None {
    self.reject = Some(reason)
  }
}
