///|
/// A String is not IntoIterator in Rust. Only use chars() when the signature
/// identifies a string. Arrays and maps keep their own iteration protocols.
priv struct ProjectLowering {
  elements : Map[String, String]
  text_arrays : Map[String, Bool]
  char_vectors : Array[String]
  collections : Array[String]
  strings : Array[String]
  context : ProjectContext
  raising : Bool
  error_owner : String?
  string_result : Bool
  owned_tuple : Bool
  maps : Array[String]
  records : Map[String, String]
  slice_used : Ref[Bool]
}

///|
impl @syntax.MapVisitor for ProjectLowering with fn visit_Expr(self, expr) {
  // Check source calls before introducing Rust methods. The rendering
  // dictionary knows spellings, not effects, ownership or receiver types.
  match expr {
    Apply(func=Ident(id={ name: Ident(name~), .. }, ..), args~, loc~) if self.call_issue(
        name, args,
      )
      is Some(reason) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "call \{name}: \{reason}",
        original=expr,
      )
    Apply(func=Ident(id={ name: Dot(pkg~, id~), .. }, ..), args~, loc~) if !(pkg
      is ("env" | "async") &&
      id == "now" &&
      args.is_empty()) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "package call @\{pkg}.\{id}: no verified adapter",
        original=expr,
      )
    // The Json value adapter accepts this pure scalar constructor only.
    Apply(
      func=Method(
        type_name={ name: Ident(name="Json"), .. },
        method_name={ name: "boolean", .. },
        ..
      ),
      args=More(
        { kind: Positional, value: Constant(c=Bool(_), ..), },
        tail=Empty,
      ),
      ..
    ) if !self.context.signatures.contains("Json::boolean") &&
      !self.context.declared_types.contains("Json") => ()
    Apply(
      func=Method(
        type_name={ name: Ident(name=owner), .. },
        method_name={ name: label, .. },
        ..
      ),
      loc~,
      ..
    ) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "static method \{owner}::\{label}: no verified signature and effect mapping",
        original=expr,
      )
    Apply(
      func=Constr(
        constr={
          name: { name: "StringBuilder", .. },
          extra_info: NoExtraInfo,
          ..
        },
        ..
      ),
      args=Empty,
      ..
    ) => ()
    Apply(
      func=Constr(constr={ name: { name: "StringBuilder", .. }, .. }, ..),
      loc~,
      ..
    ) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "StringBuilder: only the zero-argument constructor is supported",
        original=expr,
      )
    Apply(
      func=Method(
        type_name={ name: Dot(pkg~, id~), .. },
        method_name={ name: label, .. },
        ..
      ),
      loc~,
      ..
    ) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "static method @\{pkg}.\{id}::\{label}: no verified adapter",
        original=expr,
      )
    Apply(func=Ident(..) | Constr(..), ..) => ()
    Apply(loc~, ..) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "indirect call: callee effects not proved",
        original=expr,
      )
    DotApply(self=receiver, method_name={ name, .. }, loc~, return_self~, ..) if return_self ||
      !self.safe_method(receiver, name) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        self.method_issue(receiver, name, return_self),
        original=expr,
      )
    ArraySet(array~, loc~, ..) if !self.is_map(array) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "indexed write: only owned local Map updates are proved",
        original=expr,
      )
    ArrayAugmentedSet(loc~, ..) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "compound indexed write: ownership and evaluation order not proved",
        original=expr,
      )
    ArrayGet(array~, loc~, ..) if !self.is_text(array) &&
      !self.is_text(expr) &&
      !(array is Ident(id={ name: Ident(name~), .. }, ..) &&
      (self.maps.contains(name) || self.char_vectors.contains(name))) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "index read: copying the element could break shared ownership",
        original=expr,
      )
    _ => ()
  }
  // A later binding must not inherit evidence used to license an earlier
  // receiver or a declaration with the same spelling.
  match expr {
    LetFn(loc~, ..) | LetAnd(loc~, ..) | Pipe(loc~, ..) | RevPipe(loc~, ..) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "local function or pipe: call effects not proved",
        original=expr,
      )
    // The string specialisations below visit the condition and arm
    // directly. Check their source pattern here, before pushing its facts.
    If(
      cond=Is(pat~, ..)
      | Infix(lhs=Is(pat~, ..), ..)
      | Infix(rhs=Is(pat~, ..), ..),
      loc~,
      ..
    )
    | Let(pattern=pat, loc~, ..)
    | Is(pat~, loc~, ..) if self.shadows(pat) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "pattern shadowing invalidates an outer type or effect proof",
        original=expr,
      )
    Match(cases~, loc~, ..) if cases
      .iter()
      .any(arm => self.shadows(arm.pattern)) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "pattern shadowing invalidates an outer type or effect proof",
        original=expr,
      )
    Try(catch_~, try_else~, loc~, ..) if catch_
      .iter()
      .any(arm => self.shadows(arm.pattern)) ||
      (
        try_else is Some(arms) &&
        arms.iter().any(arm => self.shadows(arm.pattern))
      ) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "pattern shadowing invalidates an outer type or effect proof",
        original=expr,
      )
    ForEach(patterns~, loc~, ..) if patterns.iter().any(p => self.shadows(p)) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "pattern shadowing invalidates an outer type or effect proof",
        original=expr,
      )
    LetMut(binder=b, loc~, ..) if self.bound_name(b.name) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "pattern shadowing invalidates an outer type or effect proof",
        original=expr,
      )
    _ => ()
  }
  // Rust compares strings lexicographically. Only order operands when
  // both lower to a known numeric width or a character comparison.
  match expr {
    Assign(expr=value, loc~, ..) if self.copied_receiver(value) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "assignment may copy an aliased indexed value",
        original=expr,
      )
    DotApply(self=receiver, method_name={ name: "to_string", .. }, loc~, ..) if !self.is_text(
        receiver,
      ) &&
      self.integer_width(receiver) is None &&
      !(receiver is Ident(id={ name: Ident(name~), .. }, ..) &&
      self.records.get(name) is Some("StringBuilder" | "Char")) &&
      !(receiver is Constant(c=Bool(_) | Char(_), ..)) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "to_string: formatter for receiver type not proved",
        original=expr,
      )
    DotApply(self=receiver, method_name={ name: "split", .. }, args~, loc~, ..) if !self.is_text(
        receiver,
      ) ||
      !(args
      is More(
        { kind: Positional, value: Constant(c=String(separator), ..), },
        tail=Empty,
      ) &&
      separator != "") =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "split: requires known text and a non-empty literal separator",
        original=expr,
      )
    _ => ()
  }
  if expr
    is DotApply(
      self=DotApply(self=text, method_name={ name: "iter", .. }, args=Empty, ..) as input,
      method_name={ name: "all" | "any" | "filter" | "map", .. } as method_name,
      args=More(
        {
          kind: Positional,
          value: Function(
            func={
              parameters: More(Positional(binder~, ty=None), tail=Empty),
              ..
            },
            ..
          ),
        } as arg,
        tail=Empty,
      ),
      loc~,
      ..
    ) &&
    self.is_text(text) {
    if self.bound_name(binder.name) {
      return self.unsupported(
        Hole(kind=Incomplete, loc=expr.loc()),
        "character callback shadows an outer binding",
        original=expr,
      )
    }
    let receiver = @syntax.MapVisitor::visit_Expr(self, input)
    let old = self.records.get(binder.name)
    self.records[binder.name] = "Char"
    let callback = @syntax.MapVisitor::visit_Expr(self, arg.value)
    match old {
      None => self.records.remove(binder.name)
      Some(ty) => self.records[binder.name] = ty
    }
    return DotApply(
      self=receiver,
      method_name~,
      args=@list.List([{ ..arg, value: callback, }]),
      return_self=false,
      loc~,
    )
  }
  if expr
    is Infix(
      op={ name: Ident(name="<" | ">" | "<=" | ">="), .. },
      lhs~,
      rhs~,
      loc~,
    ) &&
    !self.proven_order(lhs, rhs) {
    return self.unsupported(
      Hole(kind=Incomplete, loc~),
      "comparison: numeric widths or character ordering not proved",
      original=expr,
    )
  }
  if expr is MultilineString(elems~, loc~) {
    // Normalize every interpolation with the same argument proof as an
    // ordinary string. A missing expression rejects its whole declaration.
    let mut invalid = false
    let lines = elems.map(fn(line) {
      if line is Interp(parts) {
        let item = @syntax.Expr::Interp(elems=parts, loc~)
        if @syntax.MapVisitor::visit_Expr(self, item)
          is Interp(elems=lowered, ..) {
          return @syntax.MultilineStringElem::Interp(lowered)
        }
        invalid = true
      }
      line
    })
    if invalid {
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "multiline interpolation: no verified expression for a fragment",
        original=expr,
      )
    }
    return MultilineString(elems=lines, loc~)
  }
  if expr is Interp(elems~, loc~) {
    for elem in elems {
      let argument = match elem {
        Expr(expr~, ..) => Some(expr)
        Source(src) => interpolation_expr(src.source)
        Literal(..) => None
      }
      if argument is Some(value) &&
        !self.is_text(value) &&
        self.integer_width(value) is None &&
        !(value is Constant(c=Bool(_) | Char(_), ..)) {
        return self.unsupported(
          Hole(kind=Incomplete, loc~),
          "interpolation: scalar or text formatting not proved",
          mapped=@syntax.Expr::Interp(elems=self.lower_fragments(elems), loc~),
          original=expr,
        )
      }
    }
  }
  // Text split yields views, and a declared Array[String] yields strings.
  // Propagate the fact into only the callback, restoring the enclosing facts.
  if expr
    is DotApply(
      self=input,
      method_name={ name: "map" | "all" | "filter", .. } as method_name,
      args=More(
        {
          value: Function(
            func={
              parameters: More(Positional(binder~, ty=None), tail=Empty),
              ..
            },
            ..
          ),
          ..
        } as arg,
        tail=Empty,
      ),
      loc~,
      ..
    ) &&
    (
      self.text_split(input) ||
      (
        input is DotApply(self=raw, method_name={ name: "filter", .. }, ..) &&
        self.text_split(raw)
      ) ||
      (
        input is Ident(id={ name: Ident(name~), .. }, ..) &&
        self.text_arrays.get(name) == Some(true)
      )
    ) {
    if self.bound_name(binder.name) {
      return self.unsupported(
        Hole(kind=Incomplete, loc=expr.loc()),
        "text callback shadows an outer binding",
        original=expr,
      )
    }
    let receiver = @syntax.MapVisitor::visit_Expr(self, input)
    self.strings.push(binder.name)
    let callback = @syntax.MapVisitor::visit_Expr(self, arg.value)
    ignore(self.strings.pop())
    return DotApply(
      self=receiver,
      method_name~,
      args=@list.List([{ ..arg, value: callback, }]),
      return_self=false,
      loc~,
    )
  }
  let map_depth = self.maps.length()
  if expr
    is Let(pattern=Constraint(pat=Var(binder), ty=Name(constr_id~, ..), ..), ..) &&
    constr_id.id is Ident(name="Map") {
    self.maps.push(binder.name)
  }
  match expr {
    DotApply(self=receiver, loc~, ..) if self.copied_receiver(receiver) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "method receiver may be a deep copy of a shared value",
        original=expr,
      )
    ArraySet(array~, loc~, ..) | Mutate(record=array, loc~, ..) if self.copied_receiver(
        array,
      ) =>
      return self.unsupported(
        Hole(kind=Incomplete, loc~),
        "mutation through an indexed alias could lose a write",
        original=expr,
      )
    _ => ()
  }
  if expr
    is Try(
      body=DotApply(
        self=ArrayGetSlice(
          array=Ident(id={ name: Ident(name~), .. }, ..) as value,
          start_index=None,
          end_index=Some(
            DotApply(
              self=DotApply(
                self=Ident(id={ name: Ident(name=other), .. }, ..),
                method_name={ name: "length", .. },
                args=Empty,
                ..
              ),
              method_name={ name: "min", .. },
              args=More({ value: limit, .. }, tail=Empty),
              ..
            ),
          ),
          ..
        ),
        method_name={ name: "to_owned", .. },
        args=Empty,
        ..
      ),
      catch_~,
      try_else~,
      has_try~,
      try_loc~,
      catch_loc~,
      else_loc~,
      loc~,
    ) &&
    name == other {
    self.context.checked_slice_used.val = true
    let body = rust_method(value, "mbt_prefix", [
      @syntax.MapVisitor::visit_Expr(self, limit),
    ])
    let handlers = catch_.map(fn(c) {
      let result = @syntax.MapVisitor::visit_Expr(self, c.body)
      if result is Constant(c=String(_), ..) {
        { ..c, body: rust_method(result, "to_owned", []), }
      } else {
        { ..c, body: result, }
      }
    })
    return Try(
      body~,
      catch_=handlers,
      try_else~,
      has_try~,
      try_loc~,
      catch_loc~,
      else_loc~,
      loc~,
    )
  }
  // A slice of a known string returns a code-unit offset. Limit this
  // fact to the success arm, since another arm may reuse the same name.
  if expr
    is If(
      cond=Infix(
        op={ name: Ident(name="&&"), .. },
        lhs~,
        rhs=Is(expr=value, pat~, loc=cond_loc),
        ..
      ),
      ifso~,
      ifnot~,
      loc~,
    ) &&
    self.is_string_search(value) &&
    search_binder(pat) is Some(name) {
    let check = @syntax.MapVisitor::visit_Expr(self, lhs)
    let input = @syntax.MapVisitor::visit_Expr(self, value)
    let yes = self.with_index(name, ifso)
    let otherwise = ifnot.map(fn(other) {
      @syntax.MapVisitor::visit_Expr(self, other)
    })
    let arm = @syntax.Expr::If(
      cond=Is(expr=input, pat~, loc=cond_loc),
      ifso=yes,
      ifnot=otherwise,
      loc~,
    )
    return If(cond=check, ifso=arm, ifnot=otherwise, loc~)
  }
  if expr
    is If(
      cond=Infix(
        op={ name: Ident(name="&&"), .. } as op,
        lhs=Is(expr=value, pat~, loc=is_loc),
        rhs~,
        loc=cond_loc,
      ),
      ifso~,
      ifnot~,
      loc~,
    ) &&
    self.text_option(value) &&
    search_binder(pat) is Some(name) {
    let input = @syntax.MapVisitor::visit_Expr(self, value)
    self.strings.push(name)
    let guard_ = @syntax.MapVisitor::visit_Expr(self, rhs)
    let yes = @syntax.MapVisitor::visit_Expr(self, ifso)
    ignore(self.strings.pop())
    let no = ifnot.map(fn(other) { @syntax.MapVisitor::visit_Expr(self, other) })
    return If(
      cond=Infix(
        op~,
        lhs=Is(expr=input, pat~, loc=is_loc),
        rhs=guard_,
        loc=cond_loc,
      ),
      ifso=yes,
      ifnot=no,
      loc~,
    )
  }
  if expr is If(cond=Is(expr=value, pat~, loc=cond_loc), ifso~, ifnot~, loc~) &&
    self.text_option(value) &&
    search_binder(pat) is Some(name) {
    let input = @syntax.MapVisitor::visit_Expr(self, value)
    self.strings.push(name)
    let yes = @syntax.MapVisitor::visit_Expr(self, ifso)
    ignore(self.strings.pop())
    let no = ifnot.map(fn(other) { @syntax.MapVisitor::visit_Expr(self, other) })
    return If(cond=Is(expr=input, pat~, loc=cond_loc), ifso=yes, ifnot=no, loc~)
  }
  if expr is If(cond=Is(expr=value, pat~, loc=cond_loc), ifso~, ifnot~, loc~) &&
    self.is_string_search(value) &&
    search_binder(pat) is Some(name) {
    let input = @syntax.MapVisitor::visit_Expr(self, value)
    let yes = self.with_index(name, ifso)
    let no = ifnot.map(fn(other) { @syntax.MapVisitor::visit_Expr(self, other) })
    return If(cond=Is(expr=input, pat~, loc=cond_loc), ifso=yes, ifnot=no, loc~)
  }
  if expr is Match(expr=value, cases~, match_loc~, loc~) &&
    self.is_string_search(value) {
    let input = @syntax.MapVisitor::visit_Expr(self, value)
    let arms = cases.map(fn(arm) {
      if search_binder(arm.pattern) is Some(name) {
        { ..arm, body: self.with_index(name, arm.body), }
      } else {
        { ..arm, body: @syntax.MapVisitor::visit_Expr(self, arm.body), }
      }
    })
    return Match(expr=input, cases=arms, match_loc~, loc~)
  }
  if self.is_string_search(expr) &&
    expr is DotApply(self=receiver, args=More(arg, tail=Empty), loc~, ..) {
    self.slice_used.val = true
    let value = @syntax.MapVisitor::visit_Expr(self, receiver)
    let needle = @syntax.MapVisitor::visit_Expr(self, arg.value)
    return Apply(
      func=Ident(id={ name: Ident(name="mbt_string_find"), loc, }, loc~),
      args=@list.List([
        { kind: Positional, value: rust_method(value, "as_str", []), },
        {
          kind: Positional,
          value: if needle is Constant(c=String(_), ..) {
            needle
          } else {
            rust_method(needle, "as_str", [])
          },
        },
      ]),
      loc~,
    )
  }
  let char_depth = self.char_vectors.length()
  if expr
    is Let(
      pattern=Var(binder),
      expr=DotApply(
        method_name={ name: "collect", .. },
        self=DotApply(
          method_name={ name: "filter", .. },
          self=DotApply(
            self=Ident(id={ name: Ident(name~), .. }, ..),
            method_name={ name: "iter", .. },
            ..
          ),
          ..
        ),
        ..
      ),
      ..
    ) &&
    self.strings.contains(name) {
    self.char_vectors.push(binder.name)
  }
  let collection_depth = self.collections.length()
  if expr
    is Let(
      pattern=Var(binder),
      expr=Array(..)
      | DotApply(method_name={ name: "collect", .. }, ..),
      ..
    ) {
    self.collections.push(binder.name)
  }
  if expr
    is Let(
      pattern=Var(binder),
      expr=Apply(func=Ident(id={ name: Ident(name~), .. }, ..), ..),
      ..
    ) &&
    self.context.collection_funcs.contains(name) {
    self.collections.push(binder.name)
  }
  let string_depth = self.strings.length()
  if expr is LetMut(binder~, expr=input, ..) && self.is_text(input) {
    self.strings.push(binder.name)
  }
  if expr is Let(pattern=Var(binder), expr=value, ..) &&
    (
      self.is_text(value) ||
      (
        value is Ident(id={ name: Ident(name=other), .. }, ..) &&
        self.strings.contains(other)
      ) ||
      value is Constant(c=String(_), ..) ||
      value
      is DotApply(
        method_name={
          name: "to_owned"
          | "to_string"
          | "trim"
          | "trim_start"
          | "trim_end",
          ..
        },
        ..
      ) ||
      (
        value is Apply(func=Ident(id={ name: Ident(name~), .. }, ..), ..) &&
        self.context.string_funcs.contains(name)
      )
    ) {
    self.strings.push(binder.name)
  }
  // Keep the numeric fact lexical. A shadowing nonnumeric binder must
  // not reuse an outer proof for an operation on a different type.
  let text_binding = match expr {
    Let(pattern=Var(binder), expr=value, ..)
    | LetMut(binder~, expr=value, ..) =>
      Some(
        (
          binder.name,
          self.text_arrays.get(binder.name),
          self.collects_strings(value) ||
          (
            value is Apply(func=Ident(id={ name: Ident(name~), .. }, ..), ..) &&
            self.context.text_collections.contains(name)
          ),
        ),
      )
    _ => None
  }
  if text_binding is Some((name, _, is_strings)) {
    self.text_arrays[name] = is_strings
  }
  let binding_fact = match expr {
    Let(pattern=Var(binder), expr=value, ..)
    | LetMut(binder~, expr=value, ..) =>
      Some(
        (
          binder.name,
          if value is Array(exprs=Empty, ..) {
            Some("$fresh_vec")
          } else if self.text_option(value) {
            Some("$text_option")
          } else if value
            is Apply(
              func=Constr(
                constr={
                  name: { name: "StringBuilder", .. },
                  extra_info: NoExtraInfo,
                  ..
                },
                ..
              ),
              args=Empty,
              ..
            ) {
            Some("StringBuilder")
          } else if self.copied_receiver(value) {
            Some("$indexed")
          } else {
            self.integer_width(value)
          },
        ),
      )
    _ => None
  }
  let previous_type = if binding_fact is Some((name, width)) {
    let old = self.records.get(name)
    self.records[name] = width.unwrap_or("")
    old
  } else {
    None
  }
  let loop_types = []
  if expr is ForEach(expr=input, patterns=More(Var(b), tail=Empty), ..) {
    let kind = match input {
      Ident(id={ name: Ident(name~), .. }, ..) if self.elements.contains(name) =>
        self.elements[name]
      Array(exprs~, ..) if !exprs.is_empty() &&
        exprs.iter().all(x => x is Constant(c=String(_), ..)) => "String"
      _ if self.is_text(input) => "Char"
      _ => ""
    }
    loop_types.push((b.name, self.records.get(b.name), Some(kind)))
    self.records[b.name] = kind
  }
  // The local-map proof only licenses String/Int entries. Restore both
  // facts at the end of the scope so they cannot type a later formatting call.
  if expr
    is ForEach(
      expr=Ident(id={ name: Ident(name~), .. }, ..),
      patterns=More(Var(key), tail=More(Var(value), tail=Empty)),
      ..
    ) &&
    self.maps.contains(name) {
    loop_types.push((key.name, self.records.get(key.name), Some("String")))
    loop_types.push((value.name, self.records.get(value.name), Some("Int")))
    self.records[key.name] = "String"
    self.records[value.name] = "Int"
  }
  if expr is For(binders~, ..) {
    for pair in binders {
      let (binder, initial) = pair
      loop_types.push(
        (
          binder.name,
          self.records.get(binder.name),
          self.integer_width(initial),
        ),
      )
    }
    for fact in loop_types {
      let (name, _, width) = fact
      self.records[name] = width.unwrap_or("")
    }
  }
  let mapped = @syntax.MapVisitor::visit_Expr(
    @syntax.MapVisitor::base(self),
    expr,
  )
  for fact in loop_types {
    let (name, old, _) = fact
    match old {
      Some(ty) => self.records[name] = ty
      None => self.records.remove(name)
    }
  }
  if binding_fact is Some((name, _)) {
    match previous_type {
      Some(ty) => self.records[name] = ty
      None => self.records.remove(name)
    }
  }
  if text_binding is Some((name, previous, _)) {
    match previous {
      None => self.text_arrays.remove(name)
      Some(old) => self.text_arrays[name] = old
    }
  }
  while self.maps.length() > map_depth {
    ignore(self.maps.pop())
  }
  while self.char_vectors.length() > char_depth {
    ignore(self.char_vectors.pop())
  }
  while self.collections.length() > collection_depth {
    ignore(self.collections.pop())
  }
  while self.strings.length() > string_depth {
    ignore(self.strings.pop())
  }
  match mapped {
    Assign(var_~, expr=rhs, augmented_by=Some(op), loc~) if op.name
      is Ident(name="+" | "-" | "*") => {
      // Only a local variable can be read twice for assignment without
      // duplicating evaluation of a field receiver or an array subscript.
      let lhs = @syntax.Expr::Ident(id=var_, loc~)
      let update = @syntax.Expr::Infix(op~, lhs~, rhs~, loc~)
      Assign(var_~, expr=self.lower_arithmetic(update), augmented_by=None, loc~)
    }
    Let(
      pattern=Constraint(
        pat=Var(binder),
        ty=Name(constr_id={ id: Ident(name="MbtMap"), .. }, ..) as ty,
        ..
      ),
      expr=init,
      body~,
      loc~,
    ) => LetMut(binder~, ty=Some(ty), expr=init, body~, loc~)
    Infix(..) => self.lower_arithmetic(mapped)
    DotApply(
      self=Ident(id={ name: Ident(name~), .. }, ..) as value,
      method_name={ name: "all", .. },
      args~,
      ..
    ) if self.char_vectors.contains(name) =>
      rust_method(
        rust_method(rust_method(value, "iter", []), "cloned", []),
        "all",
        args.iter().map(a => a.value).collect(),
      )
    DotApply(
      self=input,
      method_name={ name: "contains", .. },
      args=More(
        {
          value: DotApply(method_name={ name: "to_string", .. }, ..) as text_arg,
          ..
        },
        tail=Empty,
      ),
      ..
    ) => rust_method(input, "contains", [rust_method(text_arg, "as_str", [])])
    DotApply(self=input, method_name={ name: "iter", .. }, args=Empty, ..) if input
      is Ident(id={ name: Ident(name~), .. }, ..) &&
      self.strings.contains(name) => rust_method(input, "chars", [])
    DotApply(
      self=input,
      method_name={ name: "trim" | "trim_start" | "trim_end" as trim, .. },
      args=Empty,
      return_self=false,
      loc~,
    ) =>
      rust_method(input, "$" + trim, [
        @syntax.Expr::Constant(c=String("\\t\\n\\r "), loc~),
      ])
    DotApply(
      self=input,
      method_name={ name: "trim" | "trim_start" | "trim_end" as trim, .. },
      args=More({ kind: Labelled({ name: "chars", .. }), value, }, tail=Empty),
      ..
    ) => rust_method(input, "$" + trim, [value])
    Tuple(exprs~, loc~) if self.owned_tuple =>
      Tuple(
        exprs=exprs.map(fn(e) {
          if e is Constant(c=String(_), ..) {
            rust_method(e, "to_owned", [])
          } else {
            e
          }
        }),
        loc~,
      )
    ArrayGet(
      array=Ident(id={ name: Ident(name~), .. }, ..) as value,
      index~,
      ..
    ) if self.strings.contains(name) => rust_method(value, "$unit", [index])
    Mutate(
      record=Ident(id={ name: Ident(name~), .. }, ..) as receiver,
      accessor=Label(label),
      field=Constant(c=String(_), ..) as value,
      augmented_by=None,
      loc~,
    ) if self.records.contains(name) &&
      self.context.string_fields.contains((self.records[name], label.name)) =>
      Mutate(
        record=receiver,
        accessor=Label(label),
        field=rust_method(value, "to_owned", []),
        augmented_by=None,
        loc~,
      )
    Apply(
      func=Ident(id={ name: Dot(pkg="async" | "env", id="now"), .. }, ..),
      args~,
      loc~,
    ) if args.is_empty() => {
      self.context.clock_used.val = true
      Apply(
        func=Ident(id={ name: Ident(name="mbt_now_ms"), loc, }, loc~),
        args~,
        loc~,
      )
    }
    Let(
      pattern=Constraint(pat=Var(binder), ty=Name(constr_id~, ..) as ty, ..),
      expr=Array(exprs=Empty, ..) as init,
      body~,
      loc~,
    ) if constr_id.id is Ident(name="Array") =>
      LetMut(binder~, ty=Some(ty), expr=init, body~, loc~)
    If(
      cond=Infix(
        op={ name: Ident(name="&&"), .. },
        lhs~,
        rhs=Is(..) as bound,
        ..
      ),
      ifso~,
      ifnot=None,
      loc~,
    ) => {
      let inside = @syntax.Expr::If(cond=bound, ifso~, ifnot=None, loc~)
      If(cond=lhs, ifso=inside, ifnot=None, loc~)
    }
    Match(expr~, cases~, match_loc~, loc~) if cases
      .iter()
      .any(fn(arm) { arm.body is Constant(c=String(_), ..) }) => {
      let owned = cases.map(fn(arm) {
        if arm.body is Constant(c=String(_), ..) {
          { ..arm, body: rust_method(arm.body, "to_owned", []), }
        } else {
          arm
        }
      })
      Match(expr~, cases=owned, match_loc~, loc~)
    }
    Let(
      pattern~,
      expr=Infix(
        op={ name: Ident(name="&&"), .. },
        lhs=Is(..) as guard_,
        rhs~,
        loc~,
      ),
      body~,
      loc=outer,
    ) => {
      let bound_test = @syntax.Expr::If(
        cond=guard_,
        ifso=rhs,
        ifnot=Some(Constant(c=Bool(false), loc~)),
        loc~,
      )
      Let(pattern~, expr=bound_test, body~, loc=outer)
    }
    Return(return_value=Some(Constant(c=String(_), ..) as value), loc~) if self.string_result &&
      !self.raising =>
      Return(return_value=Some(rust_method(value, "to_owned", [])), loc~)
    ArrayGetSlice(
      array=Constant(c=String(_), ..) as literal,
      start_index=None,
      end_index=None,
      ..
    ) => literal
    Apply(
      func=Constr(
        constr={ name: { name: "Map", .. }, extra_info: NoExtraInfo, .. },
        ..
      ),
      args=More({ value: Array(exprs=Empty, ..), .. }, tail=Empty),
      loc~,
    ) => {
      self.context.map_used.val = true
      Apply(
        func=Ident(id={ name: Dot(pkg="MbtMap", id="new"), loc, }, loc~),
        args=@list.List([]),
        loc~,
      )
    }
    Map(elems~, loc~) => {
      self.context.map_used.val = true
      let pairs = elems.map(fn(e) {
        let key = @syntax.Expr::Constant(c=e.key, loc=e.key_loc)
        let owned = if e.key is String(_) {
          rust_method(key, "to_owned", [])
        } else {
          key
        }
        @syntax.Expr::Tuple(exprs=@list.List([owned, e.expr]), loc=e.loc)
      })
      let entries = @syntax.Expr::Array(exprs=pairs, is_iter=false, loc~)
      Apply(
        func=Ident(id={ name: Dot(pkg="MbtMap", id="from"), loc, }, loc~),
        args=@list.List([{ kind: Positional, value: entries, }]),
        loc~,
      )
    }
    ArraySet(array~, index~, value~, ..) if self.is_map(array) => {
      let key = if index is Constant(c=String(_), ..) {
        rust_method(index, "to_owned", [])
      } else {
        index
      }
      rust_method(array, "set", [key, value])
    }
    Field(record=_, accessor=Label(label), loc~) if self.context.map_fields.contains(
        label.name,
      ) =>
      self.unsupported(
        Hole(kind=Incomplete, loc~),
        "Map field may escape its local owner",
        mapped~,
      )
    ArraySet(array=Field(..), loc~, ..) =>
      self.unsupported(
        Hole(kind=Incomplete, loc~),
        "indexed write through a field may lose shared state",
        mapped~,
      )
    Field(
      record=Ident(id={ name: Ident(name~), .. }, ..) as receiver,
      accessor=Label(label),
      loc~,
    ) if self.records.contains(name) &&
      self.context.owned_fields.contains((self.records[name], label.name)) =>
      rust_method(
        Field(record=receiver, accessor=Label(label), loc~),
        "clone",
        [],
      )
    DotApply(
      self=Ident(id={ name: Ident(name~), .. }, ..) as input,
      method_name={ name: "get", .. },
      args~,
      ..
    ) if self.maps.contains(name) =>
      rust_method(input, "get", args.iter().map(arg => arg.value).collect())
    DotApply(
      self=input,
      method_name={ name: "unwrap_or", .. },
      args=More(
        {
          value: ArrayGetSlice(array~, start_index=None, end_index=None, ..),
          ..
        },
        tail=Empty,
      ),
      ..
    ) => rust_method(input, "unwrap_or", [rust_method(array, "as_str", [])])
    Apply(func=Ident(id={ name: Ident(name~), .. }, ..) as func, args~, loc~) => {
      let types = self.context.function_params.get(name).unwrap_or([])
      let mut index = 0
      let lowered = args.map(fn(arg) {
        let i = index
        index += 1
        if i < types.length() &&
          types[i] == "String" &&
          self.context.external_decls.contains(name) &&
          arg.value is Constant(c=String(_), ..) {
          arg
        } else if i < types.length() &&
          types[i] == "Json" &&
          self.context.external_decls.contains(name) {
          // Json adapters borrow the source value for the duration of the
          // call. A generic clone here would silently sever shared containers.
          { ..arg, value: rust_method(arg.value, "$borrow", []), }
        } else if arg.value is Ident(id={ name: Ident(name=param), .. }, ..) &&
          (
            self.strings.contains(param) ||
            self.records.get(param) == Some("String")
          ) {
          { ..arg, value: rust_method(arg.value, "clone", []), }
        } else if i < types.length() &&
          types[i] == "String" &&
          arg.value is Constant(c=String(_), ..) {
          { ..arg, value: rust_method(arg.value, "to_owned", []), }
        } else {
          arg
        }
      })
      Apply(func~, args=lowered, loc~)
    }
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
      if self.error_owner == Some(owner) {
        return Raise(err_value=variant, loc~)
      }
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
        let converted = fields.map(fn(field) {
          if field.expr is Constant(c=String(_), ..) &&
            self.context.string_fields.contains((owner, field.label.name)) {
            { ..field, expr: rust_method(field.expr, "to_owned", []), }
          } else {
            field
          }
        })
        Record(
          type_name=Some({ name: Ident(name=owner), is_object: false, loc, }),
          fields=converted,
          trailing~,
          loc~,
        )
      } else {
        mapped
      }
    }
    ArrayGet(array~, index~, loc~) =>
      DotApply(
        self=ArrayGet(
          array~,
          index=if self.integer_width(index) == Some("i32") {
            rust_method(index, "$usize", [])
          } else {
            index
          },
          loc~,
        ),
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
      self=input,
      method_name={ name: "length", .. },
      args~,
      return_self=false,
      ..
    ) if args.is_empty() &&
      (
        self.is_text(input) ||
        (
          input
          is DotApply(
            self=Field(
              record=Ident(id={ name: Ident(name=owner), .. }, ..),
              accessor=Label(key),
              ..
            ),
            method_name={ name: "clone", .. },
            ..
          ) &&
          self.records.contains(owner) &&
          self.context.string_fields.contains((self.records[owner], key.name))
        ) ||
        (
          input is Ident(id={ name: Ident(name~), .. }, ..) &&
          self.strings.contains(name)
        )
      ) =>
      rust_method(
        rust_method(rust_method(input, "encode_utf16", []), "count", []),
        "$i32",
        [],
      )
    DotApply(
      self=Ident(id={ name: Ident(name~), .. }, ..) as receiver,
      method_name={ name: "length", .. },
      args=Empty,
      return_self=false,
      ..
    ) if self.collections.contains(name) ||
      self.maps.contains(name) ||
      self.records.get(name)
      is Some("Array" | "ArrayView" | "Bytes" | "BytesView") =>
      rust_method(rust_method(receiver, "len", []), "$i32", [])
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
          { kind: Positional, value: rust_method(start, "$usize", []), },
          { kind: Positional, value: rust_method(end, "$usize", []), },
        ]),
        loc~,
      )
    }
    Interp(elems~, loc~) => {
      let parts = self.lower_fragments(elems)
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
  let maps = []
  let elements : Map[String, String] = Map([])
  let records : Map[String, String] = Map([])
  if item is TopFuncDef(fun_decl~, ..) && fun_decl.decl_params is Some(params) {
    for param in params {
      if param
        is Positional(
          binder~,
          ty=Some(
            Name(
              constr_id={ id: Ident(name="Array"), .. },
              tys=More(
                Name(constr_id={ id: Ident(name=ty), .. }, ..),
                tail=Empty,
              ),
              ..
            ),
          ),
        ) &&
        ty is ("String" | "Char" | "Int" | "Bool") {
        elements[binder.name] = ty
      }
      if param is Positional(binder~, ty=Some(Name(constr_id~, ..))) &&
        constr_id.id is Ident(name="String") {
        strings.push(binder.name)
      }
      if param is Positional(binder~, ty=Some(Name(constr_id~, ..))) &&
        constr_id.id is Ident(name~) {
        if name == "Map" {
          maps.push(binder.name)
        }
        records[binder.name] = name
      }
    }
  }
  let raising = item
    is TopFuncDef(
      fun_decl={ error_type: DefaultErrorType(..) | ErrorType(..), .. },
      ..
    )
  let visitor = ProjectLowering::{
    collections: [],
    elements,
    text_arrays: Map([]),
    char_vectors: [],
    strings,
    maps,
    records,
    slice_used: context.slice_used,
    context,
    raising,
    error_owner: if item
      is TopFuncDef(
        fun_decl={
          error_type: ErrorType(ty=Name(constr_id={ id: Ident(name~), .. }, ..)),
          ..
        },
        ..
      ) {
      Some(name)
    } else {
      None
    },
    owned_tuple: item
    is TopFuncDef(
      fun_decl={ return_type: Some(Option(ty=Tuple(..), ..) | Tuple(..)), .. },
      ..
    ),
    string_result: item
    is TopFuncDef(
      fun_decl={
        return_type: Some(Name(constr_id={ id: Ident(name="String"), .. }, ..)),
        ..
      },
      ..
    ),
  }
  @syntax.MapVisitor::visit_Impl(visitor, item)
}

///|
fn ProjectLowering::lower_fragments(
  self : ProjectLowering,
  elems : @list.List[@syntax.InterpElem],
) -> @list.List[@syntax.InterpElem] {
  elems.map(fn(elem) {
    if elem is Source(src) {
      if interpolation_expr(src.source, start=(src.loc.start.lnum, src.loc.start.cnum)) is Some(expr) {
        return @syntax.InterpElem::Expr(
          expr=@syntax.MapVisitor::visit_Expr(self, expr),
          loc=src.loc,
        )
      }
    }
    elem
  })
}

///|
/// The syntax parser keeps interpolations as source fragments. Parse one
/// expression in a function context and reject extra declarations.
fn interpolation_expr(source : String, start~ : (Int, Int) = (1, 0)) -> @syntax.Expr? {
  let (line, offset) = start
  let prefix = "fn f(){"
  let padding = (offset - prefix.length() - line + 1).max(0)
  let (parsed, errors) = @moonbitlang/parser.parse_string(
    prefix + "\n".repeat(line - 1) + " ".repeat(padding) + source + " }",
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
  checked_slice_used : Ref[Bool]
  clock_used : Ref[Bool]
  map_used : Ref[Bool]
  text_collections : Array[String]
  collection_funcs : Array[String]
  string_funcs : Array[String]
  string_fields : Map[(String, String), Bool]
  map_fields : Map[String, Bool]
  owned_fields : Map[(String, String), Bool]
  external_decls : Map[String, Bool]
  declared_types : Map[String, Bool]
  signatures : Map[String, @syntax.FunDecl]
  reason : Ref[String]
  sites : DraftSites?
  function_params : Map[String, Array[String]]
  records : Array[(String, Array[String])]
  unit_errors : Map[String, String]
  slice_used : Ref[Bool]
}

///|
fn project_context(impls : @syntax.Impls) -> ProjectContext {
  let records = []
  let declared_types : Map[String, Bool] = Map([])
  let collection_funcs = []
  let string_funcs = []
  let string_fields : Map[(String, String), Bool] = Map([])
  let map_fields : Map[String, Bool] = Map([])
  let owned_fields : Map[(String, String), Bool] = Map([])
  let function_params : Map[String, Array[String]] = Map([])
  let unit_errors : Map[String, String] = Map([])
  for item in impls {
    if item is TopFuncDef(fun_decl~, ..) &&
      fun_decl.return_type is Some(Name(constr_id~, ..)) &&
      constr_id.id is Ident(name="String") {
      string_funcs.push(fun_decl.name.name)
    }
    if item is TopFuncDef(fun_decl~, ..) &&
      fun_decl.return_type is Some(Name(constr_id~, ..)) &&
      constr_id.id is Ident(name="Array" | "ArrayView" | "Bytes" | "BytesView") {
      collection_funcs.push(fun_decl.name.name)
    }
    if item is TopFuncDef(fun_decl~, ..) && fun_decl.decl_params is Some(params) {
      function_params[fun_decl.name.name] = params
        .iter()
        .map(fn(p) {
          if p is Positional(ty=Some(Name(constr_id~, ..)), ..) &&
            constr_id.id is Ident(name~) {
            name
          } else {
            ""
          }
        })
        .collect()
    }
    if item is TopTypeDef(decl) {
      declared_types[decl.tycon] = true
      if decl.components is Record(fields~, ..) {
        for field in fields {
          if field.ty is Name(constr_id~, ..) &&
            constr_id.id is Ident(name="String") {
            string_fields[(decl.tycon, field.name.label)] = true
          }
          if field.ty is Name(constr_id~, ..) &&
            constr_id.id is Ident(name="Map") {
            map_fields[field.name.label] = true
          }
          if field.ty is Name(constr_id~, ..) &&
            constr_id.id is Ident(name="String") {
            owned_fields[(decl.tycon, field.name.label)] = true
          }
        }
      }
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
  {
    records,
    unit_errors,
    slice_used: Ref(false),
    checked_slice_used: Ref(false),
    clock_used: Ref(false),
    map_used: Ref(false),
    owned_fields,
    map_fields,
    string_fields,
    text_collections: [],
    collection_funcs,
    string_funcs,
    declared_types,
    external_decls: Map([]),
    signatures: Map([]),
    reason: Ref(""),
    sites: None,
    function_params,
  }
}

///|
/// Wrap the last value of a raising declaration, not a whole block that
/// contains an early return or a loop.
fn wrap_tail(expr : @syntax.Expr, raising : Bool) -> @syntax.Expr {
  match expr {
    Let(pattern~, expr~, body~, loc~) =>
      Let(pattern~, expr~, body=wrap_tail(body, raising), loc~)
    LetMut(binder~, ty~, expr~, body~, loc~) =>
      LetMut(binder~, ty~, expr~, body=wrap_tail(body, raising), loc~)
    Sequence(exprs~, last_expr~, loc~) =>
      Sequence(exprs~, last_expr=wrap_tail(last_expr, raising), loc~)
    If(cond~, ifso~, ifnot=Some(other), loc~) if !raising =>
      If(
        cond~,
        ifso=wrap_tail(ifso, raising),
        ifnot=Some(wrap_tail(other, raising)),
        loc~,
      )
    Raise(..) | Return(..) => expr
    Constant(c=String(_), ..) if !raising => rust_method(expr, "to_owned", [])
    _ if !raising => expr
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
  if (self.raising || self.string_result) && mapped is DeclBody(expr~) {
    DeclBody(expr=wrap_tail(expr, self.raising))
  } else {
    mapped
  }
}

///|
fn rust_method(
  input : @syntax.Expr,
  method_id : String,
  args : Array[@syntax.Expr],
) -> @syntax.Expr {
  let loc = input.loc()
  let values : Array[@syntax.Argument] = args.map(value => {
    kind: Positional,
    value,
  })
  DotApply(
    self=input,
    method_name={ name: method_id, loc, },
    args=@list.List(values[:]),
    return_self=false,
    loc~,
  )
}

///|
fn ProjectLowering::is_map(self : ProjectLowering, expr : @syntax.Expr) -> Bool {
  match expr {
    Ident(id={ name: Ident(name~), .. }, ..) => self.maps.contains(name)
    _ => false
  }
}

///|
impl @syntax.MapVisitor for ProjectLowering with fn visit_Type(self, ty) {
  let mapped = @syntax.MapVisitor::visit_Type(
    @syntax.MapVisitor::base(self),
    ty,
  )
  match mapped {
    Name(constr_id={ id: Ident(name="Map"), .. } as cid, tys~, loc~) => {
      self.context.map_used.val = true
      Name(constr_id={ ..cid, id: Ident(name="MbtMap"), }, tys~, loc~)
    }
    _ => mapped
  }
}

///|
/// The syntax-only printer appends the update after the loop body and the
/// nobreak value after the loop. A jump can skip or wrongly enter that code.
priv struct ProjectAudit {
  sites : DraftSites?
  mut reject : String?
  mut breaks : Int32
  mut continues : Int32
}

///|
impl @syntax.IterVisitor for ProjectAudit with fn visit_Expr(self, expr) {
  let before_break = self.breaks
  let before_continue = self.continues
  @syntax.IterVisitor::visit_Expr(@syntax.IterVisitor::base(self), expr)
  // The renderer can replace an entire loop or handler. Visit the source
  // children first, so even gaps nested inside that omitted body are listed.
  if self.sites is Some(sites) &&
    expr is (For(..) | While(..) | Try(..) | Break(..) | Continue(..)) &&
    plan_control(expr).node is Unsupported(problem) {
    sites.add(expr_position(expr), problem)
  }
  match expr {
    // String slices were replaced by UTF-16 helpers during lowering. A
    // remaining slice has no proven Rust index width or ownership policy.
    ArrayGetSlice(..) =>
      self.refuse(
        expr_position(expr),
        "slice: no proved UTF-16 offsets or ownership",
      )
    Hole(..) =>
      self.refuse(
        expr_position(expr),
        "expression has no complete target representation",
      )
    Infix(op={ name: Ident(name="%"), .. }, rhs=Constant(c=Int(digits), ..), ..) if !digits.is_empty() &&
      digits.iter().all(fn(c) { c >= '0' && c <= '9' }) &&
      digits.iter().any(fn(c) { c != '0' }) => ()
    Infix(op={ name: Ident(name="<<" | ">>"), .. }, ..) =>
      self.refuse(expr_position(expr), "shift count is not proved in range")
    Infix(op={ name: Ident(name="/" | "%"), .. }, ..) =>
      self.refuse(
        expr_position(expr),
        "division or remainder: exceptional operands not excluded",
      )
    Assign(augmented_by=Some(_), ..) | Mutate(augmented_by=Some(_), ..) =>
      self.refuse(
        expr_position(expr),
        "compound update: target width or evaluation order not proved",
      )
    Infix(op={ name: Ident(name="+"), .. }, ..) =>
      self.refuse(
        expr_position(expr),
        "operator +: operands not proved to be integers of one width; text concatenation is unsupported",
      )
    Infix(op={ name: Ident(name="-" | "*"), .. }, ..) =>
      self.refuse(
        expr_position(expr),
        "arithmetic: no common width for wrapping operation",
      )
    Break(label~, ..) => {
      self.breaks += 1
      if label is Some(_) {
        self.refuse(
          expr_position(expr),
          "break label has no supported Rust target",
        )
      }
    }
    Continue(..) => self.continues += 1
    For(continue_block~, for_else~, where_clause~, label~, ..) =>
      if (!continue_block.is_empty() && self.continues > before_continue) ||
        (for_else is Some(_) && self.breaks > before_break) ||
        where_clause is Some(_) ||
        label is Some(_) {
        self.refuse(
          expr_position(expr),
          "for loop: continue step, else exit or label cannot be preserved",
        )
      }
    ForEach(init~, continue_block~, else_block~, where_clause~, label~, ..) =>
      if !init.is_empty() ||
        !continue_block.is_empty() ||
        (else_block is Some(_) && self.breaks > before_break) ||
        where_clause is Some(_) ||
        label is Some(_) {
        self.refuse(
          expr_position(expr),
          "foreach: unsupported initialisation, continuation, else or label",
        )
      }
    While(while_else~, label~, ..) =>
      if label is Some(_) ||
        (while_else is Some(_) && self.breaks > before_break) {
        self.refuse(
          expr_position(expr),
          "while: labelled control or break before else",
        )
      }
    DotApply(method_name={ name: "length", .. }, ..) =>
      self.refuse(
        expr_position(expr),
        "length: receiver size protocol not proved",
      )
    DotApply(
      method_name={ name: "trim" | "trim_start" | "trim_end", .. },
      args=More({ kind: Labelled({ name: "chars", .. }), .. }, tail=Empty),
      return_self=false,
      ..
    ) => ()
    DotApply(
      method_name={ name: "replace" | "replace_all", .. },
      args=More(
        { kind: Labelled({ name: "old", .. }), .. },
        tail=More({ kind: Labelled({ name: "new", .. }), .. }, tail=Empty),
      ),
      return_self=false,
      ..
    ) => ()
    Apply(args~, ..) | DotApply(args~, ..) =>
      for arg in args {
        if !(arg.kind is Positional) {
          self.refuse(
            expr_position(expr),
            "call: labelled argument not resolved to parameter order",
          )
        }
      }
    _ => ()
  }
}

///|
fn project_rejection(
  item : @syntax.Impl,
  sites~ : DraftSites? = None,
) -> String? {
  let audit = ProjectAudit::{ sites, reject: None, breaks: 0, continues: 0, }
  @syntax.IterVisitor::visit_Impl(audit, item)
  audit.reject
}

///|
/// Map only evidence from literals, typed parameters, simple aliases
/// and earlier intrinsic calls. Do not select a width based on return type.
fn ProjectLowering::integer_width(
  self : ProjectLowering,
  e : @syntax.Expr,
) -> String? {
  match e {
    DotApply(method_name={ name: "$i32" | "to_int", .. }, args=Empty, ..) =>
      Some("i32")
    DotApply(
      method_name={ name: "unwrap_or", .. },
      args=More(arg, tail=Empty),
      ..
    ) => self.integer_width(arg.value)
    DotApply(
      self=Ident(id={ name: Ident(name~), .. }, ..),
      method_name={ name: "length", .. },
      args=Empty,
      ..
    ) if self.strings.contains(name) ||
      self.collections.contains(name) ||
      self.maps.contains(name) => Some("i32")
    If(cond=Is(expr=value, pat~, ..), ifso~, ifnot=Some(other), ..) if self.is_string_search(
        value,
      ) &&
      search_binder(pat) is Some(name) &&
      self.integer_width(other) == Some("i32") =>
      self.integer_width(self.with_index(name, ifso))
    Match(expr=value, cases~, ..) if self.is_string_search(value) &&
      !cases.is_empty() &&
      cases
      .iter()
      .all(fn(arm) {
        if search_binder(arm.pattern) is Some(name) {
          self.integer_width(self.with_index(name, arm.body)) == Some("i32")
        } else {
          self.integer_width(arm.body) == Some("i32")
        }
      }) => Some("i32")
    DotApply(self=receiver, method_name={ name: "length", .. }, args=Empty, ..) if self.is_text(
        receiver,
      ) => Some("i32")
    Group(expr~, ..) => self.integer_width(expr)
    Infix(op={ name: Ident(name="+" | "-" | "*"), .. }, lhs~, rhs~, ..) => {
      let left = self.integer_width(lhs)
      if left == self.integer_width(rhs) {
        left
      } else {
        None
      }
    }
    If(ifso~, ifnot=Some(other), ..) => {
      let a = self.integer_width(ifso)
      if a == self.integer_width(other) {
        a
      } else {
        None
      }
    }
    DotApply(
      self=receiver,
      method_name={ name: "min" | "max", .. },
      args=More(a, tail=Empty),
      ..
    ) => {
      let width = self.integer_width(receiver)
      if width == self.integer_width(a.value) {
        width
      } else {
        None
      }
    }
    Constant(c=Int(_), ..) => Some("i32")
    Constant(c=UInt(_), ..) => Some("u32")
    Constant(c=Int64(_), ..) => Some("i64")
    Constant(c=UInt64(_), ..) => Some("u64")
    Ident(id={ name: Ident(name~), .. }, ..) =>
      match self.records.get(name) {
        Some("Int" | "Int32") => Some("i32")
        Some("UInt" | "UInt32") => Some("u32")
        Some("Int64") => Some("i64")
        Some("UInt64") => Some("u64")
        Some("i32" | "u32" | "i64" | "u64") as proven => proven
        _ => None
      }
    Apply(
      func=Ident(
        id={
          name: Dot(pkg~, id="wrapping_add" | "wrapping_sub" | "wrapping_mul"),
          ..
        },
        ..
      ),
      ..
    ) if ["i32", "i64", "u32", "u64"].contains(pkg) => Some(pkg)
    _ => None
  }
}

///|
fn ProjectLowering::is_string_search(
  self : ProjectLowering,
  e : @syntax.Expr,
) -> Bool {
  guard e
    is DotApply(
      self=input,
      method_name={ name: "find", .. },
      args=More({ kind: Positional, .. }, tail=Empty),
      return_self=false,
      ..
    ) else {
    return false
  }
  match input {
    Ident(id={ name: Ident(name~), .. }, ..)
    | ArrayGetSlice(array=Ident(id={ name: Ident(name~), .. }, ..), ..) =>
      self.strings.contains(name)
    _ => false
  }
}

///|
fn search_binder(pattern : @syntax.Pattern) -> String? {
  match pattern {
    Constr(
      constr={ name: { name: "Some", .. }, .. },
      args=Some(More({ pat: Var(b), .. }, tail=Empty)),
      ..
    ) => Some(b.name)
    _ => None
  }
}

///|
fn ProjectLowering::with_index(
  self : ProjectLowering,
  name : String,
  body : @syntax.Expr,
) -> @syntax.Expr {
  let old = self.records.get(name)
  self.records[name] = "Int"
  let result = @syntax.MapVisitor::visit_Expr(self, body)
  match old {
    None => self.records.remove(name)
    Some(ty) => self.records[name] = ty
  }
  result
}

///|
fn ProjectLowering::is_text(self : ProjectLowering, e : @syntax.Expr) -> Bool {
  match e {
    ArrayGetSlice(array~, ..) | Group(expr=array, ..) => self.is_text(array)
    If(ifso~, ifnot=Some(other), ..) =>
      self.is_text(ifso) && self.is_text(other)
    DotApply(
      self=receiver,
      method_name={ name: "replace" | "replace_all", .. },
      ..
    ) => self.is_text(receiver)
    ArrayGet(array=Ident(id={ name: Ident(name~), .. }, ..), ..) =>
      self.text_arrays.get(name) == Some(true)
    Constant(c=String(_), ..) => true
    Ident(id={ name: Ident(name~), .. }, ..) =>
      self.strings.contains(name) || self.records.get(name) == Some("String")
    DotApply(
      self=receiver,
      method_name={
        name: "$trim_start"
        | "$trim_end"
        | "$trim"
        | "trim_start"
        | "trim_end"
        | "trim"
        | "to_owned",
        ..
      },
      args=_,
      ..
    ) => self.is_text(receiver)
    Apply(func=Ident(id={ name: Ident(name~), .. }, ..), ..) =>
      self.context.string_funcs.contains(name)
    DotApply(
      self=DotApply(self=input, method_name={ name: "next", .. }, ..),
      method_name={ name: "unwrap_or", .. },
      ..
    ) => self.text_split(input)
    _ => false
  }
}

///|
fn ProjectLowering::lower_arithmetic(
  self : ProjectLowering,
  mapped : @syntax.Expr,
) -> @syntax.Expr {
  match mapped {
    Infix(op={ name: Ident(name="+" | "-" | "*" as op), .. }, lhs~, rhs~, loc~) if self.integer_width(
        lhs,
      )
      is Some(width) &&
      self.integer_width(rhs) == Some(width) => {
      let method_id = match op {
        "+" => "wrapping_add"
        "-" => "wrapping_sub"
        _ => "wrapping_mul"
      }
      Apply(
        func=Ident(id={ name: Dot(pkg=width, id=method_id), loc, }, loc~),
        args=@list.List([
          { kind: Positional, value: lhs, },
          { kind: Positional, value: rhs, },
        ]),
        loc~,
      )
    }
    _ => mapped
  }
}

///|
/// A syntactically valid comparison may be a string comparison. Rust's
/// ordering is unsuitable for a string of a different width. Accept
/// only a jointly known fixed-width operation, or a code-unit literal.
fn ProjectLowering::proven_order(
  self : ProjectLowering,
  lhs : @syntax.Expr,
  rhs : @syntax.Expr,
) -> Bool {
  if self.is_text(lhs) || self.is_text(rhs) {
    return false
  }
  if lhs is Constant(c=Char(_), ..) || rhs is Constant(c=Char(_), ..) {
    return true
  }
  let l = self.integer_width(lhs)
  let r = self.integer_width(rhs)
  if l is Some(_) && l == r {
    return true
  }
  // A numeric literal constrains a valid comparison to a numeric type.
  lhs
  is Constant(
    c=Int(_)
    | Int64(_)
    | UInt(_)
    | UInt64(_)
    | Double(_)
    | Float(_),
    ..
  ) ||
  rhs
  is Constant(
    c=Int(_)
    | Int64(_)
    | UInt(_)
    | UInt64(_)
    | Double(_)
    | Float(_),
    ..
  )
}

///|
/// A string split followed by a pointwise owned copy yields plain strings.
/// Other collection element types need actual type evidence.
fn ProjectLowering::collects_strings(
  self : ProjectLowering,
  e : @syntax.Expr,
) -> Bool {
  guard e
    is DotApply(
      self=DotApply(
        self=input,
        method_name={ name: "map", .. },
        args=More(
          {
            value: Function(
              func={
                parameters: More(Positional(binder~, ..), tail=Empty),
                body: DotApply(
                  self=Ident(id={ name: Ident(name~), .. }, ..),
                  method_name={ name: "to_owned", .. },
                  args=Empty,
                  ..
                ),
                ..
              },
              ..
            ),
            ..
          },
          tail=Empty,
        ),
        ..
      ),
      method_name={ name: "collect", .. },
      args=Empty,
      ..
    ) &&
    name == binder.name else {
    return false
  }
  let source = match input {
    DotApply(self=stream, method_name={ name: "filter", .. }, ..) => stream
    _ => input
  }
  source is DotApply(self=receiver, method_name={ name: "split", .. }, ..) &&
  self.is_text(receiver)
}

///|
/// Remember the origin through aliases as well as a direct index.
/// Only a proven code unit or a collected owned String may be copied.
fn ProjectLowering::copied_receiver(
  self : ProjectLowering,
  e : @syntax.Expr,
) -> Bool {
  match e {
    If(ifso~, ifnot~, ..) =>
      self.copied_receiver(ifso) ||
      (ifnot is Some(other) && self.copied_receiver(other))
    Match(cases~, ..) =>
      cases.iter().any(fn(arm) { self.copied_receiver(arm.body) })
    Sequence(last_expr~, ..) => self.copied_receiver(last_expr)
    Let(body~, ..) | LetMut(body~, ..) | Guard(body~, ..) =>
      self.copied_receiver(body)
    ArrayGet(array~, ..) => !self.is_text(e) && !self.is_text(array)
    Group(expr~, ..) | Constraint(expr~, ..) | Field(record=expr, ..) =>
      self.copied_receiver(expr)
    Ident(id={ name: Ident(name~), .. }, ..) =>
      self.records.get(name) == Some("$indexed")
    _ => false
  }
}

///|
fn ProjectLowering::text_option(
  self : ProjectLowering,
  e : @syntax.Expr,
) -> Bool {
  match e {
    DotApply(
      self=receiver,
      method_name={ name: "strip_prefix" | "strip_suffix", .. },
      ..
    ) => self.is_text(receiver)
    If(ifso~, ifnot=Some(other), ..) =>
      self.text_option(ifso) && self.text_option(other)
    Ident(id={ name: Ident(name~), .. }, ..) =>
      self.records.get(name) == Some("$text_option")
    _ => false
  }
}

///|
/// Only typed declarations participate in effect lowering. In particular a
/// static method is not a free function with the same last identifier.
fn ProjectLowering::call_issue(
  self : ProjectLowering,
  name : String,
  args : @list.List[@syntax.Argument],
) -> String? {
  if self.records.contains(name) {
    return Some("local value can hide the callee and its effects")
  }
  if self.context.signatures.get(name) is Some(signature) {
    if !(rust_lookup_call(name) is None) {
      return Some(
        "user declaration conflicts with a built-in Rust call mapping",
      )
    }
    // Passing a nested container by value would either move a live alias
    // or require the deep Vec::clone which broke the original sharing.
    if signature.decl_params is Some(ps) {
      if ps.iter().any(p => p is Positional(ty=None | Some(Arrow(..)), ..)) {
        return Some(
          "untyped parameter or callback has no verified argument protocol",
        )
      }
      for p in ps {
        if p
          is (Positional(
            ty=Some(Name(constr_id={ id: Ident(name=ty), .. }, ..)),
            ..
          )
          | Labelled(
            ty=Some(Name(constr_id={ id: Ident(name=ty), .. }, ..)),
            ..
          )
          | Optional(
            ty=Some(Name(constr_id={ id: Ident(name=ty), .. }, ..)),
            ..
          )
          | QuestionOptional(
            ty=Some(Name(constr_id={ id: Ident(name=ty), .. }, ..)),
            ..
          )) {
          if ty is ("Array" | "Map" | "ArrayView") ||
            (ty == "Json" && !self.context.external_decls.contains(name)) {
            return Some("passing \{ty} by value may break shared ownership")
          }
        }
      }
    }
    return None
  }
  match name {
    "ignore" =>
      if args is More(_, tail=Empty) {
        None
      } else {
        Some("ignore requires a single argument")
      }
    "println" =>
      if args is More({ kind: Positional, value, }, tail=Empty) &&
        (
          self.is_text(value) ||
          self.integer_width(value) is Some(_) ||
          value is Constant(c=Bool(_) | Char(_), ..) ||
          (
            value is Ident(id={ name: Ident(name=id), .. }, ..) &&
            self.records.get(id) is Some("Char" | "Bool")
          )
        ) {
        None
      } else {
        Some(
          "println requires one positional scalar or text value with verified formatting",
        )
      }
    _ => Some("no declaration or adapter establishes its effects")
  }
}

///|
fn ProjectLowering::text_split(
  self : ProjectLowering,
  e : @syntax.Expr,
) -> Bool {
  e is DotApply(self=input, method_name={ name: "split", .. }, ..) &&
  self.is_text(input)
}

///|
fn ProjectLowering::safe_method(
  self : ProjectLowering,
  e : @syntax.Expr,
  operation : String,
) -> Bool {
  let receiver = self.receiver_type(e)
  // Only synchronously dispatched, explicitly effect-free methods
  // with an exact self type can bypass the primitive method allow list.
  if self.context.signatures.get(receiver + "::" + operation) is Some(decl) {
    return receiver != "" &&
      rust_lookup_method(operation) == "" &&
      decl.error_type is (NoErrorType | Noraise(..)) &&
      decl.is_async is None &&
      decl.decl_params
      is Some(
        More(
          Positional(
            ty=Some(Name(constr_id={ id: Ident(name=ty), .. }, ..)),
            ..
          ),
          tail=rest,
        ),
      ) &&
      ty == receiver &&
      rest
      .iter()
      .all(p => {
        p
        is Positional(
          ty=Some(
            Name(
              constr_id={
                id: Ident(
                  name="Int"
                  | "Int32"
                  | "Int64"
                  | "Bool"
                  | "Char"
                  | "Byte",
                ),
                ..
              },
              ..
            ),
          ),
          ..
        )
      })
  }
  if e is Ident(id={ name: Ident(name~), .. }, ..) {
    if self.maps.contains(name) {
      return operation is ("get" | "length")
    }
    if self.char_vectors.contains(name) {
      return operation is ("length" | "all")
    }
    if receiver == "$fresh_vec" && operation == "push" {
      return true
    }
    if self.collections.contains(name) || receiver == "Array" {
      return operation is ("length" | "is_empty") ||
        (self.text_arrays.get(name) == Some(true) && operation == "all")
    }
  }
  if self.is_text(e) {
    return operation
      is ("length"
      | "is_empty"
      | "trim"
      | "trim_start"
      | "trim_end"
      | "to_owned"
      | "to_string"
      | "find"
      | "has_prefix"
      | "has_suffix"
      | "contains"
      | "strip_prefix"
      | "strip_suffix"
      | "replace"
      | "replace_all"
      | "iter"
      | "split")
  }
  if self.integer_width(e) is Some(_) {
    return operation is ("min" | "to_string")
  }
  match e {
    Apply(func=Ident(id={ name: Ident(name~), .. }, ..), ..) if self.context.collection_funcs.contains(
        name,
      ) => operation == "is_empty"
    Apply(func=Ident(id={ name: Dot(pkg="env", id="now"), .. }, ..), ..) =>
      operation == "to_double"
    Ident(id={ name: Ident(name~), .. }, ..) if self.records.contains(name) =>
      match receiver {
        "StringBuilder" =>
          operation is ("write_char" | "write_string" | "to_string")
        "Byte" | "UInt16" | "Char" => operation is ("to_int" | "to_string")
        _ => false
      }
    Constant(c=Char(_), ..) => operation is ("to_int" | "to_string")
    Constant(c=Bool(_), ..) => operation == "to_string"
    ArrayGet(array~, ..) if self.is_text(array) => operation == "to_int"
    Field(
      record=Ident(id={ name: Ident(name~), .. }, ..),
      accessor=Label(key),
      ..
    ) =>
      operation == "length" &&
      self.records.contains(name) &&
      self.context.string_fields.contains((self.records[name], key.name))
    DotApply(
      self=input,
      method_name={ name: "strip_prefix" | "strip_suffix", .. },
      ..
    ) => operation == "unwrap_or" && self.is_text(input)
    DotApply(self=input, method_name={ name: "next", .. }, ..) =>
      operation == "unwrap_or" && self.text_split(input)
    DotApply(self=input, method_name={ name: "split", .. }, ..) =>
      self.is_text(input) && operation is ("next" | "map" | "filter")
    DotApply(self=input, method_name={ name: "iter", .. }, ..) =>
      self.is_text(input) && operation is ("all" | "filter")
    DotApply(
      self=DotApply(self=input, method_name={ name: "iter", .. }, ..),
      method_name={ name: "filter", .. },
      ..
    ) => operation == "collect" && self.is_text(input)
    DotApply(self=input, method_name={ name: "filter", .. }, ..) if self.text_split(
        input,
      ) => operation == "map"
    DotApply(self=input, method_name={ name: "map", .. }, ..) =>
      operation == "collect" &&
      (
        self.text_split(input) ||
        (
          input is DotApply(self=raw, method_name={ name: "filter", .. }, ..) &&
          self.text_split(raw)
        )
      )
    _ => false
  }
}

///|
fn ProjectLowering::bound_name(self : ProjectLowering, name : String) -> Bool {
  self.strings.contains(name) ||
  self.records.contains(name) ||
  self.collections.contains(name) ||
  self.char_vectors.contains(name) ||
  self.text_arrays.get(name) == Some(true) ||
  self.elements.contains(name) ||
  self.maps.contains(name) ||
  self.context.signatures.contains(name)
}

///|
/// Evidence belongs to a binding, not to the spelling of its name. Walk
/// the complete pattern before granting any of its binders local facts.
/// Constructor arguments, aliases, tuple members and rest binders all use
/// the same Binder visitor.
priv struct PatternBindings {
  scope : ProjectLowering
  mut collision : Bool
}

///|
impl @syntax.IterVisitor for PatternBindings with fn visit_Binder(self, binder) {
  if self.scope.bound_name(binder.name) {
    self.collision = true
  }
}

///|
fn ProjectLowering::shadows(
  self : ProjectLowering,
  pattern : @syntax.Pattern,
) -> Bool {
  let bindings = PatternBindings::{ scope: self, collision: false, }
  @syntax.IterVisitor::visit_Pattern(bindings, pattern)
  bindings.collision
}

///|
/// Retain the source-level cause before the syntax visitor substitutes a hole.
fn ProjectLowering::unsupported(
  self : ProjectLowering,
  hole : @syntax.Expr,
  reason : String,
  original? : @syntax.Expr,
  mapped? : @syntax.Expr,
) -> @syntax.Expr {
  if self.context.reason.val == "" {
    self.context.reason.val = reason
  }
  if self.context.sites is Some(sites) {
    sites.add(expr_position(original.unwrap_or(hole)), reason)
    // Keep visiting arguments of a rejected call in the diagnostic pass.
    // Later refusals already have visited the original children.
    if mapped is Some(retained) {
      return retained
    }
    if original is Some(parent) {
      return @syntax.MapVisitor::visit_Expr(
        @syntax.MapVisitor::base(self),
        parent,
      )
    }
  }
  hole
}

///|
fn ProjectAudit::refuse(
  self : ProjectAudit,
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
fn ProjectLowering::receiver_type(
  self : ProjectLowering,
  e : @syntax.Expr,
) -> String {
  match e {
    Ident(id={ name: Ident(name~), .. }, ..) =>
      self.records.get(name).unwrap_or("")
    _ => ""
  }
}

///|
fn ProjectLowering::method_issue(
  self : ProjectLowering,
  input : @syntax.Expr,
  operation : String,
  cascade : Bool,
) -> String {
  let receiver = self.receiver_type(input)
  let prefix = "method " + operation + ": "
  if cascade {
    return prefix + "the Rust call cannot preserve the returned receiver"
  }
  if self.context.signatures.get(receiver + "::" + operation) is Some(decl) {
    if decl.is_async is Some(_) {
      return prefix + "async receiver has no await mapping"
    }
    if !(decl.error_type is (NoErrorType | Noraise(..))) {
      return prefix + "raising method has no installed error edge"
    }
    return prefix + "receiver signature does not establish a safe Rust dispatch"
  }
  if operation is ("sort" | "sorted") {
    return prefix +
      "element ordering is not proved equivalent to MoonBit ordering"
  }
  if operation == "set" {
    return prefix +
      "insertion may grow the collection instead of replacing an element"
  }
  if operation == "copy" {
    return prefix + "deep cloning could hide writes through a shared element"
  }
  if operation == "to_string" {
    return prefix + "output format is not verified for this value"
  }
  if self.is_text(input) {
    return prefix + "no verified Rust mapping on String"
  }
  if receiver.is_empty() || receiver.has_prefix("$") {
    return prefix + "no verified Rust mapping for the receiver type"
  }
  prefix + "no verified Rust mapping on " + receiver
}
