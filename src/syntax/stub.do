// Sources without their function bodies.
//
// Other modules never depend on a body, so a module that has not changed can
// be loaded from its declarations alone. Everything else stays as written, on
// the same line.

import { BodyRange } from "./parser"

export function declarationsOnly(source: string, bodies: BodyRange[]): string {
  ordered := bodies.cloneMutable()
  ordered.sort((a, b) => if a.start != b.start then a.start - b.start else b.end - a.end)
  let text = ""
  let at = 0
  for body of ordered {
    // A nested function's body is already gone.
    if body.start < at { continue }
    text += source.substring(at, body.start) + (if body.block then "{" else "0")
    for index of body.start..<body.end { if source[index] == '\n' { text += "\n" } }
    if body.block { text += "}" }
    at = body.end
  }
  return text + source.substring(at, source.length)
}
