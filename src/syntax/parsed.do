// For tests: the tree of a source that must be correct.

import { Parser } from "./parser"
import { Program } from "./ast"

export function parse(source: string): Program {
  program := Parser { source }.parse() else issue {
    panic("${issue.span.start.line}:${issue.span.start.column}: ${issue.message}")
  }
  return program
}
