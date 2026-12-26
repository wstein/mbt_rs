///|
/// Rust tuple variants have positional, immutable payloads.
impl @syntax.IterVisitor for SourceAudit with fn visit_ConstrParam(self, param) {
  let { ty: _, mut_, label, } = param
  if mut_ || label is Some(_) {
    self.refuse(
      (param.ty.loc().start.lnum, param.ty.loc().start.cnum),
      "enum variant payload is mutable or labelled",
    )
  }
  @syntax.IterVisitor::visit_ConstrParam(@syntax.IterVisitor::base(self), param)
}

///|
/// Trait bounds require a mapping to a Rust trait and its methods.
impl @syntax.IterVisitor for SourceAudit with fn visit_TypeVarBinder(
  self,
  binder,
) {
  let { name: _, name_loc: _, constraints, } = binder
  if !constraints.is_empty() {
    self.refuse(
      (binder.name_loc.start.lnum, binder.name_loc.start.cnum),
      "generic trait bounds have no Rust trait mapping",
    )
  }
  @syntax.IterVisitor::visit_TypeVarBinder(
    @syntax.IterVisitor::base(self),
    binder,
  )
}
