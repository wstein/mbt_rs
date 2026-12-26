///|
/// The cursor belongs to a publication. Each note has one owner even if the
/// rewriter visits a synthetic expression with the same span a second time.
priv struct SourceNotes {
  notes : Array[(Int32, Int32, Bool, String)]
  mut next : Int32
}

///|
fn physical_notes(document : SourceFile?) -> SourceNotes {
  let notes = []
  let mut scalar = 0
  if document is Some(doc) {
    for part in doc.parts {
      if part.tag is Comment(inline) {
        notes.push((scalar, part.start, inline, part.raw))
      }
      scalar += part.raw.iter().count()
    }
  }
  { notes, next: 0, }
}

///|
priv struct RustWriter {
  text : StringBuilder
  source : SourceNotes?
}

///|
fn RustWriter::new(source~ : SourceNotes? = None) -> RustWriter {
  { text: StringBuilder(), source, }
}

///|
fn RustWriter::write_string(self : RustWriter, value : String) -> Unit {
  self.text.write_string(value)
}

///|
fn RustWriter::write_char(self : RustWriter, value : Char) -> Unit {
  self.text.write_char(value)
}

///|
fn RustWriter::to_string(self : RustWriter) -> String {
  self.text.to_string()
}

///|
fn RustWriter::before(
  self : RustWriter,
  offset : Int32,
  indent : Int32,
) -> Unit {
  guard self.source is Some(src) else { return }
  while src.next < src.notes.length() {
    let (pos, _, _, raw) = src.notes[src.next]
    if pos >= offset {
      break
    }
    self.write_string(raw)
    if !raw.has_suffix("\n") {
      self.write_char('\n')
    }
    rust_print_indent(self, indent)
    src.next += 1
  }
}

///|
fn RustWriter::statement_end(
  self : RustWriter,
  until : Int32,
  indent : Int32,
) -> Unit {
  self.write_char(';')
  if self.source is Some(src) && src.next < src.notes.length() {
    let (pos, _, inline, raw) = src.notes[src.next]
    if inline && pos < until {
      self.write_char(' ')
      self.write_string(raw)
      src.next += 1
    }
  }
  self.write_char('\n')
  rust_print_indent(self, indent)
}

///|
fn SourceNotes::outside(
  self : SourceNotes,
  out : StringBuilder,
  limit : Int32,
  inline~ : Bool = false,
) -> Unit {
  while self.next < self.notes.length() {
    let (_, unit, trailing, raw) = self.notes[self.next]
    if unit >= limit || (inline && !trailing) {
      break
    }
    if inline {
      out.write_char(' ')
    }
    out.write_string(raw)
    if !raw.has_suffix("\n") {
      out.write_char('\n')
    }
    self.next += 1
  }
}
