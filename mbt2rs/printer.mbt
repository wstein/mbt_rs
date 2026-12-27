///|
/// Print indentation (4 spaces per level, Rust convention).
fn rust_print_indent(buf : RustWriter, indent : Int32) -> Unit {
  for _ in 0..<indent {
    buf.write_string("    ")
  }
}

///|
/// Emit a TODO comment for unsupported features with reason and fix hint.
fn rust_todo(
  buf : RustWriter,
  feature : String,
  reason~ : String = "",
  hint~ : String = "",
) -> Unit {
  // Internal marker survives nested expression buffers. Looking for the
  // printed TODO text would also reject strings containing that text.
  buf.incomplete(
    if reason.is_empty() {
      feature
    } else {
      feature + ": " + reason
    },
  )
  buf.write_string("/* TODO(transpile): ")
  buf.write_string(feature)
  if reason.length() > 0 {
    buf.write_string("\n * Reason: ")
    buf.write_string(reason)
  }
  if hint.length() > 0 {
    buf.write_string("\n * Fix: ")
    // Hints may include a rendered cleanup, including MoonBit strings.
    // Escape each slash neighbouring a star, also in overlapping tokens.
    buf.write_string(
      without_issues(hint)
      .replace_all(old="/*", new="/ *")
      .replace_all(old="*/", new="* /"),
    )
  }
  buf.write_string(" */")
}

///|
/// Both entry points share the same gate. An AST without original text
/// can still be translated, but cannot supply the rejected source spelling.
pub fn to_rust(impls : @syntax.Impls, source? : String) -> String {
  publish_project(impls, source, [], [], false)
}

///|
/// Print a single top-level implementation as Rust.
fn rust_print_impl(
  buf : RustWriter,
  impl_ : @syntax.Impl,
  project~ : Bool = false,
) -> Unit {
  match impl_ {
    TopFuncDef(fun_decl~, decl_body~, ..) => {
      if fun_decl.type_name is Some(owner) {
        buf.write_string("impl ")
        rust_print_type_name(buf, owner)
        buf.write_string(" {\n")
        rust_print_indent(buf, 1)
      }
      rust_print_fun_decl(
        buf,
        fun_decl,
        project~,
        mutable_receiver=project && rust_body_has_mutation(decl_body),
      )
      rust_print_decl_body(
        buf,
        decl_body,
        defaults=if project { fun_decl.decl_params } else { None },
        result=if project { fun_decl.return_type } else { None },
        indent=if fun_decl.type_name is Some(_) { 1 } else { 0 },
      )
      if fun_decl.type_name is Some(_) {
        buf.write_string("\n}")
      }
    }
    TopTypeDef(type_decl) => {
      if project && type_decl.components is Error(_) {
        buf.write_string("#[derive(Debug)]\n")
      }
      rust_print_type_decl(buf, type_decl)
      if project && type_decl.components is Error(_) {
        let name = type_decl.tycon
        buf.write_string("\nimpl std::fmt::Display for \{name} {\n")
        buf.write_string(
          "    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result { std::fmt::Debug::fmt(self, f) }\n",
        )
        buf.write_string("}\nimpl std::error::Error for \{name} {}")
      }
    }
    TopLetDef(binder~, ty~, expr~, vis~, is_constant~, attrs~, doc~, ..) => {
      rust_print_doc_string(buf, doc)
      rust_print_rust_attrs(buf, attrs)
      rust_print_visibility(buf, vis)
      if is_constant {
        buf.write_string("const ")
      } else {
        buf.write_string("static ")
      }
      buf.write_string(rust_convert_name(binder.name))
      match ty {
        Some(t) => {
          buf.write_string(": ")
          rust_print_type(buf, t)
        }
        None => ()
      }
      buf.write_string(" = ")
      rust_print_expr(buf, expr)
      buf.write_char(';')
    }
    TopTest(expr~, name~, attrs~, doc~, ..) => {
      rust_print_doc_string(buf, doc)
      rust_print_rust_attrs(buf, attrs)
      buf.write_string("#[test]\n")
      buf.write_string("fn ")
      match name {
        Some((lit, _)) => {
          // Convert test name to valid Rust identifier
          let test_name = lit
            .replace(old=" ", new="_")
            .replace(old="-", new="_")
            .replace(old=":", new="_")
          buf.write_string("test_")
          buf.write_string(test_name)
        }
        None => buf.write_string("test_unnamed")
      }
      buf.write_string("() {\n")
      rust_print_indent(buf, 1)
      rust_print_expr(buf, expr, indent=1)
      buf.write_string("\n}")
    }
    TopTrait(trait_decl) => rust_print_trait_decl(buf, trait_decl)
    TopImpl(
      self_ty~,
      trait_~,
      method_name~,
      quantifiers~,
      params~,
      ret_ty~,
      body~,
      ..
    ) => {
      buf.write_string("impl")
      rust_print_quantifiers(buf, quantifiers)
      buf.write_char(' ')
      rust_print_type_name(buf, trait_)
      match self_ty {
        Some(t) => {
          buf.write_string(" for ")
          rust_print_type(buf, t)
        }
        None => ()
      }
      buf.write_string(" {\n")
      rust_print_indent(buf, 1)
      buf.write_string("fn ")
      buf.write_string(rust_convert_name(method_name.name))
      buf.write_char('(')
      // Add &self or &mut self based on whether body contains mutations
      if rust_body_has_mutation(body) {
        buf.write_string("&mut self")
      } else {
        buf.write_string("&self")
      }
      if !params.is_empty() {
        buf.write_string(", ")
      }
      rust_print_parameters(buf, params)
      buf.write_char(')')
      match ret_ty {
        Some(t) =>
          if !rust_is_unit_type(t) {
            buf.write_string(" -> ")
            rust_print_type(buf, t)
          }
        None => ()
      }
      buf.write_char(' ')
      rust_print_decl_body(buf, body, indent=1)
      buf.write_char('\n')
      buf.write_char('}')
    }
    TopExpr(expr~, ..) => {
      rust_print_expr(buf, expr)
      buf.write_char(';')
    }
    TopView(..) =>
      rust_todo(
        buf,
        "enumview",
        reason="MoonBit enumview (pattern views) has no Rust equivalent.",
        hint="Implement as a function that returns an enum for pattern matching, or use a match with manual destructuring.",
      )
    TopImplRelation(self_ty~, trait_~, quantifiers~, vis~, ..) => {
      rust_print_visibility(buf, vis)
      buf.write_string("impl")
      rust_print_quantifiers(buf, quantifiers)
      buf.write_char(' ')
      rust_print_type_name(buf, trait_)
      buf.write_string(" for ")
      rust_print_type(buf, self_ty)
      buf.write_string(" {}")
    }
    TopImport(..) | TopUsing(..) =>
      rust_todo(
        buf,
        "using (import alias)",
        reason="MoonBit `using` re-exports types/values from another package.",
        hint="Replace with `use crate::module::Type;` or `pub use` for re-exports.",
      )
    TopExtend(..) =>
      rust_todo(
        buf,
        "trait method extension",
        hint="Import the Rust trait at the call sites.",
      )
  }
}

///|
/// Check if a DeclBody contains mutation (Mutate/Assign expressions).
/// Simple heuristic: check top-level expression.
fn rust_body_has_mutation(body : @syntax.DeclBody) -> Bool {
  match body {
    DeclBody(expr~) => rust_expr_has_mutation(expr)
    _ => false
  }
}

///|
/// Check if an expression contains mutation (shallow check).
fn rust_expr_has_mutation(expr : @syntax.Expr) -> Bool {
  match expr {
    Defer(expr~, body~, ..) =>
      rust_expr_has_mutation(expr) || rust_expr_has_mutation(body)
    DotApply(self~, method_name={ name: "$receiver", .. }, ..) =>
      rust_expr_has_mutation(self)
    Mutate(..) | ArraySet(..) | ArrayAugmentedSet(..) => true
    Assign(augmented_by~, ..) => augmented_by is Some(_)
    Sequence(exprs~, last_expr~, ..) => {
      for e in exprs {
        if rust_expr_has_mutation(e) {
          return true
        }
      }
      rust_expr_has_mutation(last_expr)
    }
    Let(body~, ..) | LetMut(body~, ..) | LetFn(body~, ..) =>
      rust_expr_has_mutation(body)
    If(ifso~, ifnot~, ..) =>
      rust_expr_has_mutation(ifso) ||
      (match ifnot {
        Some(e) => rust_expr_has_mutation(e)
        None => false
      })
    Group(expr~, ..) => rust_expr_has_mutation(expr)
    _ => false
  }
}

///|
/// Convert MoonBit name to Rust snake_case (basic: just return as-is for now).
fn rust_convert_name(name : String) -> String {
  name
}

///|
/// Escape keywords accepted as MoonBit package aliases or qualified symbols.
fn rust_path_segment(name : String) -> String {
  match name {
    "as"
    | "async"
    | "await"
    | "become"
    | "box"
    | "break"
    | "const"
    | "continue"
    | "do"
    | "dyn"
    | "else"
    | "enum"
    | "extern"
    | "false"
    | "final"
    | "fn"
    | "for"
    | "gen"
    | "if"
    | "impl"
    | "in"
    | "let"
    | "loop"
    | "macro"
    | "match"
    | "mod"
    | "move"
    | "mut"
    | "override"
    | "priv"
    | "pub"
    | "ref"
    | "return"
    | "static"
    | "struct"
    | "trait"
    | "true"
    | "try"
    | "type"
    | "typeof"
    | "union"
    | "unsafe"
    | "unsized"
    | "use"
    | "virtual"
    | "where"
    | "while"
    | "yield" => "r#" + name
    _ => name
  }
}

///|
fn rust_print_fun_decl(
  buf : RustWriter,
  decl : @syntax.FunDecl,
  mutable_receiver~ : Bool = false,
  project~ : Bool = false,
) -> Unit {
  rust_print_visibility(buf, decl.vis)
  match decl.is_async {
    Some(_) => buf.write_string("async fn ")
    None => buf.write_string("fn ")
  }
  buf.write_string(rust_convert_name(decl.name.name))
  rust_print_quantifiers(buf, decl.quantifiers)
  buf.write_char('(')
  match decl.decl_params {
    Some(params) =>
      rust_print_parameters(
        buf,
        params,
        receiver=project && decl.type_name is Some(_),
        mutable_receiver~,
      )
    None => ()
  }
  buf.write_char(')')
  // Handle return type + error type → Result<T, E>
  match decl.error_type {
    ErrorType(ty~) => {
      buf.write_string(" -> Result<")
      match decl.return_type {
        Some(t) => rust_print_type(buf, t)
        None => buf.write_string("()")
      }
      buf.write_string(", ")
      rust_print_type(buf, ty)
      buf.write_char('>')
    }
    DefaultErrorType(..) => {
      buf.write_string(" -> Result<")
      match decl.return_type {
        Some(t) => rust_print_type(buf, t)
        None => buf.write_string("()")
      }
      buf.write_string(", Box<dyn std::error::Error>>")
    }
    MaybeError(ty~) => {
      buf.write_string(" -> Result<")
      match decl.return_type {
        Some(t) => rust_print_type(buf, t)
        None => buf.write_string("()")
      }
      buf.write_string(", ")
      rust_print_type(buf, ty)
      buf.write_char('>')
    }
    _ =>
      match decl.return_type {
        Some(t) =>
          if !rust_is_unit_type(t) {
            buf.write_string(" -> ")
            rust_print_type(buf, t)
          }
        None => ()
      }
  }
  buf.write_char(' ')
}

///|
fn rust_print_decl_body(
  buf : RustWriter,
  body : @syntax.DeclBody,
  result~ : @syntax.Type? = None,
  defaults~ : @list.List[@syntax.Parameter]? = None,
  indent~ : Int32 = 0,
) -> Unit {
  match body {
    DeclBody(expr~) => {
      buf.write_string("{\n")
      rust_print_indent(buf, indent + 1)
      if defaults is Some(params) {
        for p in params {
          if p is Optional(binder~, default~, ..) {
            let name = rust_convert_name(binder.name)
            buf.write_string("let \{name} = \{name}.unwrap_or_else(|| ")
            rust_print_expr(buf, default)
            buf.write_string(");\n")
            rust_print_indent(buf, indent + 1)
          }
        }
      }
      if expr is Record(type_name=None, ..) &&
        result is Some(Name(constr_id~, tys~, ..)) &&
        tys.is_empty() {
        rust_print_constr_id(buf, constr_id)
        buf.write_char(' ')
      }
      rust_print_expr(buf, expr, indent=indent + 1)
      buf.write_char('\n')
      rust_print_indent(buf, indent)
      buf.write_char('}')
    }
    DeclStubs(_) =>
      rust_todo(
        buf,
        "extern function stub",
        reason="MoonBit FFI stubs (extern) require platform-specific Rust FFI binding.",
        hint="Use `extern \"C\" { fn name(...) -> ...; }` or link via `#[link]` attribute.",
      )
    DeclNone => buf.write_string("{}")
  }
}

///|
/// Map MoonBit derive trait name to Rust derive trait name(s).
/// Delegates to the centralized mapping table.
fn rust_map_derive_trait(name : String) -> String {
  rust_lookup_derive(name)
}

///|
fn rust_print_derive(
  buf : RustWriter,
  deriving : @list.List[@syntax.DerivingDirective],
) -> Unit {
  if !deriving.is_empty() {
    buf.write_string("#[derive(")
    let mut first = true
    for d in deriving {
      if !first {
        buf.write_string(", ")
      }
      first = false
      // Extract trait name from TypeName
      let trait_name = match d.type_name.name {
        Ident(name~) => rust_map_derive_trait(name)
        Dot(pkg~, id~) => pkg + "::" + id
      }
      buf.write_string(trait_name)
    }
    buf.write_string(")]\n")
  }
}

///|
fn rust_print_type_decl(buf : RustWriter, decl : @syntax.TypeDecl) -> Unit {
  rust_print_derive(buf, decl.deriving)
  match decl.components {
    Variant(constrs) => {
      rust_print_visibility(buf, decl.type_vis)
      buf.write_string("enum ")
      buf.write_string(decl.tycon)
      rust_print_type_params(buf, decl.params)
      buf.write_string(" {\n")
      for constr in constrs {
        rust_print_indent(buf, 1)
        buf.write_string(constr.name.name)
        match constr.args {
          Some(args) if !args.is_empty() => {
            // Check if any arg has a label → struct variant
            let has_labels = args.iter().any(fn(p) { p.label is Some(_) })
            if has_labels {
              buf.write_string(" {\n")
              for p in args {
                rust_print_indent(buf, 2)
                match p.label {
                  Some(label) => {
                    buf.write_string(label.name)
                    buf.write_string(": ")
                  }
                  None => ()
                }
                rust_print_type(buf, p.ty)
                buf.write_string(",\n")
              }
              rust_print_indent(buf, 1)
              buf.write_char('}')
            } else {
              buf.write_char('(')
              rust_print_constr_params(buf, args)
              buf.write_char(')')
            }
          }
          _ => ()
        }
        buf.write_string(",\n")
      }
      buf.write_char('}')
    }
    Record(fields~, ..) => {
      rust_print_visibility(buf, decl.type_vis)
      buf.write_string("struct ")
      buf.write_string(decl.tycon)
      rust_print_type_params(buf, decl.params)
      buf.write_string(" {\n")
      for field in fields {
        rust_print_indent(buf, 1)
        // In Rust, struct fields are private by default; emit pub for non-priv fields
        match field.vis {
          Priv(..) => ()
          _ => buf.write_string("pub ")
        }
        if field.mut_ {
          buf.write_string(
            "/* NOTE: mutable field in MoonBit. In Rust, use &mut self methods or Cell/RefCell. */ ",
          )
        }
        buf.write_string(field.name.label)
        buf.write_string(": ")
        rust_print_type(buf, field.ty)
        buf.write_string(",\n")
      }
      buf.write_char('}')
    }
    Alias(ty) => {
      rust_print_visibility(buf, decl.type_vis)
      buf.write_string("type ")
      buf.write_string(decl.tycon)
      rust_print_type_params(buf, decl.params)
      buf.write_string(" = ")
      rust_print_type(buf, ty)
      buf.write_char(';')
    }
    Abstract => {
      rust_print_visibility(buf, decl.type_vis)
      buf.write_string("struct ")
      buf.write_string(decl.tycon)
      rust_print_type_params(buf, decl.params)
      buf.write_char(';')
    }
    TupleStruct(tys) => {
      rust_print_visibility(buf, decl.type_vis)
      buf.write_string("struct ")
      buf.write_string(decl.tycon)
      rust_print_type_params(buf, decl.params)
      buf.write_char('(')
      rust_print_type_list(buf, tys)
      buf.write_string(");")
    }
    ExtensibleEnum(_) | ExtendEnum(..) =>
      rust_todo(
        buf,
        "extensible enum",
        hint="Declare all variants in a Rust enum.",
      )
    Error(ex_decl) => {
      rust_print_visibility(buf, decl.type_vis)
      buf.write_string("/* suberror */ enum ")
      buf.write_string(decl.tycon)
      match ex_decl {
        NoPayload => buf.write_string(" {}")
        EnumPayload(constrs) => {
          buf.write_string(" {\n")
          for constr in constrs {
            rust_print_indent(buf, 1)
            buf.write_string(constr.name.name)
            match constr.args {
              Some(args) if !args.is_empty() => {
                buf.write_char('(')
                rust_print_constr_params(buf, args)
                buf.write_char(')')
              }
              _ => ()
            }
            buf.write_string(",\n")
          }
          buf.write_char('}')
        }
      }
    }
  }
}

///|
fn rust_print_trait_decl(buf : RustWriter, decl : @syntax.TraitDecl) -> Unit {
  rust_print_visibility(buf, decl.vis)
  buf.write_string("trait ")
  buf.write_string(decl.name.name)
  if !decl.supers.is_empty() {
    buf.write_string(": ")
    let mut first = true
    for super_ in decl.supers {
      if !first {
        buf.write_string(" + ")
      }
      first = false
      rust_print_long_ident(buf, super_.trait_)
    }
  }
  buf.write_string(" {\n")
  for m in decl.methods {
    rust_print_indent(buf, 1)
    buf.write_string("fn ")
    buf.write_string(rust_convert_name(m.name.name))
    buf.write_char('(')
    buf.write_string("&self")
    // Filter out Self/DiscardPositional(Self) params, print the rest
    let non_self_params = m.params.filter(fn(p) {
      match p {
        DiscardPositional(ty~, ..) =>
          match ty {
            Some(Name(constr_id~, ..)) =>
              match constr_id.id {
                Ident(name~) => name != "Self"
                _ => true
              }
            _ => true
          }
        _ => true
      }
    })
    if !non_self_params.is_empty() {
      buf.write_string(", ")
    }
    rust_print_parameters(buf, non_self_params)
    buf.write_char(')')
    match m.return_type {
      Some(t) =>
        if !rust_is_unit_type(t) {
          buf.write_string(" -> ")
          rust_print_type(buf, t)
        }
      None => ()
    }
    buf.write_string(";\n")
  }
  buf.write_char('}')
}

///|
fn rust_print_visibility(buf : RustWriter, vis : @syntax.Visibility) -> Unit {
  match vis {
    Default => ()
    Pub(attr~, ..) =>
      match attr {
        Some("all") | None => buf.write_string("pub ")
        Some("open") => buf.write_string("pub ")
        Some(a) => {
          buf.write_string("pub(")
          buf.write_string(a)
          buf.write_string(") ")
        }
      }
    Priv(..) => () // private is default in Rust
  }
}

///|
/// Print MoonBit doc string as Rust doc comment.
fn rust_print_doc_string(buf : RustWriter, doc : @syntax.DocString) -> Unit {
  if buf.source is Some(_) {
    return
  }
  for line in doc.content {
    buf.write_string("///")
    buf.write_string(line)
    buf.write_char('\n')
  }
}

///|
fn rust_print_quantifiers(
  buf : RustWriter,
  quantifiers : @list.List[@syntax.TypeVarBinder],
) -> Unit {
  if !quantifiers.is_empty() {
    buf.write_char('<')
    let mut first = true
    for q in quantifiers {
      if !first {
        buf.write_string(", ")
      }
      first = false
      buf.write_string(q.name)
      if !q.constraints.is_empty() {
        buf.write_string(": ")
        let mut first_c = true
        for c in q.constraints {
          if !first_c {
            buf.write_string(" + ")
          }
          first_c = false
          rust_print_long_ident(buf, c.trait_)
        }
      }
    }
    buf.write_char('>')
  }
}

///|
fn rust_print_type_params(
  buf : RustWriter,
  params : @list.List[@syntax.TypeDeclBinder],
) -> Unit {
  if !params.is_empty() {
    buf.write_char('<')
    let mut first = true
    for p in params {
      if !first {
        buf.write_string(", ")
      }
      first = false
      match p.name {
        Some(name) => buf.write_string(name)
        None => buf.write_char('_')
      }
    }
    buf.write_char('>')
  }
}

///|
fn rust_print_constr_params(
  buf : RustWriter,
  params : @list.List[@syntax.ConstrParam],
) -> Unit {
  let mut first = true
  for p in params {
    if !first {
      buf.write_string(", ")
    }
    first = false
    match p.label {
      Some(label) => {
        buf.write_string(label.name)
        buf.write_string(": ")
      }
      None => ()
    }
    rust_print_type(buf, p.ty)
  }
}

///|
fn rust_print_parameters(
  buf : RustWriter,
  params : @list.List[@syntax.Parameter],
  receiver~ : Bool = false,
  mutable_receiver~ : Bool = false,
) -> Unit {
  let mut first = true
  for p in params {
    if !first {
      buf.write_string(", ")
    }
    if first && receiver && p is Positional(binder={ name: "self", .. }, ..) {
      first = false
      buf.write_string(if mutable_receiver { "&mut self" } else { "&self" })
      continue
    }
    first = false
    match p {
      Positional(binder~, ty~) => {
        buf.write_string(rust_convert_name(binder.name))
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
      Labelled(binder~, ty~) => {
        // Rust has no labeled args, emit as positional
        buf.write_string(rust_convert_name(binder.name))
        match ty {
          Some(t) => {
            buf.write_string(": ")
            rust_print_type(buf, t)
          }
          None => ()
        }
      }
      Optional(binder~, ty~, ..) => {
        // Rust has no optional args, wrap type in Option
        buf.write_string(rust_convert_name(binder.name))
        match ty {
          Some(t) => {
            buf.write_string(": Option<")
            rust_print_type(buf, t)
            buf.write_char('>')
          }
          None => ()
        }
      }
      QuestionOptional(binder~, ty~) => {
        buf.write_string(rust_convert_name(binder.name))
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
fn rust_print_rust_attrs(
  buf : RustWriter,
  attrs : @list.List[@attribute.Attribute],
) -> Unit {
  for attr in attrs {
    buf.write_string("// ")
    buf.write_string(attr.raw)
    buf.write_char('\n')
  }
}

///|
/// Each rejected declaration appends one numbered cause to the optional
/// report. Its diagnostic quotes the parser's original span inside a fenced
/// Rust literal, including any comment delimiters in a cleanup.
/// With draft=true, each rejected declaration gets a marked Rust sketch
/// and the original source as line comments. The report stays identical.
pub fn to_rust_project(
  impls : @syntax.Impls,
  source : String,
  interfaces~ : Array[@syntax.Impls] = [],
  report~ : Array[String] = [],
  draft~ : Bool = false,
) -> String {
  publish_project(impls, Some(source), interfaces, report, draft)
}

///|
fn publish_project(
  impls : @syntax.Impls,
  source : String?,
  interfaces : Array[@syntax.Impls],
  report : Array[String],
  draft : Bool,
) -> String {
  let document = match source {
    Some(text) => {
      guard read_source(text, impls) is Some(doc) else {
        let issue = "source and syntax tree disagree: declaration boundaries cannot be trusted"
        report.push(issue)
        return rejected_source(text, issue)
      }
      Some(doc)
    }
    None => None
  }
  let out = StringBuilder::StringBuilder()
  let notes = physical_notes(document)
  let mut index = 0
  let sketches = StringBuilder()
  let mut emitted_slice = false
  let mut emitted_map = false
  let mut emitted_clock = false
  let mut emitted_prefix = false
  let context = project_context(impls)
  for interface in interfaces {
    for name, _ in project_context(interface).map_fields {
      context.map_fields[name] = true
    }
  }
  let effects = project_effects(impls, interfaces)
  // Imported signatures are evidence for adapter arguments. Local
  // definitions shadow the adapter ABI and keep their own parameter types.
  for api in interfaces {
    for name, params in project_context(api).function_params {
      if !context.function_params.contains(name) {
        context.function_params[name] = params
        context.external_decls[name] = true
      }
    }
  }
  for name, signature in effects.declarations {
    context.signatures[name] = signature
    if signature.return_type
      is Some(
        Name(
          constr_id={ id: Ident(name="Array"), .. },
          tys=More(
            Name(constr_id={ id: Ident(name="String"), .. }, ..),
            tail=Empty,
          ),
          ..
        ),
      ) {
      context.text_collections.push(name)
    }
    if signature.return_type
      is Some(Name(constr_id={ id: Ident(name="Array"), .. }, ..)) {
      context.collection_funcs.push(name)
    }
    if signature.return_type
      is Some(Name(constr_id={ id: Ident(name="String"), .. }, ..)) {
      context.string_funcs.push(name)
    }
  }
  let mut emitted_scope = false
  for parsed in impls {
    index += 1
    let item = match document {
      Some(doc) => doc.declarations[index - 1].item
      None => parsed
    }
    let loc = item.loc()
    let buf = RustWriter::new(source=document.map(fn(_) { notes }))
    if document is Some(doc) {
      notes.outside(out, doc.declarations[index - 1].start)
    }
    let inside = notes.next
    effects.rejection = None
    context.reason.val = ""
    let approved = audited_source(item, reason=context.reason)
    let lowered = if approved {
      let result = @syntax.MapVisitor::visit_Impl(
        effects,
        lower_project_item(item, context),
      )
      rust_print_impl(buf, result, project=true)
      Some(result)
    } else {
      None
    }
    let preview = buf.to_string()
    if approved && effects.needs_scope && !emitted_scope {
      emitted_scope = true
      out.write_string(receiver_scope_runtime)
      out.write_char('\n')
    }
    if context.checked_slice_used.val && !emitted_prefix {
      emitted_prefix = true
      out.write_string(checked_slice_runtime)
      out.write_char('\n')
    }
    if context.clock_used.val && !emitted_clock {
      emitted_clock = true
      out.write_string(clock_runtime)
      out.write_char('\n')
    }
    if context.map_used.val && !emitted_map {
      emitted_map = true
      out.write_string(owned_map_runtime)
      out.write_char('\n')
    }
    if context.slice_used.val && !emitted_slice {
      emitted_slice = true
      let helper =
        #|fn mbt_string_slice(value: &str, start: usize, end: usize) -> String {
        #|    let units: Vec<_> = value.encode_utf16().collect();
        #|    let end = if end == usize::MAX { units.len() } else { end };
        #|    String::from_utf16(&units[start..end]).expect("string slice splits a surrogate pair")
        #|}
        #|fn mbt_string_find(value: &str, needle: &str) -> Option<i32> {
        #|    value.find(needle).map(|byte| value[..byte].encode_utf16().count() as i32)
        #|}
      out.write_string(helper)
      out.write_char('\n')
    }
    out.write_string(
      "// MoonBit declaration \{index}, line \{loc.start.lnum}\n",
    )
    let rejection = if lowered is None {
      Some(context.reason.val)
    } else if effects.rejection is Some(reason) {
      Some(reason)
    } else if lowered is Some(result) &&
      project_rejection(result) is Some(reason) {
      Some(if context.reason.val == "" { reason } else { context.reason.val })
    } else if preview.contains("\u0000") {
      Some("printer: " + preview_issue(preview))
    } else if preview.is_empty() {
      Some("printer produced no Rust item for this declaration")
    } else {
      None
    }
    if rejection is Some(reason) {
      let title = match item {
        TopFuncDef(fun_decl~, ..) => {
          let owner = match fun_decl.type_name {
            Some({ name: Ident(name~), .. }) => name + "::"
            _ => ""
          }
          "fn " + owner + fun_decl.name.name + ": "
        }
        TopTypeDef(t) => "type " + t.tycon + ": "
        TopLetDef(binder~, ..) => "let " + binder.name + ": "
        _ => ""
      }
      let entry = "declaration \{index}, line \{loc.start.lnum}: \{title}\{reason}"
      report.push(entry)
      if document is Some(doc) {
        let decl = doc.declarations[index - 1]
        notes.next = inside
        while notes.next < notes.notes.length() &&
              notes.notes[notes.next].1 < decl.stop {
          notes.next += 1
        }
        let original = doc.span(decl.start, decl.stop)
        if draft {
          let needs_sketch = preview.is_empty() || context.reason.val != ""
          let (issues, checked_item) = draft_analysis(
            item, context, effects, needs_sketch,
          )
          if !issues.is_empty() {
            out.write_string(
              "// Unproven sites in MoonBit declaration \{index}:\n",
            )
          }
          for issue in issues {
            let ((line, offset), why) = issue
            out.write_string(
              "//   line \{line}: \{why} (source offset \{offset})\n",
            )
          }
          out.write_string("// UNPROVEN: \{entry}\n")
          for line in original.split("\n") {
            out.write_string("// | ")
            out.write_string(line.to_owned())
            out.write_char('\n')
          }
          // Even when an early gate failed, the diagnostic visitor retains
          // the refused parents and still rewrites their verified children.
          let sketch = if needs_sketch {
            let partial = RustWriter::new()
            rust_print_impl(partial, checked_item, project=true)
            partial.to_string()
          } else {
            preview
          }
          sketches.write_string(sketch)
          out.write_string(without_issues(sketch))
          out.write_char('\n')
        } else {
          out.write_string(rejected_source(original, entry))
        }
      } else {
        let escaped = entry
          .replace_all(old="\\", new="\\\\")
          .replace_all(old="\"", new="\\\"")
          .replace_all(old="\n", new="\\n")
          .replace_all(old="\r", new="\\r")
        out.write_string(
          "compile_error!(\"untranslated MoonBit: \{escaped}, original source unavailable for declaration \{index}\");\n",
        )
      }
    } else {
      out.write_string(preview)
      if document is Some(doc) {
        notes.outside(out, doc.declarations[index - 1].stop)
      }
      out.write_char('\n')
    }
  }
  notes.outside(out, 2147483647)
  let output = out.to_string()
  if !draft {
    return output
  }
  let used = sketches.to_string()
  let missing : Array[String] = []
  for
    (name, pattern, defined) in [
      ("mbt_string_slice", "mbt_string_slice(", emitted_slice),
      ("mbt_string_find", "mbt_string_find(", emitted_slice),
      ("MbtMap", "MbtMap", emitted_map),
      ("mbt_now_ms", "mbt_now_ms(", emitted_clock),
      ("mbt_prefix", ".mbt_prefix(", emitted_prefix),
      ("MbtScope", "MbtScope::", emitted_scope),
    ] {
    if !defined && used.contains(pattern) {
      missing.push(name)
    }
  }
  if !missing.is_empty() {
    "// Draft runtime helpers: " +
    missing.join(", ") +
    " may need definitions.\n" +
    output
  } else {
    output
  }
}

///|
fn rejected_source(original : String, entry : String) -> String {
  let mut delimiter = "#"
  while original.contains("\"\{delimiter}") || entry.contains("\"\{delimiter}") {
    delimiter += "#"
  }
  "compile_error!(r\{delimiter}\"untranslated MoonBit: \{entry}\n\{original}\"\{delimiter});\n"
}

///|
/// Keep the reason beside the strict marker. Expression printers can use
/// temporary writers and embed their output in another buffer.
fn RustWriter::incomplete(self : RustWriter, reason : String) -> Unit {
  self.write_char('\u0000')
  self.write_string(reason)
  self.write_char('\u0000')
}

///|
fn preview_issue(preview : String) -> String {
  let parts = preview.split("\u0000")
  ignore(parts.next())
  parts.next().unwrap().to_owned()
}

///|
/// Remove complete marker pairs from a sketch after the strict decision.
fn without_issues(preview : String) -> String {
  let parts = preview.split("\u0000")
  let output = StringBuilder()
  while parts.next() is Some(text) {
    output.write_string(text.to_owned())
    ignore(parts.next())
  }
  output.to_string()
}

///|
/// Collect draft evidence separately. A failed gate must not short-circuit
/// the remaining passes or modify runtime choices for later declarations.
priv struct DraftSites {
  issues : Map[((Int32, Int32), String), Bool]
}

///|
fn DraftSites::add(
  self : DraftSites,
  position : (Int32, Int32),
  reason : String,
) -> Unit {
  self.issues[(position, reason)] = true
}

///|
fn draft_analysis(
  item : @syntax.Impl,
  context : ProjectContext,
  effects : ProjectEffects,
  needs_sketch : Bool,
) -> (Array[((Int32, Int32), String)], @syntax.Impl) {
  let sites = DraftSites::{ issues: Map([]), }
  ignore(audited_source(item, sites=Some(sites)))
  // A refusal can leave part of the source tree unchanged. Retain the
  // source checks and inspect the actual sketch after recovery as well.
  if needs_sketch {
    ignore(project_rejection(item, sites=Some(sites)))
  }
  let analysis = {
    ..context,
    reason: Ref(""),
    sites: Some(sites),
    checked_slice_used: Ref(false),
    clock_used: Ref(false),
    map_used: Ref(false),
    slice_used: Ref(false),
  }
  let calls = { ..effects, rejection: None, sites: Some(sites), }
  let lowered = lower_project_item(item, analysis)
  let result = @syntax.MapVisitor::visit_Impl(calls, lowered)
  ignore(project_rejection(result, sites=Some(sites)))
  let issues = sites.issues.keys().collect()
  issues.sort_by(fn(a, b) { a.compare(b) })
  (issues, result)
}

///|
fn expr_position(expr : @syntax.Expr) -> (Int32, Int32) {
  // Chained calls share their receiver's starting offset. The method name
  // distinguishes all occurrences, including two trim()s on the same line.
  let start = match expr {
    DotApply(method_name~, ..) => method_name.loc.start
    _ => expr.loc().start
  }
  (start.lnum, start.cnum)
}
