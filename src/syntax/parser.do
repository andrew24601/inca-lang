// Public façade and token state for the Doof recursive-descent parser.
//
// Syntax-specific parsing lives in parser-declarations.do,
// parser-statements.do, parser-types.do, and parser-expressions.do.  Keeping
// token state here keeps Parser { source }.parse() in one place while
// allowing each grammar area to stay independently focused.

import { Lexer, LexerDiagnostic, Token, TokenType, isContextualKeyword, isNumericLiteral, tokenValue } from "./lexer"
import {
  parseExport as parseExportImpl, parseConst as parseConstImpl,
  parseReadonly as parseReadonlyImpl, parseLet as parseLetImpl,
  parseFunction as parseFunctionImpl, parseClass as parseClassImpl,
  parseInterface as parseInterfaceImpl, parseEnum as parseEnumImpl,
  parseTypeAlias as parseTypeAliasImpl, parseImport as parseImportImpl,
  parseMockImport as parseMockImportImpl, parseLetDeclarator as parseLetDeclaratorImpl,
} from "./parser-declarations"
import {
  parseStatement as parseStatementImpl, parseBlock as parseBlockImpl,
  parseCaseExpression as parseCaseExpressionImpl,
  looksLikePattern as looksLikePatternImpl, destructuringShape as destructuringShapeImpl,
  parseDestructuring as parseDestructuringImpl, parseYieldBlock as parseYieldBlockImpl,
  parseLocalStatement,
} from "./parser-statements"
import {
  parseOptionalType as parseOptionalTypeImpl, parseTypeAnnotation as parseTypeAnnotationImpl,
  parseTypeArguments as parseTypeArgumentsImpl, parseNamedType as parseNamedTypeImpl,
} from "./parser-types"
import { parseExpression as parseExpressionImpl, parseCondition as parseConditionImpl, parseAdditive as parseAdditiveImpl, parseUnary as parseUnaryImpl } from "./parser-expressions"
import {
  Program, Block, FunctionDeclaration, LetDeclaration, NamedType,
  Statement, Expression, TypeAnnotation, AstLocation, SourceSpan, YieldBlockExpression,
} from "./ast"

export class ParserIssue {
  message: string
  span: SourceSpan
}

// 500 levels of parentheses or blocks, or 1000 operands of `+`. Clang gives up
// on the C for about 1300.
readonly DEEPEST = 2000

export class BodyRange { start: int; end: int; block: bool }

// Mistakes in the source are ordinary results here, never panics: an editor
// parses unfinished code all the time, and a caught panic leaks what the calls
// it abandons hold. `fail` notes the first mistake, and from then on every read
// sees the end of the input. All loops stop there and nothing more is consumed,
// so the grammar functions simply return, with nodes that nobody will use, to
// the statement that contains the mistake. They need no checks of their own,
// unless they use positions or change something that outlives the statement.
export class Parser {
  readonly source: string
  // Whether to go on after a mistake; see `parseWithRecovery`.
  let recovering: bool = false
  let issues: ParserIssue[] = []
  let tokens: Token[] = []
  private let closers: int[] = []
  let pos: int = 0
  // Where each function body is in the source, without a leading "=>".
  bodies: BodyRange[] = []
  private let remainingTypeClosers: int = 0
  private let previousToken: Token | none = none
  let inForIterable: bool = false
  let inTagAttribute: bool = false
  let tagAttributeDelimiterDepth: int = 0
  // Token index where the next case arm starts while an inline arm body is
  // parsed; reads at or beyond it see end of input so the body cannot continue
  // into that arm across a line break.
  let caseArmBoundary: int = -1
  // How deep what is being parsed is nested; see `enter`.
  let depth: int = 0
  // Whether a literal or comment runs to the end of the file, which makes all
  // that is missing there a consequence.
  private let unterminated: bool = false
  // The mistake that the statement being parsed is given up for.
  let failure: ParserIssue | none = none

  // Stops at the first mistake.
  parse(): Result<Program, ParserIssue> {
    recovering = false
    program := parseProgram()
    if mistake := failure { return Failure(mistake) }
    return Success(program)
  }

  // Leaves out statements with mistakes and puts those in `issues`.
  parseWithRecovery(): Program {
    recovering = true
    return parseProgram()
  }

  private parseProgram(): Program {
    issues = []
    failure = none
    depth = 0
    unterminated = false
    lexer := Lexer { source }
    tokens = lexer.tokenize()
    closers = []
    if recovering {
      for diagnostic of lexer.diagnostics {
        location := diagnosticLocation(diagnostic)
        issues.push(ParserIssue { message: diagnostic.message, span: SourceSpan { start: location, end: location } })
        if diagnostic.message.startsWith("Unterminated") { unterminated = true }
      }
    }
    pos = 0
    remainingTypeClosers = 0
    previousToken = none
    start := location()
    let statements: Statement[] = []
    while !atEnd() { appendStatement(statements) }
    // Strict callers see parser errors first; lexer diagnostics fail an otherwise valid parse.
    if !recovering && lexer.diagnostics.length > 0 {
      diagnostic := lexer.diagnostics[0]
      failAt(diagnosticLocation(diagnostic), diagnostic.message)
    }
    return Program { kind: "program", statements, span: span(start) }
  }

  private diagnosticLocation(diagnostic: LexerDiagnostic): AstLocation {
    let offset = 0
    let sourceLine = 1
    while offset < source.length && sourceLine < diagnostic.line {
      if source[offset] == '\n' { sourceLine += 1 }
      offset += 1
    }
    offset += diagnostic.column - 1
    if offset > source.length { offset = source.length }
    return AstLocation { line: diagnostic.line, column: diagnostic.column, offset }
  }

  // While recovering, a statement with a mistake is reported and left out, and
  // parsing goes on after it. Otherwise the first mistake ends everything.
  appendStatement(statements: Statement[], inBlock: bool = false): none {
    // A semicolon may follow any statement, including block-ended ones that
    // do not consume their own terminator (`if c { };`, `class A {};`).
    if match(TokenType.Semicolon) { return }
    start := pos
    statement := if inBlock then parseLocalStatement(this) else parseStatement()
    mistake := failure else {
      statements.push(statement)
      return
    }
    if !recovering { return }
    // Tokens can be read again from here on.
    failure = none
    if !unterminated || !atEnd() { issues.push(mistake) }
    // Make progress, then synchronize at a delimiter or a later source line.
    if skipBraces(start) { return }
    if pos == start && !atEnd() { advance() }
    while !atEnd() {
      if inBlock && check(TokenType.RightBrace) { break }
      if match(TokenType.Semicolon) { break }
      if pos > start && current().line > tokens[start].line { break }
      advance()
    }
  }

  // Skips the rest of a statement that has braces, so that their contents are
  // not taken for what follows it. Whether a brace ends the statement shows in
  // the layout: it is on the same line, or right below where that began.
  private skipBraces(start: int): bool {
    if closers.length == 0 { closers = pairBraces() }
    first := tokens[start]
    let found = false
    let index = start
    while index < tokens.length {
      token := tokens[index]
      if token.kind == TokenType.RightBrace || token.kind == TokenType.EndOfFile { return false }
      if index > pos && !found && token.line > tokens[pos].line { return false }
      if token.kind != TokenType.LeftBrace { index += 1; continue }
      closer := closers[index]
      if closer < 0 { return false }
      index = closer + 1
      // The mistake comes after these braces.
      if index <= pos { continue }
      found = true
      if tokens[closer].line != first.line && tokens[closer].column != first.column { return false }
      if tokens[index].kind == TokenType.Else { continue }
      while pos < index { advance() }
      return true
    }
    return false
  }

  // Where the brace that each token opens is closed, or -1. Done once, as a
  // file can have many mistakes.
  private pairBraces(): int[] {
    let pairs: int[] = []
    let open: int[] = []
    for index of 0..<tokens.length {
      pairs.push(-1)
      if tokens[index].kind == TokenType.LeftBrace { open.push(index) }
      if tokens[index].kind == TokenType.RightBrace && open.length > 0 { pairs[open.pop()!] = index }
    }
    return pairs
  }

  reportIssue(message: string): none {
    start := location()
    issues.push(ParserIssue { message, span: SourceSpan { start, end: start } })
  }

  // Counts a construct inside another one. All later phases follow the tree
  // with recursion, so it must not be deeper than their stack. A step in a
  // chain such as `a + b + c` counts for less, as it takes less of it. The
  // caller sets `depth` back when the construct ends.
  enter(cost: int = 4): none {
    depth += cost
    if depth > DEEPEST { fail("This is too long or nested too deeply; give some of its parts names") }
  }

  // Shared parser state operations are public to the focused parser modules;
  // callers should use parse() or parseWithRecovery().
  current(): Token {
    if failure != none { return endAt(tokens[pos]) }
    if remainingTypeClosers > 0 { return typeCloser(tokens[pos].length - remainingTypeClosers) }
    if caseArmBoundary >= 0 && pos >= caseArmBoundary { return caseArmEnd() }
    return tokens[pos]
  }

  private caseArmEnd(): Token => endAt(tokens[caseArmBoundary])

  // Stands for the end of the input, before a token.
  private endAt(token: Token): Token {
    return Token { kind: TokenType.EndOfFile, length: 0, valueOffset: token.offset, valueLength: 0, needsDecode: false, line: token.line, column: token.column, offset: token.offset }
  }

  private typeCloser(part: int): Token {
    token := tokens[pos]
    return Token { kind: TokenType.Greater, length: 1, valueOffset: token.offset + part, valueLength: 1, needsDecode: false, line: token.line, column: token.column + part, offset: token.offset + part }
  }

  peek(offset: int = 0): Token {
    if failure != none { return endAt(tokens[pos]) }
    if remainingTypeClosers > 0 && offset < remainingTypeClosers {
      return typeCloser(tokens[pos].length - remainingTypeClosers + offset)
    }
    index := pos + offset + if remainingTypeClosers > 0 then 1 - remainingTypeClosers else 0
    if caseArmBoundary >= 0 && index >= caseArmBoundary { return caseArmEnd() }
    if index >= tokens.length { return tokens[tokens.length - 1] }
    return tokens[index]
  }

  atEnd(): bool { return current().kind == TokenType.EndOfFile }

  advance(): Token {
    token := current()
    if inTagAttribute {
      if token.kind == TokenType.LeftParen || token.kind == TokenType.LeftBracket || token.kind == TokenType.LeftBrace {
        tagAttributeDelimiterDepth += 1
      } else if token.kind == TokenType.RightParen || token.kind == TokenType.RightBracket || token.kind == TokenType.RightBrace {
        tagAttributeDelimiterDepth -= 1
      }
    }
    if token.kind != TokenType.EndOfFile {
      previousToken = token
      if remainingTypeClosers > 0 {
        remainingTypeClosers -= 1
        if remainingTypeClosers == 0 { pos += 1 }
      } else { pos += 1 }
    }
    return token
  }

  check(kind: TokenType): bool { return current().kind == kind }

  // Matches a contextual keyword, which the lexer reports as an identifier.
  matchContextual(word: string): bool {
    if !isContextualKeyword(current(), source, word) { return false }
    advance()
    return true
  }

  expectContextual(word: string): none {
    if !matchContextual(word) { fail("Expected '${word}' before ${described()}") }
  }

  match(kind: TokenType): bool {
    if !check(kind) { return false }
    advance()
    return true
  }

  expect(kind: TokenType, message: string = ""): Token {
    if failure != none { return current() }
    // The lexer retains shift operators. Split only when the grammar expects
    // a closing type delimiter, preserving offsets for subsequent diagnostics.
    if kind == TokenType.Greater && (check(TokenType.GreaterGreater) || check(TokenType.GreaterGreaterGreater)) {
      // Expose virtual closing tokens instead of copying the complete token
      // array for every nested generic. Lookahead and previous spans see the
      // same individual '>' tokens; expression shifts stay intact.
      remainingTypeClosers = current().length
    }
    if check(kind) { return advance() }
    let expectedMessage = message
    if expectedMessage == "" { expectedMessage = "Expected " + expectedLabel(kind) + " before " + described() }
    if recovering && atEnd() && (kind == TokenType.RightBrace || kind == TokenType.RightParen || kind == TokenType.RightBracket) {
      if !unterminated { reportIssue(expectedMessage) }
      return current()
    }
    fail(expectedMessage)
    return current()
  }

  fail(message: string): none { failAt(location(), message) }

  // Whether what is being parsed is given up.
  failed(): bool => failure != none

  failAt(location: AstLocation, message: string): none {
    // Whatever comes after the first mistake is a consequence of it.
    if failure != none { return }
    failure = ParserIssue { message, span: SourceSpan { start: location, end: location } }
  }

  private expectedLabel(kind: TokenType): string {
    if kind == TokenType.Identifier { return "a name" }
    if kind == TokenType.RightParen { return "')'" }
    if kind == TokenType.RightBrace { return "'}'" }
    if kind == TokenType.RightBracket { return "']'" }
    if kind == TokenType.LeftParen { return "'('" }
    if kind == TokenType.LeftBrace { return "'{'" }
    if kind == TokenType.LeftBracket { return "'['" }
    if kind == TokenType.Colon { return "':'" }
    if kind == TokenType.ColonEqual { return "':='" }
    if kind == TokenType.Equal { return "'='" }
    if kind == TokenType.Less { return "'<'" }
    if kind == TokenType.Greater { return "'>'" }
    if kind == TokenType.Slash { return "'/'" }
    if kind == TokenType.Semicolon { return "';'" }
    if kind == TokenType.Dot { return "'.'" }
    if kind == TokenType.Ellipsis { return "'...'" }
    if kind == TokenType.Arrow { return "'=>'" }
    if kind == TokenType.RightArrow { return "'->'" }
    if kind == TokenType.Then { return "'then'" }
    if kind == TokenType.Else { return "'else'" }
    if kind == TokenType.Of { return "'of'" }
    if kind == TokenType.While { return "'while'" }
    if kind == TokenType.For { return "'for'" }
    if kind == TokenType.Let { return "'let'" }
    if kind == TokenType.Function { return "'function'" }
    if kind == TokenType.Class { return "'class'" }
    if kind == TokenType.StringLiteral { return "a string" }
    return "token"
  }

  text(token: Token): string { return tokenValue(token, source) }
  // What comes next, for a message.
  private described(): string {
    if pos >= tokens.length - 1 { return "the end of the file" }
    return if atEnd() then "the next case arm" else "'${text(current())}'"
  }

  location(): AstLocation {
    token := current()
    return AstLocation { line: token.line, column: token.column, offset: token.offset }
  }

  span(start: AstLocation): SourceSpan {
    return SourceSpan { start, end: previousEnd() }
  }

  previousEnd(): AstLocation {
    previous := previousToken ?? current()
    return AstLocation {
      line: previous.line,
      column: previous.column + previous.length,
      offset: previous.offset + previous.length,
    }
  }

  // Whether the token before this one is the same, with nothing between them.
  repeatsPrevious(): bool {
    if previousToken == none { return false }
    return previousToken!.kind == current().kind && previousToken!.offset + previousToken!.length == current().offset
  }

  sameLineAsPrevious(): bool {
    if previousToken == none { return false }
    return previousToken!.line == current().line
  }

  previousIs(kind: TokenType): bool {
    if previousToken == none { return false }
    return previousToken!.kind == kind
  }

  immediatelyAfterPrevious(): bool {
    previous := previousToken else { return false }
    return previous.offset + previous.length == current().offset
  }

  consumeSemicolon(): none { match(TokenType.Semicolon) }

  // A `-` immediately followed by a numeric literal, such as `-1` or `-2.5`.
  negativeNumberAt(offset: int): bool {
    return peek(offset).kind == TokenType.Minus && isNumericLiteral(peek(offset + 1).kind)
  }

  locationSpan(): SourceSpan { start := location(); return SourceSpan { start, end: start } }

  // --------------------------------------------------------------------------
  // Focused parser-module entry points
  // --------------------------------------------------------------------------

  parseStatement(): Statement { return parseStatementImpl(this) }
  parseExport(): Statement { return parseExportImpl(this) }
  parseConst(exported: bool): Statement { return parseConstImpl(this, exported) }
  parseReadonly(exported: bool): Statement { return parseReadonlyImpl(this, exported) }
  parseLet(): Statement { return parseLetImpl(this) }
  parseLetDeclarator(start: AstLocation, forInitializer: bool): LetDeclaration { return parseLetDeclaratorImpl(this, start, forInitializer) }
  parseFunction(exported: bool, static_: bool, isolated_: bool, private_: bool, legacyMethod: bool = false): FunctionDeclaration {
    return parseFunctionImpl(this, exported, static_, isolated_, private_, legacyMethod)
  }
  parseClass(exported: bool, private_: bool): Statement { return parseClassImpl(this, exported, private_) }
  parseInterface(exported: bool): Statement { return parseInterfaceImpl(this, exported) }
  parseEnum(exported: bool): Statement { return parseEnumImpl(this, exported) }
  parseTypeAlias(exported: bool): Statement { return parseTypeAliasImpl(this, exported) }
  parseImport(): Statement { return parseImportImpl(this) }
  parseMockImport(): Statement { return parseMockImportImpl(this) }

  parseBlock(): Block { return parseBlockImpl(this) }
  parseYieldBlock(): YieldBlockExpression { return parseYieldBlockImpl(this) }
  parseCaseExpression(): Expression { return parseCaseExpressionImpl(this) }
  destructuringShape(): string { return destructuringShapeImpl(this) }
  looksLikePattern(separator: TokenType): bool { return looksLikePatternImpl(this, separator) }
  parseDestructuring(shape: string, bindingKind: string, separator: TokenType): Statement {
    return parseDestructuringImpl(this, shape, bindingKind, separator)
  }

  parseOptionalType(weakField: bool = false): TypeAnnotation | none { return parseOptionalTypeImpl(this, weakField) }
  parseTypeAnnotation(): TypeAnnotation { return parseTypeAnnotationImpl(this) }
  parseTypeArguments(): TypeAnnotation[] { return parseTypeArgumentsImpl(this) }
  parseNamedType(): NamedType { return parseNamedTypeImpl(this) }

  parseExpression(): Expression { return parseExpressionImpl(this) }
  parseCondition(): Expression { return parseConditionImpl(this) }
  parseAdditive(): Expression { return parseAdditiveImpl(this) }
  parseUnary(): Expression { return parseUnaryImpl(this) }
}
