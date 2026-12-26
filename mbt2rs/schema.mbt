///|
/// Rust tuple variants have positional, immutable payloads.
impl @syntax.IterVisitor for SourceAudit with fn visit_ConstrParam(self, param) {
  let { ty: _, mut_, label, } = param
  if mut_ || label is Some(_) {
    self.reject = true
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
    self.reject = true
  }
  @syntax.IterVisitor::visit_TypeVarBinder(
    @syntax.IterVisitor::base(self),
    binder,
  )
}
