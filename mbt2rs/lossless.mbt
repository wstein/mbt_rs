///|
/// All coordinates are half-open offsets into a MoonBit String (UTF-16).
/// The handrolled AST uses scalar offsets, including absolute offsets after
/// the first line. Convert at the boundary, never by adding a byte column.
priv struct SourceFile {
  parts : Array[SourcePart]
  declarations : Array[SourceDecl]
}

///|
priv enum SourceTag {
  Token
  Gap
  Comment(Bool)
}

///|
priv struct SourcePart {
  start : Int32
  stop : Int32
  raw : String
  tag : SourceTag
}

///|
priv struct SourceDecl {
  item : @syntax.Impl
  start : Int32
  stop : Int32
}

///|
fn SourceFile::rebuild(self : SourceFile) -> String {
  let out = StringBuilder()
  for part in self.parts {
    match part.tag {
      Token | Comment(_) | Gap => out.write_string(part.raw)
    }
  }
  out.to_string()
}

///|
fn SourceFile::span(self : SourceFile, start : Int32, stop : Int32) -> String {
  let out = StringBuilder()
  for part in self.parts {
    if part.start >= stop {
      break
    }
    if part.stop <= start {
      continue
    }
    let left = start.max(part.start) - part.start
    let right = stop.min(part.stop) - part.start
    out.write_string(part.raw[left:right].to_owned())
  }
  out.to_string()
}

///|
/// CST nodes include semantic copies of children and omit some delimiters.
/// Lexical leaves supply the original spelling. Synthetic semicolons are
/// zero width. The gaps contain every
/// byte not covered by a physical token, including CRLF and final whitespace.
fn read_source(source : String, impls : @syntax.Impls) -> SourceFile? {
  let tree = @untyped_cst.parse_structure(source)
  let (from_tree, errors) = tree.to_impls()
  guard tree.diagnostics.is_empty() &&
    errors.is_empty() &&
    from_tree.length() == impls.length() else {
    return None
  }
  let parts : Array[SourcePart] = []
  let tokens : Array[(Int32, Int32, SourceTag)] = []
  fn walk(node : @untyped_cst.CstNode) -> Unit {
    if node.kind is Syntax_Token(kind) {
      let (a, b) = node.source_span
      let tag : SourceTag = if kind is TK_COMMENT {
        Comment(
          node.children
          .iter()
          .any(fn(child) { child.1.kind is Comment_InlineTrailing }),
        )
      } else {
        Token
      }
      tokens.push((a, b, tag))
    } else {
      for (_, child) in node.children {
        walk(child)
      }
    }
  }
  walk(tree.root)
  tokens.sort_by(fn(a, b) { a.0.compare(b.0) })
  let mut cursor = 0
  let mut previous_token : (Int32, Int32)? = None
  for (a, b, tag) in tokens {
    if a == b {
      continue
    }
    // Some nodes expose the same token again under a semantic label.
    // A $| interpolation token also owns the scalar spans of its embedded
    // arguments. Keep that lexical parent once. A crossing overlap, comment
    // overlap or an embedded token in any other parent remains invalid.
    if previous_token == Some((a, b)) {
      continue
    }
    if a < cursor &&
      previous_token is Some((left, right)) &&
      a >= left &&
      b <= right &&
      b > a &&
      tag is Token &&
      source[left:right].has_prefix("$|") {
      continue
    }
    previous_token = Some((a, b))
    guard a >= cursor && b > a && b <= source.length() else { return None }
    if tag is Comment(inline) &&
      (!source[a:b].has_prefix("//") || (inline && source[a:b].contains("\n"))) {
      return None
    }
    if cursor < a {
      parts.push(SourcePart::{
        start: cursor,
        stop: a,
        raw: source[cursor:a].to_owned(),
        tag: Gap,
      })
    }
    parts.push({ start: a, stop: b, raw: source[a:b].to_owned(), tag, })
    cursor = b
  }
  if cursor < source.length() {
    parts.push({
      start: cursor,
      stop: source.length(),
      raw: source[cursor:].to_owned(),
      tag: Gap,
    })
  }
  let declarations = []
  let mut previous = 0
  let mut scalar = 0
  let mut unit = 0
  let mut remaining = from_tree
  for item in impls {
    guard remaining is More(candidate, tail~) else { return None }
    guard item.json_repr().stringify() == candidate.json_repr().stringify() else {
      return None
    }
    let loc = item.loc()
    guard loc.start.cnum >= scalar && loc.end.cnum >= loc.start.cnum else {
      return None
    }
    guard source.offset_of_nth_char(loc.start.cnum - scalar, start=unit)
      is Some(start) else {
      return None
    }
    let stop = match
      source.offset_of_nth_char(loc.end.cnum - loc.start.cnum, start~) {
      Some(end) => end
      None if loc.end.cnum == source.char_length() => source.length()
      None => return None
    }
    scalar = loc.end.cnum
    unit = stop
    guard start >= previous && stop > start else { return None }
    declarations.push(SourceDecl::{ item: candidate, start, stop, })
    previous = stop
    remaining = tail
  }
  let doc = SourceFile::{ parts, declarations, }
  if @utf8.encode(doc.rebuild()) == @utf8.encode(source) {
    Some(doc)
  } else {
    None
  }
}
