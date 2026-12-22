// Source identity and diagnostics shared by every compiler phase.

export struct SemanticLocation {
  line: int
  column: int
  offset: int
}

export struct SemanticSpan {
  start: SemanticLocation
  end: SemanticLocation
}

export class Diagnostic {
  severity: string
  message: string
  span: SemanticSpan
  module: string
  replacement: string = ""
}

export class SourceFile {
  path: string
  source: string
  // Physical location for debug information. The logical path stays
  // authoritative for imports and diagnostics.
  physicalPath: string = ""
  // Function bodies are left out; see `declarationsOnly`.
  stub: bool = false
}
