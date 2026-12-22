// Declaration and import/export parsing for the Doof parser.

import { BodyRange } from "./parser"
import type { Parser } from "./parser"
import { TokenType, isNumericLiteral } from "./lexer"
import {
  Block, NamedType, Parameter, ClassField, FieldInclusion,
  InterfaceField, EnumVariant, ExportSpecifier, AstLocation,
  Identifier, ConstDeclaration, ReadonlyDeclaration, LetDeclaration,
  FunctionDeclaration, ImportDeclaration, NamedImport,
  TypeAliasDeclaration, ClassDeclaration, InterfaceDeclaration, EnumDeclaration,
  ExportList, MockImportDirective, MockImportMapping, TypeParameterConstraint,
  StringLiteral, UnaryExpression, MemberExpression,
} from "./ast"
import type { Statement, Expression, TypeAnnotation, SourceSpan } from "./ast"

class ParsedTypeParameters {
  names: readonly string[]
  constraints: TypeParameterConstraint[]
}

export function parseExport(parser: Parser): Statement {
  start := parser.location()
  parser.expect(TokenType.Export)
  if parser.check(TokenType.Import) {
    parser.advance()
    isolated_ := parser.match(TokenType.Isolated)
    if parser.check(TokenType.Class) { return parseNativeClass(parser, true, isolated_, start) }
    if parser.check(TokenType.Function) { return parseNativeFunction(parser, true, isolated_, start) }
    parser.fail("Expected class or function after export import")
  }
  if parser.check(TokenType.Const) { return parseConst(parser, true) }
  if parser.check(TokenType.Readonly) { return parseReadonly(parser, true) }
  if parser.check(TokenType.Function) { return parseFunction(parser, true, false, false, false) }
  if parser.check(TokenType.Isolated) && parser.peek(1).kind == TokenType.Function {
    parser.advance()
    return parseFunction(parser, true, false, true, false)
  }
  if parser.check(TokenType.Class) || parser.check(TokenType.Struct) { return parseClass(parser, true, false) }
  if parser.check(TokenType.Interface) { return parseInterface(parser, true) }
  if parser.check(TokenType.Enum) { return parseEnum(parser, true) }
  if parser.check(TokenType.Type) { return parseTypeAlias(parser, true) }
  if parser.match(TokenType.LeftBrace) {
    let specifiers: ExportSpecifier[] = []
    while !parser.check(TokenType.RightBrace) && !parser.atEnd() {
      itemStart := parser.location()
      name := parser.text(parser.expect(TokenType.Identifier))
      alias := parseAlias(parser)
      specifiers.push(ExportSpecifier { name, alias, span: parser.span(itemStart) })
      if !parser.match(TokenType.Comma) { break }
    }
    parser.expect(TokenType.RightBrace)
    sourceValue := parseOptionalFromClause(parser)
    parser.consumeSemicolon()
    return ExportList { kind: "export-list", specifiers, source: sourceValue, span: parser.span(start) }
  }
  parser.fail("Expected a declaration or export list after export")
  return ExportList { kind: "export-list", specifiers: [], source: none, span: parser.span(start) }
}

export function parseConst(parser: Parser, exported: bool): Statement {
  start := parser.location()
  parser.expect(TokenType.Const)
  keywordSpan := parser.span(start)
  name := parser.text(parser.expect(TokenType.Identifier))
  description := parseDescription(parser)
  typeValue := parser.parseOptionalType()
  value := parseInitializer(parser)
  parser.consumeSemicolon()
  return ConstDeclaration { kind: "const-declaration", name, description, type_: typeValue, value, exported, keywordSpan, span: parser.span(start) }
}

export function parseReadonly(parser: Parser, exported: bool): Statement {
  start := parser.location()
  parser.expect(TokenType.Readonly)
  name := parser.text(parser.expect(TokenType.Identifier))
  description := parseDescription(parser)
  typeValue := parser.parseOptionalType()
  value := parseInitializer(parser)
  parser.consumeSemicolon()
  return ReadonlyDeclaration { kind: "readonly-declaration", name, description, type_: typeValue, value, exported, span: parser.span(start) }
}

export function parseLet(parser: Parser): Statement {
  start := parser.location()
  parser.expect(TokenType.Let)
  shape := parser.destructuringShape()
  if shape != "" && parser.looksLikePattern(TokenType.Equal) {
    return parser.parseDestructuring(shape, "let", TokenType.Equal)
  }
  return parseLetDeclarator(parser, start, false)
}

// `name[: Type] = value` after `let`. A `for` initializer declarator has no
// statement terminator and does not accept a `<- { ... }` yield block.
export function parseLetDeclarator(parser: Parser, start: AstLocation, forInitializer: bool): LetDeclaration {
  name := parser.text(parser.expect(TokenType.Identifier))
  typeValue := parser.parseOptionalType()
  value := parseInitializer(parser, !forInitializer)
  if !forInitializer { parser.consumeSemicolon() }
  return LetDeclaration { kind: "let-declaration", name, type_: typeValue, value, span: parser.span(start) }
}

function parseInitializer(parser: Parser, allowYieldBlock: bool = true): Expression {
  if parser.match(TokenType.Equal) { return parser.parseExpression() }
  if !allowYieldBlock { parser.fail("Expected '=' in declaration") }
  if parser.match(TokenType.LeftArrow) { return parser.parseYieldBlock() }
  parser.fail("Expected '=' or '<-' in declaration")
  return Identifier { kind: "identifier", name: "<error>", span: parser.locationSpan() }
}

export function parseFunction(parser: Parser, exported: bool, static_: bool, isolated_: bool, private_: bool, legacyMethod: bool = false): FunctionDeclaration {
  start := parser.location()
  parser.expect(TokenType.Function)
  name := parser.text(parser.expect(TokenType.Identifier))
  legacyMethodFunctionSpan := if legacyMethod then parser.span(start) else none
  result := parseFunctionAfterName(parser, start, name, exported, static_, isolated_, private_)
  result.legacyMethodFunctionSpan = legacyMethodFunctionSpan
  return result
}

function parseMethod(parser: Parser, static_: bool, isolated_: bool, private_: bool): FunctionDeclaration {
  start := parser.location()
  name := parser.text(parser.expect(TokenType.Identifier))
  return parseFunctionAfterName(parser, start, name, false, static_, isolated_, private_)
}

// Functions and methods share everything after the name: description, type
// parameters, parameters, return type, and an expression or block body.
function parseFunctionAfterName(parser: Parser, start: AstLocation, name: string, exported: bool, static_: bool, isolated_: bool, private_: bool): FunctionDeclaration {
  description := parseDescription(parser)
  typeParams := parseTypeParameters(parser)
  parser.expect(TokenType.LeftParen)
  params := parseParameters(parser)
  parser.expect(TokenType.RightParen)
  returnType := parser.parseOptionalType()
  body := parseFunctionBody(parser)
  return FunctionDeclaration {
    kind: "function-declaration", name, description, typeParams: typeParams.names, typeParamConstraints: typeParams.constraints,
    params, returnType, body, exported, static_, isolated_, private_, bodyless: false, span: parser.span(start),
  }
}

// Keep the Expression/Block promotion at a typed boundary so generated C++
// does not try to represent this choice as a native conditional expression.
function parseFunctionBody(parser: Parser): Expression | Block {
  if parser.check(TokenType.Arrow) { return parseExpressionBody(parser) }
  return parseBodyBlock(parser)
}

// A native method either implements itself in Doof or ends without a body.
function parseOptionalFunctionBody(parser: Parser, start: AstLocation): Expression | Block {
  if parser.check(TokenType.Arrow) || parser.check(TokenType.LeftBrace) { return parseFunctionBody(parser) }
  parser.consumeSemicolon()
  return bodylessBlock(parser, start)
}

// Interface, native, and other bodyless declarations carry an empty body.
function bodylessBlock(parser: Parser, start: AstLocation): Block {
  return Block { kind: "block", statements: [], span: parser.span(start) }
}

function parseBodyBlock(parser: Parser): Block {
  start := parser.location()
  block := parser.parseBlock()
  addBody(parser, start, true)
  return block
}

function parseExpressionBody(parser: Parser): Expression {
  parser.expect(TokenType.Arrow)
  start := parser.location()
  value := parser.parseExpression()
  addBody(parser, start, false)
  parser.consumeSemicolon()
  return value
}

function addBody(parser: Parser, start: AstLocation, block: bool): none {
  if parser.failed() { return }
  parser.bodies.push(BodyRange { start: start.offset, end: parser.previousEnd().offset, block })
}

function parseTypeParameters(parser: Parser): ParsedTypeParameters {
  names: string[] := []
  constraints: TypeParameterConstraint[] := []
  if !parser.match(TokenType.Less) { return ParsedTypeParameters { names: [], constraints } }
  while !parser.check(TokenType.Greater) && !parser.atEnd() {
    names.push(parser.text(parser.expect(TokenType.Identifier)))
    let constraint: TypeAnnotation | none = none
    if parser.match(TokenType.Colon) {
      constraint = parser.parseTypeAnnotation()
    }
    constraints.push(TypeParameterConstraint { type_: constraint })
    if !parser.match(TokenType.Comma) { break }
  }
  parser.expect(TokenType.Greater)
  return ParsedTypeParameters { names: names.drainToReadonly(), constraints }
}

function parseParameters(parser: Parser): Parameter[] {
  params: Parameter[] := []
  while !parser.check(TokenType.RightParen) && !parser.atEnd() {
    start := parser.location()
    name := parser.text(parser.expect(TokenType.Identifier, "Expected named function parameter name"))
    description := parseDescription(parser)
    typeValue := parser.parseOptionalType()
    let defaultValue: Expression | none = none
    if parser.match(TokenType.Equal) { defaultValue = parser.parseExpression() }
    params.push(Parameter { name, description, type_: typeValue, defaultValue, span: parser.span(start) })
    if !parser.match(TokenType.Comma) { break }
  }
  return params
}

function parseImplements(parser: Parser): NamedType[] {
  let implements_: NamedType[] = []
  if parser.match(TokenType.Implements) {
    implements_.push(parser.parseNamedType())
    while parser.match(TokenType.Comma) { implements_.push(parser.parseNamedType()) }
  }
  return implements_
}

export function parseClass(parser: Parser, exported: bool, private_: bool): Statement {
  start := parser.location()
  struct_ := parser.check(TokenType.Struct)
  parser.advance()
  name := parser.text(parser.expect(TokenType.Identifier))
  description := parseDescription(parser)
  parsedTypeParams := parseTypeParameters(parser)
  typeParams := parsedTypeParams.names
  implements_ := parseImplements(parser)
  parser.expect(TokenType.LeftBrace)

  let fields: ClassField[] = []
  let inclusions: FieldInclusion[] = []
  let methods: FunctionDeclaration[] = []
  let destructor_: Block | none = none
  while !parser.check(TokenType.RightBrace) && !parser.atEnd() {
    if parser.check(TokenType.Ellipsis) {
      inclusions.push(parseFieldInclusion(parser, fields.length))
    } else if parser.check(TokenType.Function) {
      methods.push(parseFunction(parser, false, false, false, false, true))
    } else if parser.check(TokenType.Static) && parser.peek(1).kind == TokenType.Function {
      parser.advance()
      methods.push(parseFunction(parser, false, true, false, false, true))
    } else if parser.match(TokenType.Isolated) {
      methods.push(parseIsolatedMethod(parser, false))
    } else if parser.match(TokenType.Private) {
      if parser.check(TokenType.Function) {
        methods.push(parseFunction(parser, false, false, false, true, true))
      } else if parser.match(TokenType.Isolated) {
        methods.push(parseIsolatedMethod(parser, true))
      } else if checkAheadMethod(parser, 0) {
        methods.push(parseMethod(parser, false, false, true))
      } else if parser.check(TokenType.Static) {
        parser.advance()
        if checkAheadMethod(parser, 0) {
          methods.push(parseMethod(parser, true, false, true))
        } else {
          fields.push(parseClassField(parser, true, true))
        }
      } else {
        fields.push(parseClassField(parser, false, true))
      }
    } else if parser.check(TokenType.Destructor) {
      if destructor_ != none { parser.fail("A class may declare at most one destructor") }
      parser.advance()
      destructor_ = parseBodyBlock(parser)
    } else if parser.match(TokenType.Static) {
      if checkAheadMethod(parser, 0) {
        methods.push(parseMethod(parser, true, false, false))
      } else {
        fields.push(parseClassField(parser, true, false))
      }
    } else if checkAheadMethod(parser, 0) {
      methods.push(parseMethod(parser, false, false, false))
    } else {
      fields.push(parseClassField(parser, false, false))
    }
  }
  parser.expect(TokenType.RightBrace)
  return ClassDeclaration { kind: "class-declaration", name, description, struct_, typeParams, typeParamConstraints: parsedTypeParams.constraints, implements_, fields, inclusions, methods, destructor_, exported, private_, span: parser.span(start) }
}

// `...Source<Args>` copies the source declaration's instance fields here.
function parseFieldInclusion(parser: Parser, position: int): FieldInclusion {
  start := parser.location()
  parser.expect(TokenType.Ellipsis)
  type_ := parser.parseNamedType()
  parser.consumeSemicolon()
  return FieldInclusion { kind: "field-inclusion", type_, position, span: parser.span(start) }
}

function checkAheadMethod(parser: Parser, offset: int): bool {
  if parser.peek(offset).kind != TokenType.Identifier { return false }
  let suffixOffset = offset + 1
  if parser.peek(suffixOffset).kind == TokenType.StringLiteral { suffixOffset += 1 }
  return parser.peek(suffixOffset).kind == TokenType.LeftParen || parser.peek(suffixOffset).kind == TokenType.Less
}

// After `isolated` (optionally `private isolated`): `[static] function name(...)`
// or the keywordless `[static] name(...)` method form.
function parseIsolatedMethod(parser: Parser, private_: bool): FunctionDeclaration {
  static_ := parser.match(TokenType.Static)
  if parser.check(TokenType.Function) { return parseFunction(parser, false, static_, true, private_, true) }
  if !checkAheadMethod(parser, 0) {
    parser.fail("Expected class method after '" + (if private_ then "private isolated" else "isolated") + "'")
  }
  return parseMethod(parser, static_, true, private_)
}

function parseClassField(parser: Parser, static_: bool, private_: bool): ClassField {
  start := parser.location()
  rejectMisplacedFieldModifier(parser)
  constStart := parser.location()
  const_ := parser.match(TokenType.Const)
  let legacyConstSpan: SourceSpan | none = none
  if const_ { legacyConstSpan = parser.span(constStart) }
  let_ := parser.match(TokenType.Let)
  readonly_ := parser.match(TokenType.Readonly)
  if (if const_ then 1 else 0) + (if let_ then 1 else 0) + (if readonly_ then 1 else 0) > 1
      || parser.check(TokenType.Const) || parser.check(TokenType.Let) || parser.check(TokenType.Readonly) {
    parser.fail("Field declarations accept only one of 'let', 'readonly', or 'const'")
  }
  rejectMisplacedFieldModifier(parser)
  weak_ := parser.match(TokenType.Weak)
  if parser.check(TokenType.Weak) { parser.fail("Field declarations accept 'weak' at most once") }
  let names: string[] = []
  let descriptions: string[] = []
  names.push(parser.text(parser.expect(TokenType.Identifier)))
  descriptions.push(parseDescription(parser))
  while parser.match(TokenType.Comma) {
    names.push(parser.text(parser.expect(TokenType.Identifier)))
    descriptions.push(parseDescription(parser))
  }
  modified := const_ || let_ || readonly_ || weak_
  // A dotted name after a modifier is a type position, never an enum-member value.
  if parser.check(TokenType.Colon) && startsFieldLiteral(parser, 1) && !(modified && parser.peek(1).kind == TokenType.Identifier) {
    return parseLiteralValuedField(parser, start, names, descriptions, static_, private_, modified)
  }
  typeValue := parser.parseOptionalType(weak_)
  let defaultValue: Expression | none = none
  if parser.match(TokenType.Equal) { defaultValue = parser.parseExpression() }
  if const_ && defaultValue == none { parser.fail("Const class fields require a fixed value") }
  parser.consumeSemicolon()
  return ClassField { kind: "class-field", names, descriptions, type_: typeValue, defaultValue, static_, const_, legacyConstSpan, let_, readonly_, weak_, private_, span: parser.span(start) }
}

// A literal after a field's `:` makes it literal-valued: a compile-time
// constant used as a union discriminator. Type names never start with these
// tokens, so the literal and ordinary type annotations cannot be confused.
function startsFieldLiteral(parser: Parser, offset: int): bool {
  kind := parser.peek(offset).kind
  // Type annotations have no dotted names, so `Enum.Variant` (or a
  // namespace-qualified `ns.Enum.Variant`) can only be an enum-member value.
  // Anything that continues like a type (a default, generic arguments, a union,
  // or an array suffix) stays on the type path.
  if kind == TokenType.Identifier {
    let next = offset + 1
    if parser.peek(next).kind != TokenType.Dot { return false }
    while parser.peek(next).kind == TokenType.Dot && parser.peek(next + 1).kind == TokenType.Identifier { next = next + 2 }
    after := parser.peek(next).kind
    return after != TokenType.Dot && after != TokenType.Equal && after != TokenType.Less && after != TokenType.Pipe && after != TokenType.LeftBracket
  }
  return parser.negativeNumberAt(offset) || isNumericLiteral(kind) || kind == TokenType.StringLiteral ||
    kind == TokenType.TemplateLiteralStart || kind == TokenType.CharLiteral || kind == TokenType.True || kind == TokenType.False
}

function rejectMisplacedFieldModifier(parser: Parser): none {
  if parser.check(TokenType.Private) || parser.check(TokenType.Static) {
    parser.fail("Field modifiers must use '[private] [static] [let|readonly|const] [weak] name' order without duplicates")
  }
}

/** Parses `name: "literal"` into the same fixed-value field that legacy `const name = "literal"` produced. */
function parseLiteralValuedField(parser: Parser, start: AstLocation, names: string[], descriptions: string[], static_: bool, private_: bool, modified: bool): ClassField {
  if modified { parser.fail("Literal-valued fields cannot use 'let', 'readonly', 'const', or 'weak'") }
  if static_ { parser.fail("Literal-valued fields cannot be static; use a static field with a default value") }
  if names.length != 1 { parser.fail("A literal-valued field declares exactly one name") }
  parser.expect(TokenType.Colon)
  value := parser.parseUnary()
  if !isFieldLiteral(value) { parser.fail("Literal-valued fields require a single literal or enum member, such as kind: \"circle\" or kind: Shape.Circle") }
  if parser.check(TokenType.Equal) { parser.fail("Literal-valued fields cannot also declare a default value") }
  parser.consumeSemicolon()
  return ClassField {
    kind: "class-field", names, descriptions, type_: none, defaultValue: value, static_, const_: true,
    readonly_: false, private_, span: parser.span(start),
  }
}

function isFieldLiteral(expression: Expression): bool {
  case expression {
    member: MemberExpression -> { return !member.optional && !member.force && isQualifiedName(member.object) }
    string_: StringLiteral -> { return string_.interpolations.length == 0 }
    unary: UnaryExpression -> { return unary.operator == "-" && isNumericLiteralNode(unary.operand) }
    _ -> { return isNumericLiteralNode(expression) || expression.kind == "char-literal" || expression.kind == "bool-literal" }
  }
}

function isNumericLiteralNode(expression: Expression): bool {
  kind := expression.kind
  return kind == "int-literal" || kind == "long-literal" || kind == "float-literal" || kind == "double-literal"
}

export function parseInterface(parser: Parser, exported: bool): Statement {
  start := parser.location()
  parser.expect(TokenType.Interface)
  name := parser.text(parser.expect(TokenType.Identifier))
  description := parseDescription(parser)
  parsedTypeParams := parseTypeParameters(parser)
  typeParams := parsedTypeParams.names
  parser.expect(TokenType.LeftBrace)
  let fields: InterfaceField[] = []
  let methods: FunctionDeclaration[] = []
  let staticFields: InterfaceField[] = []
  let staticMethods: FunctionDeclaration[] = []
  while !parser.check(TokenType.RightBrace) && !parser.atEnd() {
    memberStart := parser.location()
    static_ := parser.match(TokenType.Static)
    let_ := parser.match(TokenType.Let)
    readonly_ := parser.match(TokenType.Readonly)
    if parser.check(TokenType.Let) || parser.check(TokenType.Readonly) {
      parser.fail("Interface fields accept only one of 'let' or 'readonly'")
    }
    if static_ && let_ { parser.fail("Static interface fields are read-only; 'let' is not allowed") }
    memberName := parser.text(parser.expect(TokenType.Identifier))
    memberDescription := parseDescription(parser)
    if parser.match(TokenType.LeftParen) {
      params := parseParameters(parser)
      parser.expect(TokenType.RightParen)
      returnType := parser.parseOptionalType()
      parser.consumeSemicolon()
      declaration := FunctionDeclaration {
        kind: "function-declaration", name: memberName, description: memberDescription, typeParams: [], params,
        returnType, body: bodylessBlock(parser, memberStart),
        exported: false, static_, isolated_: false, private_: false,
        bodyless: true,
        span: parser.span(memberStart),
      }
      if static_ { staticMethods.push(declaration) } else { methods.push(declaration) }
    } else {
      parser.expect(TokenType.Colon)
      typeValue := parser.parseTypeAnnotation()
      parser.consumeSemicolon()
      field := InterfaceField { kind: "interface-field", name: memberName, description: memberDescription, type_: typeValue, let_, readonly_, span: parser.span(memberStart) }
      if static_ { staticFields.push(field) } else { fields.push(field) }
    }
  }
  parser.expect(TokenType.RightBrace)
  return InterfaceDeclaration { kind: "interface-declaration", name, description, typeParams, typeParamConstraints: parsedTypeParams.constraints, fields, methods, staticFields, staticMethods, exported, span: parser.span(start) }
}

export function parseEnum(parser: Parser, exported: bool): Statement {
  start := parser.location()
  parser.expect(TokenType.Enum)
  name := parser.text(parser.expect(TokenType.Identifier))
  description := parseDescription(parser)
  parser.expect(TokenType.LeftBrace)
  let variants: EnumVariant[] = []
  while !parser.check(TokenType.RightBrace) && !parser.atEnd() {
    variantStart := parser.location()
    variantName := parser.text(parser.expect(TokenType.Identifier))
    variantDescription := parseDescription(parser)
    let enumValue: Expression | none = none
    if parser.match(TokenType.Equal) { enumValue = parser.parseExpression() }
    variants.push(EnumVariant { kind: "enum-variant", name: variantName, description: variantDescription, value: enumValue, span: parser.span(variantStart) })
    if !parser.match(TokenType.Comma) { parser.consumeSemicolon() }
  }
  parser.expect(TokenType.RightBrace)
  return EnumDeclaration { kind: "enum-declaration", name, description, variants, exported, span: parser.span(start) }
}

export function parseTypeAlias(parser: Parser, exported: bool): Statement {
  start := parser.location()
  parser.expect(TokenType.Type)
  name := parser.text(parser.expect(TokenType.Identifier))
  description := parseDescription(parser)
  parsedTypeParams := parseTypeParameters(parser)
  typeParams := parsedTypeParams.names
  parser.expect(TokenType.Equal)
  typeValue := parser.parseTypeAnnotation()
  parser.consumeSemicolon()
  return TypeAliasDeclaration { kind: "type-alias-declaration", name, description, typeParams, typeParamConstraints: parsedTypeParams.constraints, type_: typeValue, exported, span: parser.span(start) }
}

function parseDescription(parser: Parser): string {
  if !parser.check(TokenType.StringLiteral) { return "" }
  return parser.text(parser.advance())
}

export function parseImport(parser: Parser): Statement {
  start := parser.location()
  parser.expect(TokenType.Import)
  isolated_ := parser.match(TokenType.Isolated)
  if parser.check(TokenType.Class) { return parseNativeClass(parser, false, isolated_, start) }
  if parser.check(TokenType.Function) { return parseNativeFunction(parser, false, isolated_, start) }
  if isolated_ { parser.fail("Expected class or function after import isolated") }
  typeOnly := parser.match(TokenType.Type)
  let specifiers: NamedImport[] = []
  if parser.check(TokenType.Star) { parser.fail("Namespace imports are not supported; import names with 'import { name } from ...'") }
  parser.expect(TokenType.LeftBrace)
  while !parser.check(TokenType.RightBrace) && !parser.atEnd() {
    itemStart := parser.location()
    name := parser.text(parser.expect(TokenType.Identifier))
    alias := parseAlias(parser)
    specifiers.push(NamedImport { kind: "named-import-specifier", name, alias, span: parser.span(itemStart) })
    if !parser.match(TokenType.Comma) { break }
  }
  parser.expect(TokenType.RightBrace)
  parser.expectContextual("from")
  sourceValue := parser.text(parser.expect(TokenType.StringLiteral))
  parser.consumeSemicolon()
  return ImportDeclaration { kind: "import-declaration", specifiers, source: sourceValue, typeOnly, span: parser.span(start) }
}

// The optional `as alias` after an imported or exported name.
function parseAlias(parser: Parser): string | none {
  if !parser.match(TokenType.As) { return none }
  return parser.text(parser.expect(TokenType.Identifier))
}

export function parseMockImport(parser: Parser): Statement {
  start := parser.location()
  parser.expect(TokenType.Mock)
  parser.expect(TokenType.Import, "Expected import after mock")
  parser.expect(TokenType.For)
  sourcePattern := parser.text(parser.expect(TokenType.StringLiteral))
  parser.expect(TokenType.LeftBrace)

  let mappings: MockImportMapping[] = []
  while !parser.check(TokenType.RightBrace) && !parser.atEnd() {
    mappingStart := parser.location()
    dependency := parser.text(parser.expect(TokenType.StringLiteral))
    parser.expect(TokenType.Arrow, "Expected => in mock import mapping")
    replacement := parser.text(parser.expect(TokenType.StringLiteral))
    mappings.push(MockImportMapping { dependency, replacement, span: parser.span(mappingStart) })
    if !parser.match(TokenType.Comma) { parser.consumeSemicolon() }
  }

  parser.expect(TokenType.RightBrace)
  parser.consumeSemicolon()
  return MockImportDirective { kind: "mock-import-directive", sourcePattern, mappings, span: parser.span(start) }
}

function parseNativeClass(parser: Parser, exported: bool, isolated_: bool, start: AstLocation): ClassDeclaration {
  parser.expect(TokenType.Class)
  name := parser.text(parser.expect(TokenType.Identifier))
  binding := parseNativeBinding(parser)
  implements_ := parseImplements(parser)
  parser.expect(TokenType.LeftBrace)
  let fields: ClassField[] = []
  let methods: FunctionDeclaration[] = []
  while !parser.check(TokenType.RightBrace) && !parser.atEnd() {
    if startsNativeMethod(parser) {
      methods.push(parseNativeMethod(parser, binding))
    } else if parser.match(TokenType.Static) {
      fields.push(parseClassField(parser, true, false))
    } else {
      fields.push(parseClassField(parser, false, false))
    }
  }
  parser.expect(TokenType.RightBrace)
  return ClassDeclaration {
    kind: "class-declaration", name, typeParams: [], implements_, fields, methods,
    exported, private_: false, native_: true, nativeIsolated: isolated_, nativeHeader: binding.header, nativeCppName: binding.cppName,
    span: parser.span(start),
  }
}

// `[isolated] [static] name(` opens a native class method.
function startsNativeMethod(parser: Parser): bool {
  let offset = 0
  if parser.peek(offset).kind == TokenType.Isolated { offset += 1 }
  if parser.peek(offset).kind == TokenType.Static { offset += 1 }
  return parser.peek(offset).kind == TokenType.Identifier && parser.peek(offset + 1).kind == TokenType.LeftParen
}

function parseNativeMethod(parser: Parser, binding: NativeBinding): FunctionDeclaration {
  start := parser.location()
  isolated_ := parser.match(TokenType.Isolated)
  static_ := parser.match(TokenType.Static)
  name := parser.text(parser.expect(TokenType.Identifier))
  parser.expect(TokenType.LeftParen)
  params := parseParameters(parser)
  parser.expect(TokenType.RightParen)
  parser.expect(TokenType.Colon)
  returnType := parser.parseTypeAnnotation()
  bodyless := !parser.check(TokenType.Arrow) && !parser.check(TokenType.LeftBrace)
  body := parseOptionalFunctionBody(parser, start)
  return FunctionDeclaration {
    kind: "function-declaration", name, typeParams: [], params, returnType, body,
    exported: false, static_, isolated_, private_: false, bodyless,
    native_: bodyless, nativeHeader: if bodyless then binding.header else "", nativeCppName: if bodyless then name else "",
    span: parser.span(start),
  }
}

function parseNativeFunction(parser: Parser, exported: bool, isolated_: bool, start: AstLocation): FunctionDeclaration {
  parser.expect(TokenType.Function)
  name := parser.text(parser.expect(TokenType.Identifier))
  typeParams := parseTypeParameters(parser)
  parser.expect(TokenType.LeftParen)
  params := parseParameters(parser)
  parser.expect(TokenType.RightParen)
  parser.expect(TokenType.Colon)
  returnType := parser.parseTypeAnnotation()
  binding := parseNativeBinding(parser)
  parser.consumeSemicolon()
  return FunctionDeclaration {
    kind: "function-declaration", name, typeParams: typeParams.names, typeParamConstraints: typeParams.constraints, params, returnType,
    body: bodylessBlock(parser, start),
    exported, static_: false, isolated_, private_: false, bodyless: true,
    native_: true, nativeHeader: binding.header, nativeCppName: binding.cppName, span: parser.span(start),
  }
}

class NativeBinding {
  header: string
  cppName: string
}

// `from` is contextual: it opens a source clause only when a string follows, so
// a statement after a bodyless declaration may still begin with a `from` name.
function parseOptionalFromClause(parser: Parser): string | none {
  if parser.peek(1).kind != TokenType.StringLiteral || !parser.matchContextual("from") { return none }
  return parser.text(parser.expect(TokenType.StringLiteral))
}

// The optional `from "header.hpp"` and `as ns::Name` clauses of a native import.
function parseNativeBinding(parser: Parser): NativeBinding {
  header := parseOptionalFromClause(parser) ?? ""
  let cppName = ""
  if parser.match(TokenType.As) { cppName = parseCppQualifiedName(parser) }
  return NativeBinding { header, cppName }
}

function parseCppQualifiedName(parser: Parser): string {
  let result = parser.text(parser.expect(TokenType.Identifier))
  while parser.match(TokenType.DoubleColon) {
    result = "${result}::${parser.text(parser.expect(TokenType.Identifier))}"
  }
  return result
}

function isQualifiedName(expression: Expression): bool {
  case expression {
    _: Identifier -> { return true }
    member: MemberExpression -> { return !member.optional && !member.force && isQualifiedName(member.object) }
    _ -> { return false }
  }
}
