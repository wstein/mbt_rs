///|
/// External adapters follow the signatures of the imported MoonBit functions.
/// An async adapter returns a Future, and a raising one resolves to a Result.
priv struct ProjectEffects {
  declarations : Map[String, @syntax.FunDecl]
  mut receiver : String
  mut needs_scope : Bool
  mut rejection : String?
  sites : DraftSites?
}

///|
fn project_effects(
  items : @syntax.Impls,
  interfaces : Array[@syntax.Impls],
) -> ProjectEffects {
  let declarations : Map[String, @syntax.FunDecl] = Map([])
  for unit_ in interfaces + [items] {
    for decl in unit_ {
      if decl is TopFuncDef(fun_decl~, ..) {
        let key = match fun_decl.type_name {
          Some({ name: Ident(name~), .. }) => name + "::" + fun_decl.name.name
          Some(_) => continue
          None => fun_decl.name.name
        }
        declarations[key] = fun_decl
      }
    }
  }
  {
    declarations,
    receiver: "self",
    needs_scope: false,
    rejection: None,
    sites: None,
  }
}

///|
fn ProjectEffects::call(
  self : ProjectEffects,
  expr : @syntax.Expr,
  caught~ : Bool,
) -> @syntax.Expr {
  guard expr
    is Apply(func=Ident(id={ name: Ident(name~), .. }, ..) as func, args~, loc~) &&
    self.declarations.get(name) is Some(decl) else {
    return @syntax.MapVisitor::visit_Expr(@syntax.MapVisitor::base(self), expr)
  }
  let values : Array[@syntax.Argument] = []
  let params = decl.decl_params.unwrap_or(@list.List([])).iter().collect()
  for arg in args {
    let index = values.length()
    guard index < params.length() else {
      self.refuse(
        (loc.start.lnum, loc.start.cnum),
        "call \{name}: too many arguments",
      )
      if self.sites is Some(_) {
        // A bad argument count must not hide a second call in the excess inputs.
        for extra in args.iter().drop(index) {
          ignore(@syntax.MapVisitor::visit_Expr(self, extra.value))
        }
      }
      return expr
    }
    let param = params[index]
    let mut value = @syntax.MapVisitor::visit_Expr(self, arg.value)
    match (param, arg.kind) {
      (Positional(ty=Some(Name(constr_id~, tys~, ..)), ..), Positional) if constr_id.id
        is Ident(name="Array") &&
        tys is More(Name(constr_id=inner, ..), tail=Empty) &&
        inner.id is Ident(name="String") &&
        value is Array(exprs~, is_iter~, loc=aloc) => {
        let vals = exprs.map(fn(e) {
          if e is Constant(c=String(_), ..) {
            rust_method(e, "to_owned", [])
          } else {
            e
          }
        })
        value = Array(exprs=vals, is_iter~, loc=aloc)
      }
      (Positional(..), Positional) => ()
      (Optional(..), Positional) | (QuestionOptional(..), Positional) =>
        self.refuse(
          (loc.start.lnum, loc.start.cnum),
          "call \{name}: an optional argument was passed positionally",
        )
      (Optional(binder~, ..), Labelled(label) | LabelledPun(label)) if binder.name ==
        label.name =>
        value = Apply(
          func=Ident(id={ name: Ident(name="Some"), loc, }, loc~),
          args=@list.List([{ kind: Positional, value, }]),
          loc~,
        )
      (Labelled(binder~, ..), Labelled(label) | LabelledPun(label)) if binder.name ==
        label.name => ()
      _ =>
        self.refuse(
          (loc.start.lnum, loc.start.cnum),
          "call \{name}: argument label or evaluation order does not match the signature",
        )
    }
    values.push({ kind: Positional, value, })
  }
  for i in values.length()..<params.length() {
    if params[i] is Optional(..) || params[i] is QuestionOptional(..) {
      values.push({
        kind: Positional,
        value: Ident(id={ name: Ident(name="None"), loc, }, loc~),
      })
    } else {
      self.refuse(
        (loc.start.lnum, loc.start.cnum),
        "call \{name}: missing required argument",
      )
    }
  }
  let call = @syntax.Expr::Apply(func~, args=@list.List(values[:]), loc~)
  guard decl.is_async is Some(_) else {
    // Only the immediate input of a handled Result has an installed error
    // edge. Reject a nested or discarded call until that edge is available.
    if !caught && !(decl.error_type is (NoErrorType | Noraise(..))) {
      self.refuse(
        (loc.start.lnum, loc.start.cnum),
        "call \{name}: raising call has no installed error handler",
      )
    }
    return call
  }
  let result = rust_method(call, "$await", [])
  if caught || decl.error_type is Noraise(..) {
    result
  } else {
    rust_method(result, "$propagate", [])
  }
}

///|
/// Find the raising call underneath a non-raising method chain. The methods
/// run only on success, never on a Result or on a failed future.
fn ProjectEffects::caught(
  self : ProjectEffects,
  expr : @syntax.Expr,
) -> (@syntax.Expr, @syntax.Expr)? {
  match expr {
    Apply(func=Ident(id={ name: Ident(name~), .. }, ..), loc~, ..) if self.declarations.get(
        name,
      )
      is Some(decl) &&
      (
        decl.is_async is Some(_) ||
        !(decl.error_type is (NoErrorType | Noraise(..)))
      ) => {
      let result = @syntax.Expr::Ident(
        id={ name: Ident(name="__mbt_value"), loc, },
        loc~,
      )
      Some((self.call(expr, caught=true), result))
    }
    DotApply(self=input, method_name~, args~, return_self~, loc~) => {
      guard self.caught(input) is Some((call, value)) else { return None }
      let args = args.map(fn(arg) {
        { ..arg, value: @syntax.MapVisitor::visit_Expr(self, arg.value), }
      })
      let chain = @syntax.Expr::DotApply(
        self=value,
        method_name~,
        args~,
        return_self~,
        loc~,
      )
      Some((call, chain))
    }
    _ => None
  }
}

///|
impl @syntax.MapVisitor for ProjectEffects with fn visit_Expr(self, expr) {
  match expr {
    Apply(func=Ident(id={ name: Ident(name~), .. }, ..), args~, ..) if self.declarations.get(
        name,
      )
      is Some(decl) &&
      (
        decl.is_async is Some(_) ||
        !(decl.error_type is (NoErrorType | Noraise(..))) ||
        (
          decl.decl_params is Some(ps) &&
          ps
          .iter()
          .any(fn(p) { p is Optional(..) || p is QuestionOptional(..) })
        ) ||
        args.iter().any(fn(a) { !(a.kind is Positional) })
      ) => self.call(expr, caught=false)
    Ident(id={ name: Ident(name="self"), .. }, loc~) if self.receiver != "self" =>
      Ident(id={ name: Ident(name=self.receiver), loc, }, loc~)
    Try(
      body~,
      catch_~,
      try_else=None,
      has_try~,
      try_loc~,
      catch_loc~,
      else_loc~,
      loc~,
    ) if self.caught(body) is Some((input, success)) => {
      let handlers = catch_.map(fn(c) {
        { ..c, body: @syntax.MapVisitor::visit_Expr(self, c.body), }
      })
      let branch : @syntax.Case = {
        pattern: Var({ name: "__mbt_value", loc, }),
        guard_: None,
        body: success,
      }
      Try(
        body=input,
        catch_=handlers,
        try_else=Some(@list.List([branch])),
        has_try~,
        try_loc~,
        catch_loc~,
        else_loc~,
        loc~,
      )
    }
    Defer(
      expr=Group(
        expr=Mutate(
          record=Ident(id={ name: Ident(name="self"), .. }, ..),
          field=Constant(..),
          augmented_by=None,
          ..
        ) as cleanup,
        ..
      ),
      body~,
      loc~,
    ) => {
      self.needs_scope = true
      let previous = self.receiver
      self.receiver = "__mbt_target"
      let action = @syntax.MapVisitor::visit_Expr(self, cleanup)
      self.receiver = "__mbt_scope"
      let rest = @syntax.MapVisitor::visit_Expr(self, body)
      self.receiver = previous
      Defer(expr=rust_method(action, "$receiver", []), body=rest, loc~)
    }
    _ => @syntax.MapVisitor::visit_Expr(@syntax.MapVisitor::base(self), expr)
  }
}

///|
fn ProjectEffects::refuse(
  self : ProjectEffects,
  position : (Int32, Int32),
  reason : String,
) -> Unit {
  self.rejection = Some(reason)
  if self.sites is Some(sites) {
    sites.add(position, reason)
  }
}
