import { Assert as EditorAssert } from "std/assert"
import { Assert } from "std/assert"
import { Parser } from "./parser"
import { parse } from "./parsed"
import { Lexer, TokenType } from "./lexer"
import {
  ArrayType, IntLiteral, LongLiteral, DoubleLiteral, BinaryExpression, CallExpression, Identifier,
  MemberExpression, IndexExpression, UnaryExpression, FunctionDeclaration, ClassDeclaration, ArrayLiteral, Block,
  IfStatement, ExpressionStatement, ConstDeclaration, ReadonlyDeclaration, ImmutableBinding, LetDeclaration, TryStatement,
  StringLiteral, CharLiteral, LambdaExpression, TupleLiteral, AsyncExpression, RetireExpression, AsExpression, ConstructExpression,
  ActorCreationExpression, CaseExpression, EnumDeclaration, InterfaceDeclaration, NamedType, NoneLiteral, ObjectLiteral, RangePattern, TypeAliasDeclaration, UnionType, ValuePattern, YieldStatement,
  MockImportDirective, WeakType, CatchExpression, YieldBlockExpression, YieldBlockAssignmentStatement, DestructuringStatement, DotShorthand, ForOfStatement, ForStatement, WhileStatement, BreakStatement, ContinueStatement, WithStatement,
} from "./ast"
import type { Statement, Expression, TypeAnnotation } from "./ast"

function first(source: string): Statement {
  return parse(source).statements[0]
}

function firstExpression(source: string): Expression {
  case first(source) {
    statement: ExpressionStatement -> { return statement.expression }
    _ -> { panic("expected expression statement") }
  }
}

function assertExpressionOffsets(expression: Expression, start: int, end: int): none {
  Assert.equal(expression.span.start.offset, start)
  Assert.equal(expression.span.end.offset, end)
}

export function testGenericCloserCursorPreservesLookaheadAndSpans(): none {
  for source of ["> tail", ">> tail", ">>> tail"] {
    parser := Parser { source }
    parser.tokens = Lexer { source }.tokenize()
    tokenCount := parser.tokens.length
    closers := source.length - 5
    for part of 0..<closers {
      closer := parser.expect(TokenType.Greater)
      Assert.equal(closer.offset, part)
      Assert.equal(closer.column, part + 1)
      Assert.equal(closer.length, 1)
      Assert.equal(parser.text(closer), ">")
      Assert.equal(parser.previousEnd().offset, part + 1)
      Assert.isTrue(parser.previousIs(TokenType.Greater))
      Assert.isTrue(parser.sameLineAsPrevious())
      if part + 1 < closers {
        Assert.equal(parser.current().offset, part + 1)
        Assert.equal(parser.peek(closers - part - 1).kind, TokenType.Identifier)
        Assert.equal(parser.peek(99).kind, TokenType.EndOfFile)
        Assert.isTrue(parser.immediatelyAfterPrevious())
      }
    }
    Assert.equal(parser.current().kind, TokenType.Identifier)
    Assert.isFalse(parser.immediatelyAfterPrevious())
    Assert.equal(parser.tokens.length, tokenCount)
  }
}

export function testGenericCloserCursorKeepsNestedTypeSpansAndExpressionShifts(): none {
  parser := Parser { source: "type Deep = Box<Box<Box<int>>>\nfunction shift(): int => 64 >>> 2 >> 1" }
  program := parser.parse()!
  alias := program.statements[0] as TypeAliasDeclaration else { panic("expected alias") }
  outer := alias.type_ as NamedType else { panic("expected outer type") }
  middle := outer.typeArgs[0] as NamedType else { panic("expected middle type") }
  inner := middle.typeArgs[0] as NamedType else { panic("expected inner type") }
  Assert.equal(inner.span.end.offset + 1, middle.span.end.offset)
  Assert.equal(middle.span.end.offset + 1, outer.span.end.offset)
  function_ := program.statements[1] as FunctionDeclaration else { panic("expected function") }
  shift := function_.body as BinaryExpression else { panic("expected shift") }
  Assert.equal(shift.operator, ">>")
  left := shift.left as BinaryExpression else { panic("expected unsigned shift") }
  Assert.equal(left.operator, ">>>")
  // Parser reuse must reset the virtual cursor and previous token state.
  Assert.equal(parser.parse()!.statements.length, 2)
}

export function testGenericCloserCursorReportsExtraCloserAtExactOffset(): none {
  parser := Parser { source: "type Broken = Box<Box<int>>>" }
  parsed := parser.parse()
  case parsed { _: Failure -> { } _ -> { panic("expected parse failure") } }
  Assert.equal(parser.failure!.span.start.offset, parser.source.length - 1)
  Assert.equal(parser.failure!.message, "Expected an expression")
  Assert.equal(parser.tokens[parser.pos].kind, TokenType.GreaterGreaterGreater)
}

export function testParsesUnicodeCharacterLiteralsAsCodePoints(): none {
  program := parse("accent := '" + "é" + "'\nface := '" + "🙂" + "'")
  case program.statements[0] {
    binding: ImmutableBinding -> { case binding.value {
      literal: CharLiteral -> { Assert.equal(int(literal.value), 233, "decoded accent was " + string(int(literal.value))) }
      _ -> { panic("expected character literal") }
    } }
    _ -> { panic("expected binding") }
  }
  case program.statements[1] {
    binding: ImmutableBinding -> { case binding.value {
      literal: CharLiteral -> { Assert.equal(int(literal.value), 128578, "decoded face was " + string(int(literal.value))) }
      _ -> { panic("expected character literal") }
    } }
    _ -> { panic("expected binding") }
  }
}

export function testParsesNoneInTypeLiteralGenericAndPatternPositions(): none {
  program := parse("type Maybe = Result<string | none, none>\nvalue := none\nlegacy := null\nresult := case value { none -> 1, _ -> 0 }")
  case program.statements[0] {
    alias: TypeAliasDeclaration -> { case alias.type_ {
      result: NamedType -> {
        case result.typeArgs[0] {
          optional: UnionType -> { case optional.types[1] {
            noneType: NamedType -> { Assert.equal(noneType.name, "none") }
            _ -> { panic("expected none type") }
          } }
          _ -> { panic("expected optional type") }
        }
        case result.typeArgs[1] {
          noneType: NamedType -> { Assert.equal(noneType.name, "none") }
          _ -> { panic("expected none generic argument") }
        }
      }
      _ -> { panic("expected Result type") }
    } }
    _ -> { panic("expected type alias") }
  }
  case program.statements[1] {
    binding: ImmutableBinding -> { case binding.value {
      literal: NoneLiteral -> { Assert.equal(literal.sourceSpelling, "none") }
      _ -> { panic("expected none literal") }
    } }
    _ -> { panic("expected none binding") }
  }
  case program.statements[2] {
    binding: ImmutableBinding -> { case binding.value {
      literal: NoneLiteral -> { Assert.equal(literal.sourceSpelling, "null") }
      _ -> { panic("expected legacy none literal") }
    } }
    _ -> { panic("expected legacy binding") }
  }
  case program.statements[3] {
    binding: ImmutableBinding -> { case binding.value {
      expression: CaseExpression -> { case expression.arms[0].patterns[0] {
        pattern: ValuePattern -> { case pattern.value {
          literal: NoneLiteral -> { Assert.equal(literal.sourceSpelling, "none") }
          _ -> { panic("expected none pattern literal") }
        } }
        _ -> { panic("expected value pattern") }
      } }
      _ -> { panic("expected case expression") }
    } }
    _ -> { panic("expected case binding") }
  }
}

export function testParsesYieldBlockDeclarationsAndReassignment(): none {
  program := parse("function main(): int { let value <- { yield 1 }\nvalue <- { yield value + 1 }\nreturn value }")
  case program.statements[0] {
    fn: FunctionDeclaration -> { case fn.body {
      block: Block -> {
        case block.statements[0] {
          declaration: LetDeclaration -> { case declaration.value {
            _: YieldBlockExpression -> { }
            _ -> { panic("expected yield-block initializer") }
          } }
          _ -> { panic("expected let declaration") }
        }
        case block.statements[1] {
          assignment: YieldBlockAssignmentStatement -> { Assert.equal(assignment.name, "value") }
          _ -> { panic("expected yield-block reassignment") }
        }
      }
      _ -> { panic("expected function block") }
    } }
    _ -> { panic("expected function") }
  }
}

export function testParsesCatchExpression(): none {
  case first("error := catch { try load() }") {
    binding: ImmutableBinding -> { case binding.value {
      catch_: CatchExpression -> { Assert.equal(catch_.body.statements.length, 1) }
      _ -> { panic("expected catch expression") }
    } }
    _ -> { panic("expected immutable binding") }
  }
}

export function testParsesWeakFieldAndTypeQualifiers(): none {
  program := parse("class Node { weak parent: Node\nancestor: weak Node | null }")
  case program.statements[0] {
    class_: ClassDeclaration -> {
      Assert.equal(class_.fields[0].weak_, true)
      Assert.equal(class_.fields[1].weak_, false)
      case class_.fields[1].type_! {
        weak_: WeakType -> {
          Assert.equal(weak_.kind, "weak-type")
          case weak_.type_ {
            union_: UnionType -> { Assert.equal(union_.types.length, 2) }
            _ -> { panic("expected weak to qualify the complete union") }
          }
        }
        _ -> { panic("expected weak type") }
      }
    }
    _ -> { panic("expected class declaration") }
  }
}

export function testWeakPrefixesCompleteTypesAndGroupsCollections(): none {
  program := parse("class Node { a: weak Node | none\nb: (weak Node)[]\nc: weak (Node[])\nd: Map<string, weak Node>\ne: (weak Node) | none\nf: weak (Node | none)\nweak g: Node | none }")
  case program.statements[0] {
    class_: ClassDeclaration -> {
      Assert.equal(weakOperandKind(class_.fields[0].type_!), "union-type")
      case class_.fields[1].type_! {
        array: ArrayType -> { Assert.equal(array.elementType.kind, "weak-type") }
        _ -> { panic("expected an array of weak references") }
      }
      Assert.equal(weakOperandKind(class_.fields[2].type_!), "array-type")
      case class_.fields[3].type_! {
        named: NamedType -> { Assert.equal(named.typeArgs[1].kind, "weak-type") }
        _ -> { panic("expected a map with weak values") }
      }
      case class_.fields[4].type_! {
        union_: UnionType -> { Assert.equal(union_.types[0].kind, "weak-type") }
        _ -> { panic("expected a parenthesized weak union arm") }
      }
      Assert.equal(weakOperandKind(class_.fields[5].type_!), "union-type")
      Assert.equal(class_.fields[6].weak_, true)
    }
    _ -> { panic("expected class declaration") }
  }
}

function weakOperandKind(type_: TypeAnnotation): string {
  case type_ {
    weak_: WeakType -> { return weak_.type_.kind }
    _ -> { panic("expected weak type") }
  }
  return ""
}

export function testRejectsWeakUnionArmsAndBareWeakCollections(): none {
  assertFieldParseError("class Bad { f: A | weak B }", "'weak' must start the type and qualifies the whole union, as in 'weak (A | B)'")
  assertFieldParseError("class Bad { f: weak A | weak B }", "'weak' must start the type and qualifies the whole union, as in 'weak (A | B)'")
  assertFieldParseError("class Bad { f: weak weak A }", "'weak' qualifies a type at most once")
  assertFieldParseError("class Bad { f: readonly weak A[] }", "'readonly' cannot qualify a weak reference; write 'readonly (weak A)[]' for a readonly array of weak references")
  assertFieldParseError("class Bad { f: weak A[] }", "'weak A[]' is ambiguous; write '(weak A)[]' for an array of weak references or 'weak (A[])' for a weak reference to the array")
  assertFieldParseError("class Bad { weak f: A[] }", "'weak A[]' is ambiguous; write '(weak A)[]' for an array of weak references or 'weak (A[])' for a weak reference to the array")
  assertFieldParseError("class Bad { f: weak (A)[] }", "'weak (A)[]' is ambiguous; write '(weak A)[]' for an array of weak references or 'weak ((A)[])' for a weak reference to the array")
  assertFieldParseError("class Bad { f: weak readonly A[] }", "'weak readonly A[]' is ambiguous; write 'readonly (weak A)[]' for an array of weak references or 'weak (readonly A[])' for a weak reference to the array")
  assertFieldParseError("class Bad { f: weak A | B[] }", "'weak A | B[]' is ambiguous; write '(weak B)[]' for an array of weak references or 'weak (A | B[])' for a weak reference to the array")
  assertFieldParseError("class Bad { f: weak Map<string, A> }", "'weak Map<string, A>' is ambiguous; write 'Map<K, weak V>' for weak values or 'weak (Map<string, A>)' for a weak reference to the map")
  assertFieldParseError("class Bad { f: weak Set<int> }", "'weak Set<int>' is ambiguous; write 'weak (Set<int>)' for a weak reference to the set")

  parser := Parser { source: "class Bad { f: weak A | B[] }" }
  parsed := parser.parse()
  case parsed { _: Failure -> { } _ -> { panic("expected parse failure") } }
  Assert.equal(parser.failure!.span.start.column, 25)
}

export function testParsesFixedConstClassFields(): none {
  case first("class Circle { const kind = \"circle\"\nradius: double }") {
    class_: ClassDeclaration -> {
      Assert.equal(class_.fields[0].const_, true)
      Assert.equal(class_.fields[0].readonly_, false)
      Assert.isTrue(class_.fields[0].legacyConstSpan != none)
      case class_.fields[0].defaultValue! {
        value: StringLiteral -> { Assert.equal(value.value, "circle") }
        _ -> { panic("expected fixed string field") }
      }
    }
    _ -> { panic("expected class declaration") }
  }
}

export function testParsesLetFieldsAcrossNominalInterfaceAndNativeDeclarations(): none {
  program := parse("class State { let value: int\nprivate static let shared = 0\nlet weak parent: State | none }\nstruct Pair { let left, right: int }\ninterface Mutable { let value: int\nreadonly id: int\nname: string }\nimport class Native from \"native.hpp\" { static let count: int\nlet value: int }")
  case program.statements[0] {
    class_: ClassDeclaration -> {
      Assert.equal(class_.fields[0].let_, true)
      Assert.equal(class_.fields[1].let_, true)
      Assert.equal(class_.fields[1].static_, true)
      Assert.equal(class_.fields[1].private_, true)
      Assert.equal(class_.fields[2].let_, true)
      Assert.equal(class_.fields[2].weak_, true)
    }
    _ -> { panic("expected class declaration") }
  }
  case program.statements[1] {
    struct_: ClassDeclaration -> {
      Assert.equal(struct_.struct_, true)
      Assert.equal(struct_.fields[0].let_, true)
      Assert.equal(struct_.fields[0].names.length, 2)
    }
    _ -> { panic("expected struct declaration") }
  }
  case program.statements[2] {
    interface_: InterfaceDeclaration -> {
      Assert.equal(interface_.fields[0].let_, true)
      Assert.equal(interface_.fields[1].readonly_, true)
      Assert.equal(interface_.fields[2].let_, false)
      Assert.equal(interface_.fields[2].readonly_, false)
    }
    _ -> { panic("expected interface declaration") }
  }
  case program.statements[3] {
    native_: ClassDeclaration -> {
      Assert.equal(native_.native_, true)
      Assert.equal(native_.fields[0].static_, true)
      Assert.equal(native_.fields[0].let_, true)
      Assert.equal(native_.fields[1].let_, true)
    }
    _ -> { panic("expected native class declaration") }
  }
}

export function testRejectsConflictingFieldMutabilityModifiers(): none {
  parser := Parser { source: "class Bad { let readonly value: int }" }
  result := parser.parse()
  case result {
    _: Failure -> { }
    _ -> { panic("expected parse failure") }
  }
  Assert.equal(parser.failure!.message, "Field declarations accept only one of 'let', 'readonly', or 'const'")

  interfaceParser := Parser { source: "interface Bad { readonly let value: int }" }
  interfaceResult := interfaceParser.parse()
  case interfaceResult {
    _: Failure -> { }
    _ -> { panic("expected interface parse failure") }
  }
  Assert.equal(interfaceParser.failure!.message, "Interface fields accept only one of 'let' or 'readonly'")

  duplicateParser := Parser { source: "class Bad { static static value: int }" }
  duplicateResult := duplicateParser.parse()
  case duplicateResult {
    _: Failure -> { }
    _ -> { panic("expected duplicate modifier parse failure") }
  }
  Assert.stringContains(duplicateParser.failure!.message, "without duplicates")
}

export function testRetainsDeclarationDescriptions(): none {
  program := parse("class Tool \"A tool.\" { x \"x-axis\", y: int\nfunction run \"Runs.\"(input \"Payload.\": string): string => input }\ninterface Named \"A name.\" { value \"Value.\": string\nread \"Reads.\"(): string }\nenum State \"State.\" { Ready \"Ready now.\", Done }\ntype Label \"Label.\" = string\nreadonly version \"Version.\" = 1")
  case program.statements[0] {
    class_: ClassDeclaration -> {
      Assert.equal(class_.description, "A tool.")
      Assert.equal(class_.fields[0].descriptions[0], "x-axis")
      Assert.equal(class_.fields[0].descriptions[1], "")
      Assert.equal(class_.methods[0].description, "Runs.")
      Assert.equal(class_.methods[0].params[0].description, "Payload.")
    }
    _ -> { panic("expected described class") }
  }
  case program.statements[1] {
    interface_: InterfaceDeclaration -> {
      Assert.equal(interface_.description, "A name.")
      Assert.equal(interface_.fields[0].description, "Value.")
      Assert.equal(interface_.methods[0].description, "Reads.")
    }
    _ -> { panic("expected described interface") }
  }
  case program.statements[2] {
    enum_: EnumDeclaration -> {
      Assert.equal(enum_.description, "State.")
      Assert.equal(enum_.variants[0].description, "Ready now.")
    }
    _ -> { panic("expected described enum") }
  }
  case program.statements[3] {
    alias: TypeAliasDeclaration -> { Assert.equal(alias.description, "Label.") }
    _ -> { panic("expected described alias") }
  }
  case program.statements[4] {
    readonly_: ReadonlyDeclaration -> { Assert.equal(readonly_.description, "Version.") }
    _ -> { panic("expected described readonly") }
  }
}

export function testRecognizesDescriptionsWhenClassifyingShortFormMethods(): none {
  program := parse("class Tool { run \"Runs.\"(input: string): string => input\nstatic build \"Builds.\"<T>(value: T): T => value\nprivate reset \"Resets.\"(): void {} }")
  case program.statements[0] {
    class_: ClassDeclaration -> {
      Assert.equal(class_.fields.length, 0)
      Assert.equal(class_.methods.length, 3)
      Assert.equal(class_.methods[0].description, "Runs.")
      Assert.equal(class_.methods[1].description, "Builds.")
      Assert.equal(class_.methods[1].static_, true)
      Assert.equal(class_.methods[2].description, "Resets.")
      Assert.equal(class_.methods[2].private_, true)
    }
    _ -> { panic("expected class with described short-form methods") }
  }
}

function assertInt(expression: Expression, expected: int): none {
  case expression {
    value: IntLiteral -> { Assert.equal(value.kind, "int-literal"); Assert.equal(value.value, expected) }
    _ -> { panic("expected int literal") }
  }
}

function assertDouble(expression: Expression, expected: double): none {
  case expression {
    value: DoubleLiteral -> { Assert.equal(value.kind, "double-literal"); Assert.equal(value.value, expected) }
    _ -> { panic("expected double literal") }
  }
}

function assertLong(expression: Expression, expected: long): none {
  case expression {
    value: LongLiteral -> { Assert.equal(value.kind, "long-literal"); Assert.equal(value.value, expected) }
    _ -> { panic("expected long literal") }
  }
}

export function testParsesMockImportDirectives(): none {
  case first("mock import for \"../scene\" {\n  \"./event\" => \"./scene_event.mock\",\n  \"./model\" => \"./scene_model.mock\";\n  \"./render\" => \"./scene_render.mock\"\n}") {
    directive: MockImportDirective -> {
      Assert.equal(directive.kind, "mock-import-directive")
      Assert.equal(directive.sourcePattern, "../scene")
      Assert.equal(directive.mappings.length, 3)
      Assert.equal(directive.mappings[0].dependency, "./event")
      Assert.equal(directive.mappings[0].replacement, "./scene_event.mock")
      Assert.equal(directive.mappings[1].dependency, "./model")
      Assert.equal(directive.mappings[2].replacement, "./scene_render.mock")
      Assert.equal(directive.mappings[0].span.start.line, 2)
    }
    _ -> { panic("expected mock import directive") }
  }
}

export function testParsesPrimitiveLiterals(): none {
  intStmt := first("42")
  Assert.equal(intStmt.kind, "expression-statement")
  case intStmt {
    statement: ExpressionStatement -> { assertInt(statement.expression, 42) }
    _ -> { panic("expected expression statement") }
  }
  case first("3.14") {
    statement: ExpressionStatement -> { assertDouble(statement.expression, 3.14) }
    _ -> { panic("expected expression statement") }
  }
}

export function testParsesLongLiteralsWithoutIntTruncation(): none {
  case first("72623859790382856L") {
    statement: ExpressionStatement -> { assertLong(statement.expression, 72623859790382856L) }
    _ -> { panic("expected expression statement") }
  }
  case first("4294967295L") {
    statement: ExpressionStatement -> { assertLong(statement.expression, 4294967295L) }
    _ -> { panic("expected expression statement") }
  }
}

export function testParsesMinimumIntWithoutOverflowingBeforeNegation(): none {
  case first("-2147483648") {
    statement: ExpressionStatement -> { assertInt(statement.expression, -2147483647 - 1) }
    _ -> { panic("expected expression statement") }
  }
  case first("-2_147_483_648") {
    statement: ExpressionStatement -> { assertInt(statement.expression, -2147483647 - 1) }
    _ -> { panic("expected expression statement") }
  }
  case first("-0x80000000") {
    statement: ExpressionStatement -> { assertInt(statement.expression, -2147483647 - 1) }
    _ -> { panic("expected expression statement") }
  }
}

export function testParsesLargeDoubleLiteralsWithoutIntTruncation(): none {
  case first("86400000000000.0") {
    statement: ExpressionStatement -> { assertDouble(statement.expression, 86400000000000.0) }
    _ -> { panic("expected expression statement") }
  }
  case first("1.4142135623730951") {
    statement: ExpressionStatement -> {
      case statement.expression {
        value: DoubleLiteral -> { Assert.isTrue(value.value > 1.414 && value.value < 1.415) }
        _ -> { panic("expected double literal") }
      }
    }
    _ -> { panic("expected expression statement") }
  }
}

export function testPreservesOperatorPrecedence(): none {
  case first("1 + 2 * 3") {
    statement: ExpressionStatement -> {
      case statement.expression {
        expression: BinaryExpression -> {
          Assert.equal(expression.operator, "+")
          case expression.right {
            right: BinaryExpression -> { Assert.equal(right.operator, "*") }
            _ -> { panic("expected multiplicative right operand") }
          }
        }
        _ -> { panic("expected binary expression") }
      }
    }
    _ -> { panic("expected expression statement") }
  }
}

export function testParsesNullCoalescingRightAssociatively(): none {
  case first("cache ?? disk ?? fallback") {
    statement: ExpressionStatement -> { case statement.expression {
      outer: BinaryExpression -> {
        Assert.equal(outer.operator, "??")
        case outer.right {
          inner: BinaryExpression -> { Assert.equal(inner.operator, "??") }
          _ -> { panic("expected right-associated fallback") }
        }
      }
      _ -> { panic("expected coalescing expression") }
    } }
    _ -> { panic("expected expression statement") }
  }
}

export function testPreservesShiftPrecedenceWithoutGenericBinaryLevel(): none {
  case first("1 + 2 << 3 + 4") {
    statement: ExpressionStatement -> { case statement.expression {
      shift: BinaryExpression -> {
        Assert.equal(shift.operator, "<<")
        case shift.left { left: BinaryExpression -> { Assert.equal(left.operator, "+") } _ -> { panic("expected additive left operand") } }
        case shift.right { right: BinaryExpression -> { Assert.equal(right.operator, "+") } _ -> { panic("expected additive right operand") } }
      }
      _ -> { panic("expected shift expression") }
    } }
    _ -> { panic("expected expression statement") }
  }
}

export function testDistinguishesTupleLiteralsFromParenthesizedLambdas(): none {
  program := parse("empty := ()\ntuple := (1, 2)\nlambda := () => 1")
  case program.statements[0] { binding: ImmutableBinding -> { case binding.value {
    tuple: TupleLiteral -> { Assert.equal(tuple.elements.length, 0) }
    _ -> { panic("expected empty tuple") }
  } } _ -> { panic("expected empty tuple binding") } }
  case program.statements[1] { binding: ImmutableBinding -> { case binding.value {
    tuple: TupleLiteral -> { Assert.equal(tuple.elements.length, 2) }
    _ -> { panic("expected tuple") }
  } } _ -> { panic("expected tuple binding") } }
  case program.statements[2] { binding: ImmutableBinding -> { case binding.value {
    lambda: LambdaExpression -> { Assert.equal(lambda.params.length, 0) }
    _ -> { panic("expected parameterless lambda") }
  } } _ -> { panic("expected lambda binding") } }
}

export function testParsesPostfixCallsAndMembers(): none {
  case first("items.map(=> it * 2).length") {
    statement: ExpressionStatement -> {
      case statement.expression {
        expression: MemberExpression -> {
          Assert.equal(expression.kind, "member-expression")
          case expression.object {
            call: CallExpression -> {
              Assert.equal(call.kind, "call-expression")
              Assert.equal(call.args.length, 1)
            }
            _ -> { panic("expected call expression") }
          }
        }
        _ -> { panic("expected member expression") }
      }
    }
    _ -> { panic("expected expression statement") }
  }
}

export function testParsesTrailingLambdaAfterMethodCall(): none {
  case first("receiver.onMessage() { this.values.push(it) }") {
    statement: ExpressionStatement -> {
      case statement.expression {
        call: CallExpression -> {
          Assert.equal(call.args.length, 1)
          case call.args[0].value {
            lambda: LambdaExpression -> {
              Assert.equal(lambda.parameterless, true)
              Assert.equal(lambda.trailing, true)
              case lambda.body {
                body: Block -> { Assert.equal(body.statements.length, 1) }
                _ -> { panic("expected trailing lambda block") }
              }
            }
            _ -> { panic("expected trailing lambda argument") }
          }
        }
        _ -> { panic("expected call expression") }
      }
    }
    _ -> { panic("expected expression statement") }
  }
}

export function testParsesReadonlyArrayLiteral(): none {
  case first("readonly [1, 2]") {
    statement: ExpressionStatement -> {
      case statement.expression {
        array: ArrayLiteral -> {
          Assert.equal(array.readonly_, true)
          Assert.equal(array.elements.length, 2)
        }
        _ -> { panic("expected readonly array literal") }
      }
    }
    _ -> { panic("expected expression statement") }
  }
}

export function testParsesReadonlyMapType(): none {
  case first("function read(value: readonly Map<string, SerialValue>): void { }") {
    fn: FunctionDeclaration -> {
      case fn.params[0].type_! {
        named: NamedType -> {
          Assert.equal(named.name, "ReadonlyMap")
          Assert.equal(named.typeArgs.length, 2)
        }
        _ -> { panic("expected readonly map named type") }
      }
    }
    _ -> { panic("expected function declaration") }
  }
}

export function testParsesReadonlySetType(): none {
  case first("function read(value: readonly Set<int>): void { }") {
    fn: FunctionDeclaration -> {
      case fn.params[0].type_! {
        named: NamedType -> {
          Assert.equal(named.name, "ReadonlySet")
          Assert.equal(named.typeArgs.length, 1)
        }
        _ -> { panic("expected readonly set named type") }
      }
    }
    _ -> { panic("expected function declaration") }
  }
}

export function testParsesExplicitGenericCalls(): none {
  program := parse("create<int>(1)\ncreate<string>{ value: \"ok\" }")
  for statement of program.statements {
    case statement {
      expression: ExpressionStatement -> {
        case expression.expression {
          call: CallExpression -> {
            Assert.equal(call.typeArgs.length, 1)
            Assert.equal(call.args.length, 1)
          }
          _ -> { panic("expected generic call") }
        }
      }
      _ -> { panic("expected expression statement") }
    }
  }
}

export function testParsesTypedTagCallsAndNormalizesChildren(): none {
  program := parse("view := <Panel title=\"Welcome\" onClick=>println(\"hello\")>\n  Hello {name}\n  <Icon name=\"star\"/>\n</Panel>\nother := <ui.Card<string> value={name}/>\nbutton := <Button onClick=>{ println(\"hello\") }/>")
  case program.statements[0] {
    binding: ImmutableBinding -> { case binding.value {
      call: CallExpression -> {
        Assert.equal(call.args.length, 3)
        Assert.equal(call.args[0].name, "title")
        Assert.equal(call.args[1].name, "onClick")
        case call.args[1].value { _: LambdaExpression -> { } _ -> { panic("expected lambda tag attribute") } }
        Assert.equal(call.args[2].name, "children")
        case call.args[2].value {
          children: ArrayLiteral -> {
            Assert.equal(children.elements.length, 3)
            case children.elements[0] { text: StringLiteral -> { Assert.equal(text.value, "Hello ") } _ -> { panic("expected text child") } }
            case children.elements[2] { _: CallExpression -> { } _ -> { panic("expected nested tag call") } }
          }
          _ -> { panic("expected tag children array") }
        }
      }
      _ -> { panic("expected tag call") }
    } }
    _ -> { panic("expected tag binding") }
  }
  case program.statements[1] {
    binding: ImmutableBinding -> { case binding.value {
      call: CallExpression -> {
        Assert.equal(call.typeArgs.length, 1)
        case call.callee { _: MemberExpression -> { } _ -> { panic("expected member tag callee") } }
      }
      _ -> { panic("expected member tag call") }
    } }
    _ -> { panic("expected member tag binding") }
  }
  case program.statements[2] {
    binding: ImmutableBinding -> { case binding.value {
      call: CallExpression -> { case call.args[0].value {
        lambda: LambdaExpression -> { case lambda.body { _: Block -> { } _ -> { panic("expected block lambda body") } } }
        _ -> { panic("expected block lambda tag attribute") }
      } }
      _ -> { panic("expected button tag call") }
    } }
    _ -> { panic("expected button tag binding") }
  }
}

export function testParsesGreaterComparisonsInsideDelimitedTagShorthandAttributes(): none {
  parse("button := <Button onClick=>{ if files.length > 0 { show() } }/>")
}

export function testParsesGreaterComparisonsInsideParenthesizedTagShorthandAttributes(): none {
  parse("badge := <Badge visible=>(count > 0)/>")
}

export function testParsesGreaterComparisonsInsideArrayTagShorthandAttributes(): none {
  parse("list := <List values=>[count > 0]/>")
}

export function testParsesDirectDotShorthandTagAttributes(): none {
  program := parse("toolbar := <Toolbar displayMode=.IconOnly/>")
  case program.statements[0] {
    binding: ImmutableBinding -> { case binding.value {
      call: CallExpression -> { case call.args[0].value {
        shorthand: DotShorthand -> { Assert.equal(shorthand.name, "IconOnly") }
        _ -> { panic("expected dot-shorthand tag attribute") }
      } }
      _ -> { panic("expected tag call") }
    } }
    _ -> { panic("expected tag binding") }
  }
}

export function testDiagnosesMalformedTypedTags(): none {
  mismatch := Parser { source: "value := <Foo></Bar>" }
  mismatchResult := mismatch.parse()
  case mismatchResult { _: Failure -> { } _ -> { panic("expected mismatched tag failure") } }
  Assert.stringContains(mismatch.failure!.message, "does not match")

  duplicate := Parser { source: "value := <Foo id=1 id=2/>" }
  duplicateResult := duplicate.parse()
  case duplicateResult { _: Failure -> { } _ -> { panic("expected duplicate attribute failure") } }
  Assert.equal(duplicate.failure!.message, "Duplicate tag attribute 'id'")

  children := Parser { source: "value := <Foo children={items}>text</Foo>" }
  childrenResult := children.parse()
  case childrenResult { _: Failure -> { } _ -> { panic("expected children conflict failure") } }
  Assert.stringContains(children.failure!.message, "both a 'children' attribute")

  bareExpression := Parser { source: "value := <Foo id=value/>" }
  bareResult := bareExpression.parse()
  case bareResult { _: Failure -> { } _ -> { panic("expected bare expression failure") } }
  Assert.stringContains(bareExpression.failure!.message, "requires a scalar literal, dot shorthand, or '{expression}'")
}

export function testParsesConsecutiveTypedTagStatements(): none {
  program := parse("<First/>\n<Second/>")
  Assert.equal(program.statements.length, 2)
  for statement of program.statements { case statement { expression: ExpressionStatement -> { case expression.expression { _: CallExpression -> { } _ -> { panic("expected tag call") } } } _ -> { panic("expected expression statement") } } }
}

export function testParsesTemplateInterpolationInsideTagExpression(): none {
  program := parse("value := <Text content={`hello \${name}`}/>")
  case program.statements[0] {
    binding: ImmutableBinding -> { case binding.value {
      call: CallExpression -> { case call.args[0].value {
        string_: StringLiteral -> { Assert.equal(string_.interpolations.length, 1) }
        _ -> { panic("expected interpolated tag attribute") }
      } }
      _ -> { panic("expected tag call") }
    } }
    _ -> { panic("expected tag binding") }
  }
}

export function testParsesActorConcurrencyExpressions(): none {
  program := parse("worker := Actor<Worker>(42)\npromise := async worker.run()\nstate := retire worker\n")
  case program.statements[0] {
    binding: ImmutableBinding -> {
      case binding.value {
        actor: ActorCreationExpression -> { Assert.equal(actor.className, "Worker"); Assert.equal(actor.args.length, 1) }
        _ -> { panic("expected actor creation") }
      }
    }
    _ -> { panic("expected actor binding") }
  }
  case program.statements[1] {
    binding: ImmutableBinding -> {
      case binding.value {
        async_: AsyncExpression -> {
          case async_.expression {
            inner: Expression -> {
              case inner {
                call: CallExpression -> { Assert.equal(call.kind, "call-expression") }
                _ -> { panic("expected async call") }
              }
            }
            _ -> { panic("expected async call") }
          }
        }
        _ -> { panic("expected async expression") }
      }
    }
    _ -> { panic("expected promise binding") }
  }
  case program.statements[2] {
    binding: ImmutableBinding -> {
      case binding.value {
        retire_: RetireExpression -> { Assert.equal(retire_.actor.kind, "identifier") }
        _ -> { panic("expected retire expression") }
      }
    }
    _ -> { panic("expected retired state binding") }
  }
}

export function testParsesAsyncValueBlock(): none {
  case first("async { value := 42\nyield value }") {
    statement: ExpressionStatement -> {
      case statement.expression {
        async_: AsyncExpression -> {
          case async_.expression {
            block: Block -> { Assert.equal(block.kind, "block"); Assert.equal(block.statements.length, 2) }
            _ -> { panic("expected async block") }
          }
        }
        _ -> { panic("expected async expression") }
      }
    }
    _ -> { panic("expected expression statement") }
  }
}

export function testPreservesReadonlyInterfaceFields(): none {
  case first("interface Payload { readonly value: int\nmutable: string }") {
    interface_: InterfaceDeclaration -> {
      Assert.equal(interface_.fields[0].readonly_, true)
      Assert.equal(interface_.fields[1].readonly_, false)
    }
    _ -> { panic("expected interface declaration") }
  }
}

export function testSeparatesGenericNamedCallsAcrossLines(): none {
  program := parse("first := createChannel<int>{ capacity: 1 }\nsecond := createChannel<string>{ capacity: 2 }")
  Assert.equal(program.statements.length, 2)
}

export function testParsesDeclarationElseForms(): none {
  program := parse(`
    value := load() else error { return }
    typed: int := maybe() else { return }
    _ := save() else failure { println(failure) }
  `)
  Assert.equal(program.statements.length, 3)
  case program.statements[0] {
    binding: ImmutableBinding -> {
      Assert.equal(binding.else_ != none, true)
      Assert.equal(binding.failureName, "error")
    }
    _ -> { panic("expected declaration-else binding") }
  }
  case program.statements[1] {
    binding: ImmutableBinding -> {
      Assert.equal(binding.else_ != none, true)
      Assert.equal(binding.failureName, none)
    }
    _ -> { panic("expected typed declaration-else binding") }
  }
  case program.statements[2] {
    binding: ImmutableBinding -> {
      Assert.equal(binding.name, "_")
      Assert.equal(binding.failureName, "failure")
    }
    _ -> { panic("expected discard declaration-else binding") }
  }
}

export function testParsesAsNarrowingBeforeDeclarationElse(): none {
  program := parse("value := raw as bool else { return }")
  case program.statements[0] {
    binding: ImmutableBinding -> {
      case binding.value {
        as_: AsExpression -> {
          Assert.equal(as_.kind, "as-expression")
          case as_.targetType {
            named: NamedType -> { Assert.equal(named.name, "bool") }
            _ -> { panic("expected named as target") }
          }
        }
        _ -> { panic("expected as expression") }
      }
      Assert.equal(binding.else_ != none, true)
    }
    _ -> { panic("expected declaration-else binding") }
  }
}

export function testParsesTryValueDeclarations(): none {
  program := parse(`
    try const first = load()
    try readonly second = load()
    try let third = load()
  `)
  Assert.equal(program.statements.length, 3)
  case program.statements[0] {
    try_: TryStatement -> { case try_.binding { declaration: ConstDeclaration -> { Assert.equal(declaration.name, "first") }
      _ -> { panic("expected const try binding") } } }
    _ -> { panic("expected try statement") }
  }
  case program.statements[1] {
    try_: TryStatement -> { case try_.binding { declaration: ReadonlyDeclaration -> { Assert.equal(declaration.name, "second") }
      _ -> { panic("expected readonly try binding") } } }
    _ -> { panic("expected try statement") }
  }
  case program.statements[2] {
    try_: TryStatement -> { case try_.binding { declaration: LetDeclaration -> { Assert.equal(declaration.name, "third") }
      _ -> { panic("expected let try binding") } } }
    _ -> { panic("expected try statement") }
  }
}

export function testParsesTypedTryBinding(): none {
  program := parse("try value: long := load()")
  case program.statements[0] {
    try_: TryStatement -> { case try_.binding {
      binding: ImmutableBinding -> {
        Assert.equal(binding.name, "value")
        case binding.type_! {
          type_: NamedType -> { Assert.equal(type_.name, "long") }
          _ -> { panic("expected named try binding type") }
        }
      }
      _ -> { panic("expected typed immutable try binding") }
    } }
    _ -> { panic("expected try statement") }
  }
}

export function testParsesMultipleValuePatternsAsAlternatives(): none {
  program := parse(`result := case ext {
    ".html" | ".htm" -> "text/html",
    _ -> "unknown"
  }`)
  case program.statements[0] {
    statement: ImmutableBinding -> { case statement.value {
      expression: CaseExpression -> {
        Assert.equal(expression.arms[0].patterns.length, 2)
        Assert.equal(expression.arms[0].patterns[0].kind, "value-pattern")
        Assert.equal(expression.arms[0].patterns[1].kind, "value-pattern")
      }
      _ -> { panic("expected case expression") }
    } }
    _ -> { panic("expected immutable binding") }
  }
}

export function testParsesFiniteAndOpenEndedCaseRangePatterns(): none {
  program := parse("result := case value { 1..5 -> 1, 6..<10 -> 2, 10.. -> 3, ..<0 -> 4, _ -> 5 }")
  case program.statements[0] {
    statement: ImmutableBinding -> { case statement.value {
      expression: CaseExpression -> {
        Assert.equal(expression.arms.length, 5)
        case expression.arms[0].patterns[0] {
          range: RangePattern -> {
            Assert.equal(range.inclusive, true)
          }
          _ -> { panic("expected inclusive range pattern") }
        }
        case expression.arms[1].patterns[0] {
          range: RangePattern -> { Assert.equal(range.inclusive, false) }
          _ -> { panic("expected exclusive range pattern") }
        }
        case expression.arms[2].patterns[0] {
          range: RangePattern -> { Assert.equal(range.inclusive, true) }
          _ -> { panic("expected lower-bounded range pattern") }
        }
        case expression.arms[3].patterns[0] {
          range: RangePattern -> { Assert.equal(range.inclusive, false) }
          _ -> { panic("expected upper-bounded range pattern") }
        }
      }
      _ -> { panic("expected case expression") }
    } }
    _ -> { panic("expected immutable binding") }
  }
}

export function testParsesExpressionResultElseAsDiscardBinding(): none {
  program := parse("save() else error { println(error) }")
  case program.statements[0] {
    binding: ImmutableBinding -> {
      Assert.equal(binding.name, "_")
      Assert.equal(binding.failureName, "error")
      Assert.equal(binding.else_ != none, true)
    }
    _ -> { panic("expected result-else discard binding") }
  }
}

export function testPreservesTemplateInterpolationParts(): none {
  case first("`hello \${name}!`") {
    statement: ExpressionStatement -> {
      case statement.expression {
        value: StringLiteral -> {
          Assert.equal(value.kind, "string-literal")
          Assert.equal(value.parts.length, 3)
        }
        _ -> { panic("expected string literal") }
      }
    }
    _ -> { panic("expected expression statement") }
  }
}

export function testRequiresTemplateInterpolationEndToken(): none {
  parser := Parser { source: "function message(): string => \"value: \${42" }
  result := parser.parse()
  case result {
    _: Failure -> { }
    _ -> { panic("expected parse failure") }
  }
  Assert.equal(parser.failure!.message, "Expected end of string interpolation")
}

export function testParsesBindingsFunctionsAndClasses(): none {
  program := parse(`
    readonly answer: int = 42
    function double(value: int): int => value * 2
    class Point {
      x, y: double
      function length(): double => x * x + y * y
    }
  `)
  Assert.equal(program.statements.length, 3)
  Assert.equal(program.statements[0].kind, "readonly-declaration")
  case program.statements[1] {
    functionDecl: FunctionDeclaration -> {
      Assert.equal(functionDecl.name, "double")
      Assert.equal(functionDecl.params.length, 1)
    }
    _ -> { panic("expected function declaration") }
  }
  case program.statements[2] {
    classDecl: ClassDeclaration -> {
      Assert.equal(classDecl.name, "Point")
      Assert.equal(classDecl.fields.length, 1)
      Assert.equal(classDecl.methods.length, 1)
    }
    _ -> { panic("expected class declaration") }
  }
}

export function testPreservesStructDeclarations(): none {
  case first("struct Point { x: int }") {
    structDecl: ClassDeclaration -> { Assert.equal(structDecl.struct_, true) }
    _ -> { panic("expected struct declaration") }
  }
}

export function testParsesClassDestructorBody(): none {
  case first("class Resource { destructor { println(\"closed\") } }") {
    classDecl: ClassDeclaration -> {
      Assert.isTrue(classDecl.destructor_ != none)
      Assert.equal(classDecl.destructor_!.statements.length, 1)
    }
    _ -> { panic("expected class declaration") }
  }
}

export function testParsesTypesCollectionsAndIfStatements(): none {
  program := parse(`
    values: int[] := [1, 2, 3]
    result := if values.length > 0 then values[0] else 0
    if result > 0 { return }
  `)
  Assert.equal(program.statements[0].kind, "immutable-binding")
  case program.statements[0] {
    binding: ImmutableBinding -> {
      case binding.value {
        values: ArrayLiteral -> { Assert.equal(values.elements.length, 3) }
        _ -> { panic("expected array literal") }
      }
    }
    _ -> { panic("expected immutable binding") }
  }
  Assert.equal(program.statements[1].kind, "immutable-binding")
  Assert.equal(program.statements[2].kind, "if-statement")
  case program.statements[2] {
    ifStmt: IfStatement -> { Assert.equal(ifStmt.body.statements.length, 1) }
    _ -> { panic("expected if statement") }
  }
}

export function testTracksSourceSpans(): none {
  parser := Parser { source: "let value = 42" }
  program := parser.parse()!
  Assert.equal(program.span.start.line, 1)
  Assert.equal(program.span.start.column, 1)
  Assert.equal(program.statements[0].span.start.offset, 0)
  Assert.equal(program.statements[0].span.end.offset, 14)
}

export function testKeepsPostfixExpressionSpansTightAcrossTrailingTrivia(): none {
  case firstExpression("root.member   ;") {
    member: MemberExpression -> {
      assertExpressionOffsets(member, 0, 11)
      assertExpressionOffsets(member.object, 0, 4)
    }
    _ -> { panic("expected member expression") }
  }
  case firstExpression("call(1)   ;") {
    call: CallExpression -> { assertExpressionOffsets(call, 0, 7) }
    _ -> { panic("expected call expression") }
  }
  case firstExpression("items[0]   ;") {
    index: IndexExpression -> { assertExpressionOffsets(index, 0, 8) }
    _ -> { panic("expected index expression") }
  }
  case firstExpression("value!   ;") {
    assertion: UnaryExpression -> { assertExpressionOffsets(assertion, 0, 6) }
    _ -> { panic("expected non-null assertion") }
  }
  case firstExpression("value as string   ;") {
    narrowing: AsExpression -> { assertExpressionOffsets(narrowing, 0, 15) }
    _ -> { panic("expected as expression") }
  }
  case firstExpression("value as int[]   ;") {
    narrowing: AsExpression -> { assertExpressionOffsets(narrowing, 0, 14) }
    _ -> { panic("expected array as expression") }
  }
  case firstExpression("render{ value: 1 }   ;") {
    call: CallExpression -> { assertExpressionOffsets(call, 0, 18) }
    _ -> { panic("expected named call expression") }
  }
}

export function testTracksMultilineCallExpressionEndLocation(): none {
  case firstExpression("call(\n  1\n)   ;") {
    call: CallExpression -> {
      assertExpressionOffsets(call, 0, 11)
      Assert.equal(call.span.end.line, 3)
      Assert.equal(call.span.end.column, 2)
    }
    _ -> { panic("expected call expression") }
  }
}

export function testParsesQuotedStringMapKeys(): none {
  case first("options := { \"DOOF_STDLIB_ROOT\": absolutePath(\"../doof-stdlib\") }") {
    binding: ImmutableBinding -> {
      case binding.value {
        object: ObjectLiteral -> {
          Assert.equal(object.properties.length, 1)
          Assert.equal(object.properties[0].name, "DOOF_STDLIB_ROOT")
          case object.properties[0].value! {
            _: CallExpression -> { }
            _ -> { panic("expected map value expression") }
          }
        }
        _ -> { panic("expected string-keyed map literal") }
      }
    }
    _ -> { panic("expected immutable binding") }
  }
}

export function testParsesDotShorthandEnumMapKeys(): none {
  case first("piles: Map<Suit, int> := { .Spades: 1, .Hearts: 2 }") {
    binding: ImmutableBinding -> {
      case binding.value {
        object: ObjectLiteral -> {
          Assert.equal(object.properties.length, 2)
          case object.properties[0].key! {
            shorthand: DotShorthand -> { Assert.equal(shorthand.name, "Spades") }
            _ -> { panic("expected dot-shorthand map key") }
          }
          case object.properties[1].key! {
            shorthand: DotShorthand -> { Assert.equal(shorthand.name, "Hearts") }
            _ -> { panic("expected dot-shorthand map key") }
          }
        }
        _ -> { panic("expected enum-keyed map literal") }
      }
    }
    _ -> { panic("expected immutable binding") }
  }
}

export function testParsesIntegerMapKeys(): none {
  case first("labels: Map<int, string> := { 1: \"one\", 2L: \"two\" }") {
    binding: ImmutableBinding -> {
      case binding.value {
        object: ObjectLiteral -> {
          case object.properties[0].key! {
            key: IntLiteral -> { Assert.equal(key.value, 1) }
            _ -> { panic("expected integer map key") }
          }
          case object.properties[1].key! {
            key: LongLiteral -> { Assert.equal(key.value, 2L) }
            _ -> { panic("expected long map key") }
          }
        }
        _ -> { panic("expected integer-keyed map literal") }
      }
    }
    _ -> { panic("expected immutable binding") }
  }
}

export function testParsesAllExpressionMapKeyForms(): none {
  program := parse("enum Color { Red }\nchars: Map<char, int> := { 'x': 1 }\nbools: Map<bool, int> := { true: 1, false: 0 }\ncolors: Map<Color, int> := { Color.Red: 1 }\nfloats: Map<double, int> := { -1.5: 1 }")
  case program.statements[1] {
    binding: ImmutableBinding -> { case binding.value {
      object: ObjectLiteral -> { case object.properties[0].key! {
        _: CharLiteral -> { }
        _ -> { panic("expected character map key") }
      } }
      _ -> { panic("expected character-keyed map literal") }
    } }
    _ -> { panic("expected character map binding") }
  }
  case program.statements[2] {
    binding: ImmutableBinding -> { case binding.value {
      object: ObjectLiteral -> {
        Assert.equal(object.properties.length, 2)
        Assert.equal(object.properties[0].key!.kind, "bool-literal")
        Assert.equal(object.properties[1].key!.kind, "bool-literal")
      }
      _ -> { panic("expected bool-keyed map literal") }
    } }
    _ -> { panic("expected bool map binding") }
  }
  case program.statements[3] {
    binding: ImmutableBinding -> { case binding.value {
      object: ObjectLiteral -> { case object.properties[0].key! {
        member: MemberExpression -> { Assert.equal(member.property, "Red") }
        _ -> { panic("expected explicit enum map key") }
      } }
      _ -> { panic("expected enum-keyed map literal") }
    } }
    _ -> { panic("expected enum map binding") }
  }
  case program.statements[4] {
    binding: ImmutableBinding -> { case binding.value {
      object: ObjectLiteral -> { Assert.equal(object.properties[0].key!.kind, "unary-expression") }
      _ -> { panic("expected floating-keyed map literal") }
    } }
    _ -> { panic("expected floating map binding") }
  }
}

export function testParsesNamedConstructionFieldSpread(): none {
  case first("extended := ExtendedConfig { ...base, port: 9000 }") {
    binding: ImmutableBinding -> { case binding.value {
      construct: ConstructExpression -> {
        Assert.equal(construct.args.length, 1)
        Assert.equal(construct.args[0].name, "port")
        case construct.spread! {
          identifier: Identifier -> { Assert.equal(identifier.name, "base") }
          _ -> { panic("expected construction spread expression") }
        }
      }
      _ -> { panic("expected named construction") }
    } }
    _ -> { panic("expected immutable binding") }
  }
}

export function testParsesTypedLambdaParametersAndReturnTypes(): none {
  program := parse("loader := (path: string): SourceFile | null => null")
  case program.statements[0] {
    binding: ImmutableBinding -> {
      case binding.value {
        lambda: LambdaExpression -> {
          Assert.equal(lambda.params.length, 1)
          Assert.equal(lambda.params[0].name, "path")
          case lambda.params[0].type_! {
            _: NamedType -> { }
            _ -> { panic("expected named parameter type") }
          }
          case lambda.returnType! {
            _: UnionType -> { }
            _ -> { panic("expected union return type") }
          }
        }
        _ -> { panic("expected typed lambda") }
      }
    }
    _ -> { panic("expected lambda binding") }
  }
}

export function testParsesDiscardTargetsInLocalBindingContexts(): none {
  program := parse("function main(): none { for _, value of [(1, 2)] { println(value) }\nwith _ := [1, 2], _ := [3] { }\ncallback := (_: int, _: string): int => 1 }")
  case program.statements[0] {
    fn: FunctionDeclaration -> { case fn.body {
      block: Block -> {
        case block.statements[0] {
          loop: ForOfStatement -> {
            Assert.equal(loop.bindings.length, 2)
            Assert.equal(loop.bindings[0], "_")
            Assert.equal(loop.bindings[1], "value")
          }
          _ -> { panic("expected for-of statement") }
        }
        case block.statements[1] {
          with_: WithStatement -> {
            Assert.equal(with_.bindings.length, 2)
            Assert.equal(with_.bindings[0].name, "_")
            Assert.equal(with_.bindings[1].name, "_")
          }
          _ -> { panic("expected with statement") }
        }
        case block.statements[2] {
          binding: ImmutableBinding -> { case binding.value {
            lambda: LambdaExpression -> {
              Assert.equal(lambda.params.length, 2)
              Assert.equal(lambda.params[0].name, "_")
              Assert.equal(lambda.params[1].name, "_")
            }
            _ -> { panic("expected lambda") }
          } }
          _ -> { panic("expected lambda binding") }
        }
      }
      _ -> { panic("expected function block") }
    } }
    _ -> { panic("expected function") }
  }
}

export function testKeepsDiscardTargetsOutOfNamedParameters(): none {
  parameterParser := Parser { source: "function consume(_: int): none {}" }
  parameterResult := parameterParser.parse()
  case parameterResult { _: Failure -> { } _ -> { panic("expected named parameter parse failure") } }
  Assert.equal(parameterParser.failure!.message, "Expected named function parameter name")
}

export function testParsesStandaloneDiscardBinding(): none {
  program := parse("function main(): none { _ := compute() }")
  case program.statements[0] {
    function_: FunctionDeclaration -> { case function_.body {
      block: Block -> { case block.statements[0] {
        binding: ImmutableBinding -> {
          Assert.equal(binding.name, "_")
          Assert.equal(binding.else_, none)
        }
        _ -> { panic("expected discard binding") }
      } }
      _ -> { panic("expected function block") }
    } }
    _ -> { panic("expected function declaration") }
  }
}

export function testRetainsStructuredParseFailureLocation(): none {
  parser := Parser { source: "value := (path: string): int => path\nnext :=" }
  result := parser.parse()
  case result {
    _: Failure -> { }
    _ -> { panic("expected parse failure") }
  }
  Assert.equal(parser.failure!.message, "Expected an expression")
  Assert.equal(parser.failure!.span.start.line, 2)
  Assert.equal(parser.failure!.span.start.column, 8)
  Assert.equal(parser.failure!.span.start.offset > 0, true)
}

export function testParsesMemberComparisonInWhile(): none {
  parse("function f(): void { while index < raw.length { return } }")
}

export function testParsesLabeledLoopsAndExits(): none {
  program := parse("function run(items: int[]): none { outer: while true { inner: for item of items { if item == 0 { continue outer }\nbreak inner }\nbreak outer } }")
  case program.statements[0] {
    fn: FunctionDeclaration -> { case fn.body {
      body: Block -> { case body.statements[0] {
        outer: WhileStatement -> {
          Assert.equal(outer.label, "outer")
          case outer.body.statements[0] {
            inner: ForOfStatement -> {
              Assert.equal(inner.label, "inner")
              case inner.body.statements[1] {
                break_: BreakStatement -> { Assert.equal(break_.label, "inner") }
                _ -> { panic("expected labeled break") }
              }
            }
            _ -> { panic("expected labeled for-of") }
          }
          case outer.body.statements[1] {
            break_: BreakStatement -> { Assert.equal(break_.label, "outer") }
            _ -> { panic("expected outer labeled break") }
          }
        }
        _ -> { panic("expected labeled while") }
      } }
      _ -> { panic("expected function body") }
    } }
    _ -> { panic("expected function") }
  }
}

export function testDoesNotParseUppercaseConditionOperandAsConstruction(): none {
  program := parse("function f(signature: long): void { if signature != CENTRAL_DIRECTORY_SIGNATURE { return } }")
  case program.statements[0] {
    function_: FunctionDeclaration -> {
      case function_.body {
        body: Block -> {
          case body.statements[0] {
            if_: IfStatement -> {
              case if_.condition {
                binary: BinaryExpression -> { Assert.equal(binary.operator, "!=") }
                _ -> { panic("expected binary condition") }
              }
            }
            _ -> { panic("expected if statement") }
          }
        }
        _ -> { panic("expected function body") }
      }
    }
    _ -> { panic("expected function declaration") }
  }
}

export function testParsesBlockBodiedCaseExpressionArms(): none {
  case first("result := case value { f: Failure -> { Assert.fail(f.error.message)\nyield null } }") {
    binding: ImmutableBinding -> {
      case binding.value {
        case_: CaseExpression -> {
          case case_.arms[0].body {
            block: Block -> {
              Assert.equal(block.statements.length, 2)
              case block.statements[1] {
                _: YieldStatement -> { }
                _ -> { panic("expected yield statement") }
              }
            }
            _ -> { panic("expected block case arm") }
          }
        }
        _ -> { panic("expected case expression") }
      }
    }
    _ -> { panic("expected immutable binding") }
  }
}

export function testParsesNegatedDiagnosticCall(): none {
  parse("function f(): void { if !terminated { diagnostic(\"Unterminated block comment\", commentLine, commentColumn) } }")
}

export function testParsesNativeClassSurface(): none {
  program := parse("export import class Client from \"<client.hpp>\" as native::Client { value: int get(): int isolated static make(value: int): Client raw(): int => 7 label(): string { return \"ok\" } }")
  case program.statements[0] {
    class_: ClassDeclaration -> {
      Assert.equal(class_.exported, true)
      Assert.equal(class_.native_, true)
      Assert.equal(class_.nativeHeader, "<client.hpp>")
      Assert.equal(class_.nativeCppName, "native::Client")
      Assert.equal(class_.fields.length, 1)
      Assert.equal(class_.methods.length, 4)
      Assert.equal(class_.methods[0].bodyless, true)
      Assert.equal(class_.methods[1].static_, true)
      Assert.equal(class_.methods[1].isolated_, true)
      Assert.equal(class_.methods[1].bodyless, true)
      Assert.equal(class_.methods[2].bodyless, false)
      Assert.equal(class_.methods[3].bodyless, false)
    }
    _ -> { panic("expected native class declaration") }
  }
}

export function testParsesExportedIsolatedFunction(): none {
  program := parse("export isolated function compute(value: int): int => value")
  case program.statements[0] {
    function_: FunctionDeclaration -> {
      Assert.equal(function_.exported, true)
      Assert.equal(function_.isolated_, true)
    }
    _ -> { panic("expected isolated function declaration") }
  }
}

export function testParsesIsolatedClassMethodsWithoutFunctionKeyword(): none {
  program := parse("class Worker { isolated run(): int => 1\nisolated static create(): Worker => Worker {}\nprivate isolated helper(): int => 2 }")
  case program.statements[0] {
    class_: ClassDeclaration -> {
      Assert.equal(class_.methods.length, 3)
      Assert.equal(class_.methods[0].isolated_, true)
      Assert.equal(class_.methods[0].static_, false)
      Assert.equal(class_.methods[1].isolated_, true)
      Assert.equal(class_.methods[1].static_, true)
      Assert.equal(class_.methods[2].isolated_, true)
      Assert.equal(class_.methods[2].private_, true)
    }
    _ -> { panic("expected class declaration") }
  }
}

export function testPreservesDeprecatedFunctionClassMethodSpelling(): none {
  program := parse("class Worker { function run(): int => 1\nstatic function create(): Worker => Worker {} }")
  case program.statements[0] {
    class_: ClassDeclaration -> {
      Assert.equal(class_.methods[0].legacyMethodFunctionSpan != none, true)
      Assert.equal(class_.methods[1].legacyMethodFunctionSpan != none, true)
      Assert.equal(class_.methods[1].static_, true)
    }
    _ -> { panic("expected class declaration") }
  }
}

export function testParsesGenericNativeFunction(): none {
  program := parse("import function send<T>(value: T): void from \"native.hpp\" as native::send")
  case program.statements[0] {
    fn: FunctionDeclaration -> {
      Assert.equal(fn.typeParams.length, 1)
      Assert.equal(fn.typeParams[0], "T")
    }
    _ -> { panic("expected generic native function") }
  }
}

export function testPreservesGenericFunctionConstraints(): none {
  program := parse("function describe<T: Reflectable>(tool: T): string => T.metadata.name")
  case program.statements[0] {
    fn: FunctionDeclaration -> {
      Assert.equal(fn.typeParamConstraints.length, 1)
      case fn.typeParamConstraints[0].type_! {
        constraint: NamedType -> { Assert.equal(constraint.name, "Reflectable") }
        _ -> { panic("expected named constraint") }
      }
    }
    _ -> { panic("expected generic function") }
  }
}

export function testPreservesUnionGenericConstraints(): none {
  program := parse("function widen<T: int | long>(value: T): T => value")
  case program.statements[0] {
    fn: FunctionDeclaration -> {
      case fn.typeParamConstraints[0].type_! {
        constraint: UnionType -> {
          Assert.equal(constraint.types.length, 2)
          case constraint.types[0] {
            first: NamedType -> { Assert.equal(first.name, "int") }
            _ -> { panic("expected first named constraint member") }
          }
          case constraint.types[1] {
            second: NamedType -> { Assert.equal(second.name, "long") }
            _ -> { panic("expected second named constraint member") }
          }
        }
        _ -> { panic("expected union constraint") }
      }
    }
    _ -> { panic("expected generic function") }
  }
}

export function testParsesIsolatedNativeFunction(): none {
  program := parse("export import isolated function poll(): int from \"native.hpp\" as native::poll")
  case program.statements[0] {
    fn: FunctionDeclaration -> {
      Assert.equal(fn.exported, true)
      Assert.equal(fn.isolated_, true)
      Assert.equal(fn.bodyless, true)
      Assert.equal(fn.native_, true)
    }
    _ -> { panic("expected isolated native function") }
  }
}

export function testParsesIsolatedNativeClasses(): none {
  program := parse("import isolated class Channel from \"chan.hpp\" { isolated close(): bool }\nexport import isolated class Handle from \"chan.hpp\" { }\nimport class Plain from \"chan.hpp\" { }")
  for index of 0..<3 {
    case program.statements[index] {
      class_: ClassDeclaration -> {
        Assert.equal(class_.native_, true)
        Assert.equal(class_.nativeIsolated, index < 2)
        Assert.equal(class_.exported, index == 1)
      }
      _ -> { panic("expected native class") }
    }
  }
  assertFieldParseError("import isolated { x } from \"m\"", "Expected class or function after import isolated")
}

export function testParsesDestructuringDeclarationsAndAssignments(): none {
  program := parse("function main(): void { values := [1, 2, 3]\n[first, _, third] := values\nlet (left, right) = (1, 2)\n{ name as displayName, age } := Person { name: \"Ada\", age: 37 }\n[first, third] = values\n(left, right) = (3, 4)\n{ name as displayName } = Person { name: \"Grace\", age: 40 } }")
  case program.statements[0] {
    fn: FunctionDeclaration -> { case fn.body {
      block: Block -> {
        for i of 1..<7 {
          case block.statements[i] {
            destructuring: DestructuringStatement -> {
              if i == 1 { Assert.equal(destructuring.kind, "array-destructuring") }
              if i == 2 { Assert.equal(destructuring.kind, "positional-destructuring"); Assert.equal(destructuring.bindingKind, "let") }
              if i == 3 { Assert.equal(destructuring.kind, "named-destructuring"); Assert.equal(destructuring.namedBindings[0].alias, "displayName") }
              if i == 4 { Assert.equal(destructuring.kind, "array-destructuring-assignment") }
              if i == 5 { Assert.equal(destructuring.kind, "positional-destructuring-assignment") }
              if i == 6 { Assert.equal(destructuring.kind, "named-destructuring-assignment") }
            }
            _ -> { panic("expected destructuring statement") }
          }
        }
      }
      _ -> { panic("expected function block") }
    } }
    _ -> { panic("expected function") }
  }
}

export function testParsesLineLeadingArrayDestructuringAfterExpression(): none {
  program := parse("function main(): void { println(\"ready\")\n[first, second] := [1, 2] }")
  case program.statements[0] {
    fn: FunctionDeclaration -> { case fn.body {
      block: Block -> {
        Assert.equal(block.statements.length, 2)
        case block.statements[1] {
          destructuring: DestructuringStatement -> { Assert.equal(destructuring.kind, "array-destructuring") }
          _ -> { panic("expected array destructuring") }
        }
      }
      _ -> { panic("expected function block") }
    } }
    _ -> { panic("expected function") }
  }
}

export function testTreatsEveryLineLeadingArrayAsANewStatement(): none {
  program := parse("function main(): void { println(\"ready\")\n[1, 2, 3] }")
  case program.statements[0] {
    fn: FunctionDeclaration -> { case fn.body {
      block: Block -> {
        Assert.equal(block.statements.length, 2)
        case block.statements[1] {
          expression: ExpressionStatement -> { case expression.expression {
            _: ArrayLiteral -> { }
            _ -> { panic("expected array literal") }
          } }
          _ -> { panic("expected expression statement") }
        }
      }
      _ -> { panic("expected function block") }
    } }
    _ -> { panic("expected function") }
  }
}

export function testParsesTryDestructuringForms(): none {
  program := parse("function load(): Result<Tuple<int, int>, string> => Success { value: (1, 2) }\nfunction run(): Result<int, string> { try (left, right) := load()\nlet a = 0\nlet b = 0\ntry (a, b) = load()\nreturn Success { value: left + right + a + b } }")
  case program.statements[1] {
    fn: FunctionDeclaration -> { case fn.body {
      block: Block -> {
        case block.statements[0] {
          try_: TryStatement -> { case try_.binding {
            destructuring: DestructuringStatement -> { Assert.equal(destructuring.kind, "positional-destructuring") },
            _ -> { panic("expected try destructuring") }
          } },
          _ -> { panic("expected try") }
        }
        case block.statements[3] {
          try_: TryStatement -> { case try_.binding {
            destructuring: DestructuringStatement -> { Assert.equal(destructuring.kind, "positional-destructuring-assignment") },
            _ -> { panic("expected try destructuring assignment") }
          } },
          _ -> { panic("expected try") }
        }
      }
      _ -> { panic("expected function block") }
    } }
    _ -> { panic("expected function") }
  }
}

export function testInterfaceBoundAdjacentGenericClosers(): none {
  program := parse("interface Reader<V> { read(): V }\nfunction readOne<T: Reader<int>>(value: T): int => value.read()\nfunction shifted(value: int): int => value >> 1")
  Assert.equal(program.statements.length, 3)
}

export function testRecoversFromAMissingClosingBraceButStrictRejects(): none {
  source := "function main(): none { println(\"x\")"
  strict := Parser { source }.parse()
  let rejected = false
  _ := strict else { rejected = true }
  EditorAssert.isTrue(rejected)
  editor := Parser { source }
  program := editor.parseWithRecovery()
  EditorAssert.equal(program.statements.length, 1)
  EditorAssert.equal(editor.issues.length, 1)
}

export function testRejectsIntegerLiteralsOutsideTheirRange(): none {
  for source of ["2147483648", "3_000_000_000", "0x80000000", "99999999999999999999L", "9223372036854775808L", "-9223372036854775809L", "1e400", "1e39f"] {
    parser := Parser { source }
    parser.parseWithRecovery()
    Assert.equal(parser.issues.length, 1)
    Assert.stringContains(parser.issues[0].message, "out of range")
  }
  case first("2147483647") {
    statement: ExpressionStatement -> { assertInt(statement.expression, 2147483647) }
    _ -> { panic("expected expression statement") }
  }
  case firstExpression("9223372036854775807L") {
    literal: LongLiteral -> { Assert.isTrue(literal.value == 9223372036854775807L) }
    _ -> { panic("expected long literal") }
  }
}

export function testStrictParseRejectsMisplacedNumericSeparators(): none {
  sources := ["x := 1__0", "x := 1000_", "x := 0xFF_", "x := 1_.5"]
  columns := [7, 10, 10, 7]
  for index of 0..<sources.length {
    source := sources[index]
    parser := Parser { source }
    result := parser.parse()
    case result {
      _: Failure -> { }
      _ -> { panic("expected parse failure for " + source) }
    }
    Assert.equal(parser.failure!.message, "Numeric separators must appear between digits")
    Assert.equal(parser.failure!.span.start.line, 1)
    Assert.equal(parser.failure!.span.start.column, columns[index])
  }
}

export function testStrictParseAcceptsNumericSeparatorsBetweenDigits(): none {
  parser := Parser { source: "x := 1_000_000\ny := 0xFF_FF\nz := 1_0.5_0" }
  Assert.equal(parser.parse()!.statements.length, 3)
}

export function testParsesLiteralValuedFields(): none {
  case first("class Circle { kind: \"circle\"\nversion \"Schema version.\": -2\nenabled: true; radius: double }") {
    class_: ClassDeclaration -> {
      Assert.equal(class_.fields.length, 4)
      Assert.equal(class_.fields[0].const_, true)
      Assert.isTrue(class_.fields[0].legacyConstSpan == none)
      Assert.isTrue(class_.fields[0].type_ == none)
      case class_.fields[0].defaultValue! {
        value: StringLiteral -> { Assert.equal(value.value, "circle") }
        _ -> { panic("expected literal string field") }
      }
      Assert.equal(class_.fields[1].const_, true)
      Assert.equal(class_.fields[1].descriptions[0], "Schema version.")
      case class_.fields[1].defaultValue! {
        negative: UnaryExpression -> { Assert.equal(negative.operator, "-") }
        _ -> { panic("expected negative literal field") }
      }
      Assert.equal(class_.fields[2].const_, true)
      Assert.equal(class_.fields[3].const_, false)
      Assert.isTrue(class_.fields[3].type_ != none)
    }
    _ -> { panic("expected class declaration") }
  }
  case first("struct Tag { kind: \"tag\"\nlet count: int | none = none }") {
    struct_: ClassDeclaration -> {
      Assert.equal(struct_.fields[0].const_, true)
      Assert.equal(struct_.fields[1].const_, false)
    }
    _ -> { panic("expected struct declaration") }
  }
}

export function testRejectsInvalidLiteralValuedFields(): none {
  assertFieldParseError("class Bad { let kind: \"a\" }", "Literal-valued fields cannot use 'let', 'readonly', 'const', or 'weak'")
  assertFieldParseError("class Bad { static kind: \"a\" }", "Literal-valued fields cannot be static; use a static field with a default value")
  assertFieldParseError("class Bad { a, b: \"a\" }", "A literal-valued field declares exactly one name")
  assertFieldParseError("class Bad { kind: \"a\${1}\" }", "Literal-valued fields require a single literal or enum member, such as kind: \"circle\" or kind: Shape.Circle")
  assertFieldParseError("class Bad { kind: \"a\".length }", "Literal-valued fields require a single literal or enum member, such as kind: \"circle\" or kind: Shape.Circle")
  assertFieldParseError("class Bad { kind: \"a\" = \"b\" }", "Literal-valued fields cannot also declare a default value")
}

function assertFieldParseError(source: string, message: string): none {
  parser := Parser { source }
  result := parser.parse()
  case result {
    _: Failure -> { }
    _ -> { panic("expected parse failure for: " + source) }
  }
  Assert.equal(parser.failure!.message, message)
}

export function testParsesEnumMemberLiteralFields(): none {
  case first("class Circle { kind: ShapeKind.Circle\ntag: shapes.Kind.Round; radius: double }") {
    class_: ClassDeclaration -> {
      Assert.equal(class_.fields.length, 3)
      Assert.equal(class_.fields[0].const_, true)
      case class_.fields[0].defaultValue! {
        member: MemberExpression -> { Assert.equal(member.property, "Circle") }
        _ -> { panic("expected enum member literal field") }
      }
      Assert.equal(class_.fields[1].const_, true)
      Assert.equal(class_.fields[2].const_, false)
    }
    _ -> { panic("expected class declaration") }
  }
  assertFieldParseError("class Bad { kind: Kind.values() }", "Literal-valued fields require a single literal or enum member, such as kind: \"circle\" or kind: Shape.Circle")
  // Dotted names that continue like a type, or follow a modifier, stay on the type path.
  for source of ["class Bad { let kind: Kind.Circle }", "class Bad { kind: Kind.Circle = Kind.Circle }", "class Bad { kind: Kind.Circle | none }"] {
    parser := Parser { source }
    result := parser.parse()
    case result {
      _: Failure -> { }
      _ -> { panic("expected parse failure for: " + source) }
    }
    Assert.isFalse(parser.failure!.message.contains("Literal-valued"))
  }
}

export function testParsesExponentLiteralValues(): none {
  sources := ["1e3", "2.5e2", "1_000e-3", "5E+1"]
  values := [1000.0, 250.0, 1.0, 50.0]
  for i of 0..<sources.length {
    case first(sources[i]) {
      statement: ExpressionStatement -> { assertDouble(statement.expression, values[i]) }
      _ -> { panic("expected expression statement") }
    }
  }
  case first("1e-10") {
    statement: ExpressionStatement -> {
      case statement.expression {
        value: DoubleLiteral -> { Assert.isTrue(value.value > 0.99e-10 && value.value < 1.01e-10); Assert.equal(value.raw, "1e-10") }
        _ -> { panic("expected double literal") }
      }
    }
    _ -> { panic("expected expression statement") }
  }
}

export function testParsesStaticInterfaceMembersSeparatelyFromInstanceMembers(): none {
  program := parse("interface Shape { static sides: int\nstatic readonly label: string\nstatic unit(scale: int = 2): string\narea(): int\nname: string }")
  case program.statements[0] {
    interface_: InterfaceDeclaration -> {
      Assert.equal(interface_.fields.length, 1)
      Assert.equal(interface_.methods.length, 1)
      Assert.equal(interface_.staticFields.length, 2)
      Assert.equal(interface_.staticFields[0].name, "sides")
      Assert.equal(interface_.staticFields[1].readonly_, true)
      Assert.equal(interface_.staticMethods.length, 1)
      Assert.equal(interface_.staticMethods[0].name, "unit")
      Assert.equal(interface_.staticMethods[0].static_, true)
      Assert.equal(interface_.staticMethods[0].bodyless, true)
    }
    _ -> { panic("expected interface declaration") }
  }
}

export function testRejectsMutableStaticInterfaceFields(): none {
  parser := Parser { source: "interface Shape { static let sides: int }" }
  result := parser.parse()
  case result {
    _: Failure -> { }
    _ -> { panic("expected parse failure") }
  }
  Assert.equal(parser.failure!.message, "Static interface fields are read-only; 'let' is not allowed")
}

export function testSemicolonsMayFollowBlockEndedStatements(): none {
  program := parse("class A {};\nenum E { X };\nfunction f(): none {};\nfunction main(): none {\n  if true { }; let y = 1\n  for i of 0..2 { };\n  while false { };\n  case y { _ -> { } };\n  let z = 2;;\n}")
  Assert.equal(program.statements.length, 4)
  case program.statements[3] {
    main: FunctionDeclaration -> {
      case main.body {
        body: Block -> { Assert.equal(body.statements.length, 6) }
        _ -> { panic("expected block body") }
      }
    }
    _ -> { panic("expected main function") }
  }
}

export function testLeadingAndRepeatedSemicolonsAreEmpty(): none {
  Assert.equal(parse(";;\nlet x = 1;;; let y = 2;").statements.length, 2)
}

export function testParsesMultipleForInitializers(): none {
  case first("for let i = 0, j: long = 10; i < j; i += 1, j -= 1 { }") {
    loop: ForStatement -> {
      Assert.equal(loop.init.length, 2)
      case loop.init[1] {
        second: LetDeclaration -> {
          Assert.equal(second.name, "j")
          Assert.isTrue(second.type_ != none)
        }
        _ -> { panic("expected let declarator") }
      }
      Assert.equal(loop.update.length, 2)
    }
    _ -> { panic("expected for statement") }
  }
  case first("for i = 0, j = 10; i < j; i += 1 { }") {
    loop: ForStatement -> { Assert.equal(loop.init.length, 2) }
    _ -> { panic("expected for statement") }
  }
  case first("for ; ; { break }") {
    loop: ForStatement -> { Assert.equal(loop.init.length, 0) }
    _ -> { panic("expected for statement") }
  }
}

export function testParsesExplicitGenericStaticReceivers(): none {
  case firstExpression("Channel<string>.tag()") {
    call: CallExpression -> {
      case call.callee {
        member: MemberExpression -> {
          Assert.equal(member.property, "tag")
          Assert.equal(member.receiverTypeArgs.length, 1)
        }
        _ -> { panic("expected static member callee") }
      }
    }
    _ -> { panic("expected call") }
  }
  case firstExpression("Pair<int, Box<string>>.empty") {
    member: MemberExpression -> { Assert.equal(member.receiverTypeArgs.length, 2) }
    _ -> { panic("expected static member") }
  }
  // Comparisons and generic method calls keep their existing parse.
  case firstExpression("a < b") {
    _: BinaryExpression -> { }
    _ -> { panic("expected comparison") }
  }
  // As with `A<b>(c)` and `A<b> { }`, an uppercase name followed by type
  // arguments and a member is a static receiver.
  case firstExpression("A < b > .c") {
    member: MemberExpression -> { Assert.equal(member.receiverTypeArgs.length, 1) }
    _ -> { panic("expected static member") }
  }
}

function issuesOf(source: string): string {
  parser := Parser { source }
  _ := parser.parseWithRecovery()
  let text = ""
  for issue of parser.issues { text += (if text == "" then "" else "; ") + "${issue.span.start.line}:${issue.span.start.column} ${issue.message}" }
  return text
}

export function testSaysWhatIsMissing(): none {
  Assert.equal(issuesOf("function f(): none {\n  if true print(1)\n}"), "2:11 Expected '{' before 'print'")
  Assert.equal(issuesOf("class B extends A { }"), "1:9 Expected '{' before 'extends'")
  Assert.equal(issuesOf("function f(): none {"), "1:21 Expected '}' before the end of the file")
  Assert.equal(issuesOf("function (): none { }"), "1:10 Expected a name before '('")
}

export function testAnUnterminatedLiteralIsReportedOnce(): none {
  Assert.equal(issuesOf("function f(): none {\n  x := \"abc\n}"), "2:8 Unterminated string literal")
}

export function testNestingHasALimit(): none {
  repeated := (text: string, times: int): string => {
    let result = ""
    for _ of 0..<times { result += text }
    return result
  }
  message := "This is too long or nested too deeply; give some of its parts names"
  Assert.equal(issuesOf("x := " + repeated("(", 400) + "1" + repeated(")", 400)), "")
  Assert.isTrue(issuesOf("x := " + repeated("(", 20000) + "1" + repeated(")", 20000)).endsWith(message))
  Assert.equal(issuesOf("x := 1" + repeated(" + 1", 900)), "")
  for part of [" + 1", " && a", " ?? a", " ** 2", ".a", "[0]", " as A"] { Assert.isTrue(issuesOf("x := a" + repeated(part, 5000)).endsWith(message), part) }
  for part of ["- ", "!", "[", "() => ", "if a then b else "] { Assert.isTrue(issuesOf("x := " + repeated(part, 5000) + "a").contains(message), part) }
  Assert.isTrue(issuesOf("function f(): none { " + repeated("if a { ", 5000)).contains(message), "blocks")
  Assert.isTrue(issuesOf("function f(a: " + repeated("(", 5000) + "int").contains(message), "types")
  Assert.isTrue(issuesOf("function f(a: int" + repeated("[]", 5000) + "): none { }").contains(message), "arrays")
  // What follows is not nested any more.
  Assert.equal(issuesOf(repeated("x := (((1 + 1) * 2) ?? 3)\n", 3000)), "")
}

export function testAMistakeLeavesNothingBehind(): none {
  // What an arm, a loop or a tag sets aside while parsing must be back in place
  // after a mistake inside it.
  arms := Parser { source: "case a {\n  1 -> f(=> )\n  2 -> g()\n}\nx := 1" }.parseWithRecovery()
  Assert.equal(arms.statements[arms.statements.length - 1].kind, "immutable-binding")
  parser := Parser { source: "for a of ) { }\nb := Point { x: 1 }" }
  program := parser.parseWithRecovery()
  Assert.equal(parser.issues.length, 1)
  binding := program.statements[0] as ImmutableBinding else { panic("expected a binding") }
  Assert.equal(binding.value.kind, "construct-expression")
  Assert.equal(issuesOf("a := <Foo b=> ) />\nc := 1 > 2"), "1:15 Expected an expression")
}

export function testKeepsNoBodyOfAMistakenFunction(): none {
  parser := Parser { source: "function f(): int => )\nfunction g(): int { return 1 }" }
  program := parser.parseWithRecovery()
  Assert.equal(program.statements.length, 1)
  Assert.equal(parser.bodies.length, 1)
}

export function testAMistakenWeakTypeIsReported(): none {
  Assert.equal(issuesOf("function f(a: weak ): int { }\nlet y: weak"), "1:20 Expected a type name; 2:12 Expected a type name")
}

// An editor asks for the tree after every key.
export function testEveryPrefixOfASourceParses(): none {
  source := "import { a } from \"./a\"\nclass B<T: C> implements D { weak e: F | none = none; private static g(h: (i: int): string = (i) => \"\${i}\"): int { try j := k[0]!.l; for m of n { } then { } return if o then 1 else 2 } destructor { } }\nfunction p(): none { case q { 1 | 2..3 -> r(<S t={1}>u {v}</S>), _: Map<string, weak W[]> -> { x <- { yield 1 } } } }"
  for length of 0..<source.length {
    parser := Parser { source: source.substring(0, length) }
    _ := parser.parseWithRecovery()
    _ := Parser { source: source.substring(0, length) }.parse()
    // And with the rest of the file after what is being typed.
    _ := Parser { source: source.substring(0, length) + "\n" + source.substring(length, source.length) }.parseWithRecovery()
  }
}
