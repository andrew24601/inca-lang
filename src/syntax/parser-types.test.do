import { Assert } from "std/assert"
import { Parser } from "./parser"
import { parse } from "./parsed"
import { ClassDeclaration, NamedType, TypeAliasDeclaration } from "./ast"

function parseFailure(source: string): Parser {
  parser := Parser { source }
  case parser.parse() {
    _: Failure -> { }
    _ -> { panic("expected parse failure for: " + source) }
  }
  return parser
}

export function testTypeArgumentsShareOneListParser(): none {
  alias := parse("type Lookup = Map<string, Box<int>>").statements[0] as TypeAliasDeclaration else { panic("expected alias") }
  lookup := alias.type_ as NamedType else { panic("expected named type") }
  Assert.equal(lookup.typeArgs.length, 2)
  box := lookup.typeArgs[1] as NamedType else { panic("expected nested named type") }
  Assert.equal(box.name, "Box")
  Assert.equal(box.typeArgs.length, 1)

  class_ := parse("class Store implements Reader<string>, Sink<Box<int>> { }").statements[0] as ClassDeclaration else { panic("expected class") }
  Assert.equal(class_.implements_.length, 2)
  Assert.equal(class_.implements_[1].typeArgs.length, 1)
}

export function testMissingTypeNameIsReportedAtTheOffendingToken(): none {
  parser := parseFailure("type Broken = 42")
  Assert.equal(parser.failure!.message, "Expected a type name")
  Assert.equal(parser.failure!.span.start.offset, "type Broken = ".length)
}

export function testImplementsClauseAcceptsOnlyNominalTypes(): none {
  class_ := parse("class Store implements Reader<string> { }").statements[0] as ClassDeclaration else { panic("expected class") }
  Assert.equal(class_.implements_[0].name, "Reader")
  Assert.equal(class_.implements_[0].span.end.offset, "class Store implements Reader<string>".length)
  // Keyword types are type names elsewhere but never interfaces.
  parser := parseFailure("class Store implements none { }")
  Assert.equal(parser.failure!.span.start.offset, "class Store implements ".length)
}

export function testReadonlyAndWeakRecognizeBothCollectionSpellings(): none {
  for source of ["type T = readonly Map<string, int>", "type T = readonly ReadonlyMap<string, int>"] {
    alias := parse(source).statements[0] as TypeAliasDeclaration else { panic("expected alias") }
    named := alias.type_ as NamedType else { panic("expected named type") }
    Assert.equal(named.name, "ReadonlyMap")
  }
  Assert.stringContains(parseFailure("type T = weak ReadonlyMap<string, Node>").failure!.message, "for a weak reference to the map")
  Assert.stringContains(parseFailure("type T = weak ReadonlySet<Node>").failure!.message, "for a weak reference to the set")
}
