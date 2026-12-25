// A performance-oriented lexer written in Doof.
//
// The scanner keeps the source immutable and advances one cursor through it.
// Tokens are structs so an array of tokens stays a value array in generated
// C++. Tokens keep source spans instead of eagerly copying their text; callers
// can materialize a value with tokenValue only when a parser needs it.

import { charFromUtf8 } from "../host/host"

export enum TokenType {
  IntLiteral,
  LongLiteral,
  FloatLiteral,
  DoubleLiteral,
  StringLiteral,
  CharLiteral,
  TemplateLiteralStart,
  TemplateLiteralMiddle,
  TemplateLiteralEnd,
  Identifier,
  CallerIntrinsic,
  Const,
  Readonly,
  Let,
  Function,
  Return,
  Yield,
  If,
  Else,
  Then,
  While,
  For,
  Of,
  Break,
  Continue,
  Case,
  Class,
  Struct,
  Interface,
  Implements,
  Enum,
  Type,
  Import,
  Export,
  As,
  True,
  False,
  None,
  Null,
  Void,
  Try,
  Catch,
  Static,
  This,
  Weak,
  Destructor,
  Async,
  Retire,
  Isolated,
  Private,
  Mock,
  Plus,
  Minus,
  Star,
  Slash,
  Backslash,
  Percent,
  StarStar,
  Ampersand,
  Pipe,
  Caret,
  Tilde,
  LessLess,
  GreaterGreater,
  GreaterGreaterGreater,
  AmpersandAmpersand,
  PipePipe,
  Bang,
  QuestionQuestion,
  EqualEqual,
  BangEqual,
  Less,
  LessEqual,
  Greater,
  GreaterEqual,
  Equal,
  ColonEqual,
  LeftArrow,
  PlusEqual,
  MinusEqual,
  StarEqual,
  SlashEqual,
  BackslashEqual,
  PercentEqual,
  StarStarEqual,
  AmpersandEqual,
  PipeEqual,
  CaretEqual,
  LessLessEqual,
  GreaterGreaterEqual,
  QuestionQuestionEqual,
  LeftParen,
  RightParen,
  LeftBrace,
  RightBrace,
  LeftBracket,
  RightBracket,
  Dot,
  DotDot,
  DotDotLess,
  Comma,
  Colon,
  DoubleColon,
  Semicolon,
  RightArrow,
  Arrow,
  QuestionDot,
  BangDot,
  QuestionBracket,
  Question,
  Underscore,
  DollarBrace,
  TagOpen,
  TagText,
  Ellipsis,
  EndOfFile,
}

export struct Token {
  readonly kind: TokenType
  readonly length: int
  readonly valueOffset: int
  readonly valueLength: int
  readonly needsDecode: bool
  readonly line: int
  readonly column: int
  readonly offset: int
}

export struct LexerDiagnostic {
  readonly severity: string
  readonly message: string
  readonly line: int
  readonly column: int
}

// What may follow a backslash. The characters of a string are bytes, so one
// beyond ASCII is written as itself.
readonly ESCAPES = "ntr0\\\"'`$"

function decodeEscapeCharacter(escaped: char): string {
  if escaped == 'n' { return "\n" }
  if escaped == 't' { return "\t" }
  if escaped == 'r' { return "\r" }
  if escaped == '\\' { return "\\" }
  if escaped == '"' { return "\"" }
  if escaped == '\'' { return "'" }
  if escaped == '`' { return "`" }
  if escaped == '$' { return "$" }
  if escaped == '0' { return string('\0') }
  return string(escaped)
}

export function isNumericLiteral(kind: TokenType): bool {
  return kind == TokenType.IntLiteral || kind == TokenType.LongLiteral || kind == TokenType.FloatLiteral || kind == TokenType.DoubleLiteral
}

// Contextual keywords such as `from` lex as identifiers so programs may use
// them as names; grammar positions that need them compare the identifier text.
export function isContextualKeyword(token: Token, source: string, word: string): bool {
  return token.kind == TokenType.Identifier && token.valueLength == word.length && tokenValue(token, source) == word
}

export function tokenValue(token: Token, source: string): string {
  raw := source.substring(token.valueOffset, token.valueOffset + token.valueLength)
  if isNumericLiteral(token.kind) {
    if raw.contains("_") { return raw.replaceAll("_", "") }
    return raw
  }
  if !token.needsDecode { return raw }

  let value = ""
  let index = 0
  while index < raw.length {
    if raw[index] == '\\' && index + 1 < raw.length {
      index = index + 1
      value = value + decodeEscapeCharacter(raw[index])
      index = index + 1
    } else {
      width := utf8SequenceLength(raw[index])
      value = value + raw.substring(index, index + width)
      index = index + width
    }
  }
  return value
}

function utf8SequenceLength(first: char): int {
  value := int(first)
  if value < 128 { return 1 }
  if value >= 194 && value <= 223 { return 2 }
  if value >= 224 && value <= 239 { return 3 }
  if value >= 240 && value <= 244 { return 4 }
  return 1
}

export isolated function charTokenValue(token: Token, source: string): char {
  value := tokenValue(token, source)
  if value.length == 0 { return '\0' }
  return charFromUtf8(value)
}

function keywordType(word: string): TokenType {
  // Length partitioning avoids comparing every identifier against every
  // keyword. This is faster than allocating a map for a few dozen constants.
  if word.length == 2 {
    if word == "if" { return TokenType.If }
    if word == "of" { return TokenType.Of }
    if word == "as" { return TokenType.As }
  } else if word.length == 3 {
    if word == "let" { return TokenType.Let }
    if word == "for" { return TokenType.For }
    if word == "try" { return TokenType.Try }
  } else if word.length == 4 {
    if word == "else" { return TokenType.Else }
    if word == "then" { return TokenType.Then }
    if word == "case" { return TokenType.Case }
    if word == "type" { return TokenType.Type }
    if word == "enum" { return TokenType.Enum }
    if word == "true" { return TokenType.True }
    if word == "none" { return TokenType.None }
    if word == "null" { return TokenType.Null }
    if word == "void" { return TokenType.Void }
    if word == "this" { return TokenType.This }
    if word == "weak" { return TokenType.Weak }
    if word == "mock" { return TokenType.Mock }
  } else if word.length == 5 {
    if word == "const" { return TokenType.Const }
    if word == "yield" { return TokenType.Yield }
    if word == "while" { return TokenType.While }
    if word == "break" { return TokenType.Break }
    if word == "class" { return TokenType.Class }
    if word == "false" { return TokenType.False }
    if word == "catch" { return TokenType.Catch }
    if word == "async" { return TokenType.Async }
  } else if word.length == 6 {
    if word == "return" { return TokenType.Return }
    if word == "struct" { return TokenType.Struct }
    if word == "import" { return TokenType.Import }
    if word == "export" { return TokenType.Export }
    if word == "static" { return TokenType.Static }
    if word == "retire" { return TokenType.Retire }
  } else if word.length == 7 {
    if word == "private" { return TokenType.Private }
  } else if word.length == 8 {
    if word == "readonly" { return TokenType.Readonly }
    if word == "function" { return TokenType.Function }
    if word == "continue" { return TokenType.Continue }
    if word == "isolated" { return TokenType.Isolated }
  } else if word.length == 9 {
    if word == "interface" { return TokenType.Interface }
  } else if word.length == 10 {
    if word == "implements" { return TokenType.Implements }
    if word == "destructor" { return TokenType.Destructor }
  }
  return TokenType.Identifier
}

export class LexerTrivia {
  start: int
  end: int
}

export class Lexer {
  readonly source: string
  retainTrivia: bool = false
  trivia: LexerTrivia[] = []
  let pos: int = 0
  let line: int = 1
  let column: int = 1
  tokens: Token[] = []
  diagnostics: LexerDiagnostic[] = []
  templateDelimiters: char[] = []
  braceDepth: int[] = []
  interpolationLines: int[] = []
  interpolationColumns: int[] = []
  let tagMode = "code"
  tagModeStack: string[] = []
  tagExpressionDepths: int[] = []
  let tagGenericDepth = 0
  let tagAttributeDelimiterDepth = 0

  tokenize(): Token[] {
    // Reserve a conservative token estimate before the scan. Doof arrays map
    // to shared vector storage, so this avoids repeated vector growth/moves on
    // large source files while preserving the normal dynamic semantics.
    tokens.reserve(source.length \ 2 + 16)
    // Some editors put a byte order mark at the start of a file.
    if source.length >= 3 && int(source[0]) == 239 && int(source[1]) == 187 && int(source[2]) == 191 { pos = 3 }
    if peek() == '#' && peek(1) == '!' {
      while pos < source.length && peek() != '\n' { advance() }
    }
    while pos < source.length {
      if tagMode == "children" {
        if peek() == '<' && peek(1) == '/' {
          emit(TokenType.Less, line, column, pos, 1)
          emit(TokenType.Slash, line, column, pos, 1)
          tagMode = "closing-tag"
          continue
        }
        if peek() == '<' && isIdentStart(peek(1)) {
          beginTag()
          continue
        }
        if peek() == '{' {
          beginTagExpression()
          continue
        }
        readTagText()
        continue
      }

      if tagMode == "opening-tag" || tagMode == "closing-tag" {
        skipWhitespaceAndComments()
        if pos >= source.length { break }
        if tagMode == "opening-tag" && peek() == '{' {
          beginTagExpression()
          continue
        }
        if tagMode == "opening-tag" && tagAttributeDelimiterDepth == 0 && peek() == '<' {
          tagGenericDepth = tagGenericDepth + 1
          emit(TokenType.Less, line, column, pos, 1)
          continue
        }
        if peek() == '>' && tagAttributeDelimiterDepth == 0 && tagGenericDepth > 0 {
          tagGenericDepth = tagGenericDepth - 1
          emit(TokenType.Greater, line, column, pos, 1)
          continue
        }
        if peek() == '>' && tagAttributeDelimiterDepth == 0 {
          emit(TokenType.Greater, line, column, pos, 1)
          tagAttributeDelimiterDepth = 0
          if tagMode == "closing-tag" {
            tagMode = tagModeStack.pop()!
          } else if tokens.length >= 2 && tokens[tokens.length - 2].kind == TokenType.Slash {
            tagMode = tagModeStack.pop()!
          } else {
            tagMode = "children"
          }
          continue
        }
        if tagMode == "opening-tag" {
          if peek() == '(' || peek() == '[' {
            tagAttributeDelimiterDepth = tagAttributeDelimiterDepth + 1
          } else if (peek() == ')' || peek() == ']') && tagAttributeDelimiterDepth > 0 {
            tagAttributeDelimiterDepth = tagAttributeDelimiterDepth - 1
          }
        }
      }

      skipWhitespaceAndComments()
      if pos >= source.length { break }

      if (tagMode == "code" || tagMode == "tag-expression") && peek() == '<' && isIdentStart(peek(1)) && canStartTag() {
        beginTag()
        continue
      }

      if templateDelimiters.length > 0 && peek() == '}' && braceDepth[braceDepth.length - 1] == 0 {
        advance()
        ignoredBrace := braceDepth.pop()!
        ignoredLine := interpolationLines.pop()!
        ignoredColumn := interpolationColumns.pop()!
        readTemplateContinuation()
        continue
      }

      if tagMode == "tag-expression" && peek() == '}' {
        index := tagExpressionDepths.length - 1
        if tagExpressionDepths[index] == 0 {
          emit(TokenType.RightBrace, line, column, pos, 1)
          ignoredDepth := tagExpressionDepths.pop()!
          tagMode = tagModeStack.pop()!
          continue
        }
        tagExpressionDepths[index] = tagExpressionDepths[index] - 1
      } else if tagMode == "tag-expression" && peek() == '{' {
        index := tagExpressionDepths.length - 1
        tagExpressionDepths[index] = tagExpressionDepths[index] + 1
      }

      ch := peek()
      if ch == '"' || ch == '`' {
        readQuoted(ch)
      } else if ch == '\'' {
        readChar()
      } else if isDigit(ch) {
        readNumber()
      } else if isIdentStart(ch) {
        readIdentifier()
      } else {
        readOperatorOrPunctuation()
      }
    }

    if braceDepth.length > 0 {
      diagnostic("Unterminated string interpolation", interpolationLines[interpolationLines.length - 1], interpolationColumns[interpolationColumns.length - 1])
    }

    addToken(TokenType.EndOfFile, pos, 0, pos, 0, false, line, column)
    return tokens
  }

  private beginTag(): none {
    tagModeStack.push(tagMode)
    emit(TokenType.TagOpen, line, column, pos, 1)
    tagMode = "opening-tag"
    tagGenericDepth = 0
    tagAttributeDelimiterDepth = 0
  }

  private beginTagExpression(): none {
    tagModeStack.push(tagMode)
    tagExpressionDepths.push(0)
    emit(TokenType.LeftBrace, line, column, pos, 1)
    tagMode = "tag-expression"
  }

  // Up to a tag or an expression. Any other "<" is text.
  private readTagText(): none {
    start := pos
    tokenLine := line
    tokenColumn := column
    while pos < source.length && peek() != '{' && !(peek() == '<' && (peek(1) == '/' || isIdentStart(peek(1)))) { advance() }
    if pos > start { addToken(TokenType.TagText, start, pos - start, start, pos - start, false, tokenLine, tokenColumn) }
  }

  private canStartTag(): bool {
    if tokens.length == 0 { return true }
    if line > tokens[tokens.length - 1].line { return true }
    previous := tokens[tokens.length - 1].kind
    return previous == TokenType.Equal || previous == TokenType.ColonEqual
      || previous == TokenType.LeftParen || previous == TokenType.LeftBracket || previous == TokenType.LeftBrace
      || previous == TokenType.Comma || previous == TokenType.Colon || previous == TokenType.Semicolon
      || previous == TokenType.Return || previous == TokenType.Yield || previous == TokenType.Then || previous == TokenType.Else
      || previous == TokenType.Arrow || previous == TokenType.RightArrow
      || previous == TokenType.Plus || previous == TokenType.Minus || previous == TokenType.Star || previous == TokenType.Slash
      || previous == TokenType.Backslash || previous == TokenType.Percent || previous == TokenType.Ampersand
      || previous == TokenType.Pipe || previous == TokenType.Caret || previous == TokenType.Bang
      || previous == TokenType.EqualEqual || previous == TokenType.BangEqual || previous == TokenType.Less
      || previous == TokenType.LessEqual || previous == TokenType.Greater || previous == TokenType.GreaterEqual
      || previous == TokenType.QuestionQuestion || previous == TokenType.AmpersandAmpersand || previous == TokenType.PipePipe
  }

  private peek(offset: int = 0): char {
    if pos + offset >= source.length { return '\0' }
    return source[pos + offset]
  }

  private advance(): char {
    ch := source[pos]
    pos = pos + 1
    if ch == '\n' {
      line = line + 1
      column = 1
    } else {
      column = column + 1
    }
    return ch
  }

  private addToken(kind: TokenType, tokenOffset: int, tokenLength: int, valueOffset: int, valueLength: int, needsDecode: bool, tokenLine: int, tokenColumn: int): none {
    tokens.push(Token { kind, length: tokenLength, valueOffset, valueLength, needsDecode, line: tokenLine, column: tokenColumn, offset: tokenOffset })
  }

  private diagnostic(message: string, diagnosticLine: int, diagnosticColumn: int): none {
    diagnostics.push(LexerDiagnostic {
      severity: "error",
      message,
      line: diagnosticLine,
      column: diagnosticColumn,
    })
  }

  private skipWhitespaceAndComments(): none {
    while pos < source.length {
      ch := peek()
      if ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' {
        advance()
      } else if ch == '/' && peek(1) == '/' {
        start := pos
        while pos < source.length && peek() != '\n' { advance() }
        if retainTrivia { trivia.push(LexerTrivia { start, end: pos }) }
      } else if ch == '/' && peek(1) == '*' {
        start := pos
        commentLine := line
        commentColumn := column
        advance()
        advance()
        let terminated = false
        while pos < source.length {
          if peek() == '*' && peek(1) == '/' {
            advance()
            advance()
            terminated = true
            break
          }
          advance()
        }
        if retainTrivia { trivia.push(LexerTrivia { start, end: pos }) }
        if !terminated {
          diagnostic("Unterminated block comment", commentLine, commentColumn)
        }
      } else {
        break
      }
    }
  }

  private isDigit(ch: char): bool {
    return ch >= '0' && ch <= '9'
  }

  private isHexDigit(ch: char): bool {
    return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f') || (ch >= 'A' && ch <= 'F')
  }

  private isBaseDigit(ch: char, base: int): bool {
    if base == 10 { return isDigit(ch) }
    if base == 16 { return isHexDigit(ch) }
    return ch == '0' || ch == '1'
  }

  private isIdentStart(ch: char): bool {
    return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || ch == '_'
  }

  private isIdentPart(ch: char): bool {
    return isIdentStart(ch) || isDigit(ch)
  }

  // Reads letters and digits that follow a number, which then is none.
  // Returns whether there were any.
  private rejectNumberTail(start: int, tokenLine: int, tokenColumn: int): bool {
    if !isIdentPart(peek()) { return false }
    while isIdentPart(peek()) { advance() }
    diagnostic("\"${source.substring(start, pos)}\" is not a number", tokenLine, tokenColumn)
    return true
  }

  // Returns whether there were any.
  private readDigits(base: int): bool {
    let sawDigit = false

    while pos < source.length {
      ch := peek()
      if isBaseDigit(ch, base) {
        advance()
        sawDigit = true
      } else if ch == '_' {
        if sawDigit && isBaseDigit(peek(1), base) {
          advance()
        } else {
          separatorLine := line
          separatorColumn := column
          while peek() == '_' { advance() }
          diagnostic("Numeric separators must appear between digits", separatorLine, separatorColumn)
        }
      } else {
        break
      }
    }
    return sawDigit
  }

  private readNumber(): none {
    start := pos
    tokenLine := line
    tokenColumn := column
    if peek() == '0' && (peek(1) == 'x' || peek(1) == 'X') {
      advance()
      advance()
      readBaseNumber(16, start, tokenLine, tokenColumn)
      return
    }
    if peek() == '0' && (peek(1) == 'b' || peek(1) == 'B') {
      advance()
      advance()
      readBaseNumber(2, start, tokenLine, tokenColumn)
      return
    }

    _ := readDigits(10)
    let fractional = false
    if peek() == '.' && peek(1) != '.' && peek(1) != '<' {
      advance()
      _ := readDigits(10)
      fractional = true
    }
    // An exponent (`1e-10`, `6.02E23`) makes the literal floating-point. The
    // `e` must introduce digits; otherwise it starts the next token as before.
    if (peek() == 'e' || peek() == 'E') && (isDigit(peek(1)) || ((peek(1) == '+' || peek(1) == '-') && isDigit(peek(2)))) {
      advance()
      if peek() == '+' || peek() == '-' { advance() }
      _ := readDigits(10)
      fractional = true
    }
    if fractional {
      valueEnd := pos
      if peek() == 'L' || peek() == 'l' {
        diagnostic("Long literals must be whole numbers without a fraction or exponent", line, column)
        advance()
      }
      if peek() == 'f' || peek() == 'F' {
        advance()
        _ := rejectNumberTail(start, tokenLine, tokenColumn)
        addToken(TokenType.FloatLiteral, start, pos - start, start, valueEnd - start, false, tokenLine, tokenColumn)
      } else {
        _ := rejectNumberTail(start, tokenLine, tokenColumn)
        addToken(TokenType.DoubleLiteral, start, pos - start, start, valueEnd - start, false, tokenLine, tokenColumn)
      }
      return
    }
    readNumericSuffix(start, pos, tokenLine, tokenColumn)
  }

  private readBaseNumber(base: int, start: int, tokenLine: int, tokenColumn: int): none {
    if !readDigits(base) && !isIdentPart(peek()) {
      diagnostic("\"${source.substring(start, pos)}\" is not a number", tokenLine, tokenColumn)
      addToken(TokenType.IntLiteral, start, pos - start, start, 1, false, tokenLine, tokenColumn)
      return
    }
    readNumericSuffix(start, pos, tokenLine, tokenColumn)
  }

  private readNumericSuffix(valueStart: int, valueEnd: int, tokenLine: int, tokenColumn: int): none {
    let kind = TokenType.IntLiteral
    if peek() == 'L' || peek() == 'l' {
      advance()
      kind = TokenType.LongLiteral
    } else if peek() == 'f' || peek() == 'F' {
      advance()
      kind = TokenType.FloatLiteral
    }
    // What is wrong gets the value of its first digit, so that nothing else is
    // said about it.
    let valueLength = valueEnd - valueStart
    if rejectNumberTail(valueStart, tokenLine, tokenColumn) { valueLength = 1 }
    addToken(kind, valueStart, pos - valueStart, valueStart, valueLength, false, tokenLine, tokenColumn)
  }

  private readIdentifier(): none {
    start := pos
    tokenLine := line
    tokenColumn := column
    while pos < source.length && isIdentPart(peek()) { advance() }

    let value = source.substring(start, pos)
    if value == "try" && (peek() == '!' || peek() == '?') {
      advance()
      addToken(TokenType.Identifier, start, pos - start, start, pos - start, false, tokenLine, tokenColumn)
      return
    }

    if value == "_" {
      addToken(TokenType.Underscore, start, pos - start, start, pos - start, false, tokenLine, tokenColumn)
    } else {
      addToken(keywordType(value), start, pos - start, start, pos - start, false, tokenLine, tokenColumn)
    }
  }

  private readQuoted(delimiter: char): none {
    start := pos
    tokenLine := line
    tokenColumn := column
    advance()
    contentStart := pos
    let needsDecode = false
    let closed = false

    while pos < source.length && peek() != delimiter {
      if peek() == '$' && peek(1) == '{' {
        addToken(TokenType.TemplateLiteralStart, start, pos - start, contentStart, pos - contentStart, needsDecode, tokenLine, tokenColumn)
        interpolationLines.push(line)
        interpolationColumns.push(column)
        advance()
        advance()
        templateDelimiters.push(delimiter)
        braceDepth.push(0)
        return
      }
      if peek() == '\\' {
        needsDecode = true
        skipEscape()
      } else {
        advance()
      }
    }

    if pos < source.length {
      advance()
      closed = true
    }
    else { diagnostic("Unterminated string literal", tokenLine, tokenColumn) }
    let valueEnd = pos
    if closed { valueEnd = pos - 1 }
    addToken(TokenType.StringLiteral, start, pos - start, contentStart, valueEnd - contentStart, needsDecode, tokenLine, tokenColumn)
  }

  // Moves past a backslash and what it escapes.
  private skipEscape(): none {
    escapeLine := line
    escapeColumn := column
    advance()
    if pos >= source.length { return }
    start := pos
    escaped := peek()
    width := utf8SequenceLength(escaped)
    while pos < source.length && pos < start + width { advance() }
    // A line that ends with a backslash goes on with a line break.
    if ESCAPES.contains(string(escaped)) || int(escaped) < 32 { return }
    diagnostic("\"\\${source.substring(start, pos)}\" is not an escape; write \"\\\\\" for a backslash", escapeLine, escapeColumn)
  }

  private readTemplateContinuation(): none {
    start := pos
    tokenLine := line
    tokenColumn := column
    delimiter := templateDelimiters[templateDelimiters.length - 1]
    contentStart := pos
    let needsDecode = false
    let closed = false

    while pos < source.length && peek() != delimiter {
      if peek() == '$' && peek(1) == '{' {
        addToken(TokenType.TemplateLiteralMiddle, start, pos - start, contentStart, pos - contentStart, needsDecode, tokenLine, tokenColumn)
        interpolationLines.push(line)
        interpolationColumns.push(column)
        advance()
        advance()
        braceDepth.push(0)
        return
      }
      if peek() == '\\' {
        needsDecode = true
        skipEscape()
      } else {
        advance()
      }
    }

    if pos < source.length {
      advance()
      closed = true
    }
    else { diagnostic("Unterminated template literal", tokenLine, tokenColumn) }
    let valueEnd = pos
    if closed { valueEnd = pos - 1 }
    ignoredDelimiter := templateDelimiters.pop()!
    addToken(TokenType.TemplateLiteralEnd, start, pos - start, contentStart, valueEnd - contentStart, needsDecode, tokenLine, tokenColumn)
  }

  private readChar(): none {
    start := pos
    tokenLine := line
    tokenColumn := column
    advance()
    valueStart := pos
    let needsDecode = false
    if peek() == '\\' {
      needsDecode = true
      skipEscape()
    } else if peek() == '\'' && peek(1) != '\'' {
      diagnostic("A character literal needs a character", tokenLine, tokenColumn)
    } else if pos < source.length {
      width := utf8SequenceLength(peek())
      let consumed = 0
      while consumed < width && pos < source.length {
        advance()
        consumed = consumed + 1
      }
    }
    valueEnd := pos
    if pos < source.length && peek() == '\'' { advance() }
    else {
      let end = pos
      while end < source.length && source[end] != '\'' && source[end] != '\n' { end += 1 }
      if end < source.length && source[end] == '\'' {
        diagnostic("A character literal holds one character; write a string as \"...\"", tokenLine, tokenColumn)
        while pos <= end { advance() }
      } else {
        diagnostic("Unterminated character literal", tokenLine, tokenColumn)
        while pos < end { advance() }
      }
    }
    addToken(TokenType.CharLiteral, start, pos - start, valueStart, valueEnd - valueStart, needsDecode, tokenLine, tokenColumn)
  }

  private emit(kind: TokenType, tokenLine: int, tokenColumn: int, start: int, count: int): none {
    // Operators are on the hot path. Unroll the tiny fixed-width consume so
    // no range/iterator object is created for each punctuation token.
    if count > 0 { advance() }
    if count > 1 { advance() }
    if count > 2 { advance() }
    if count > 3 { advance() }
    if count > 4 { advance() }
    if count > 5 { advance() }
    if count > 6 { advance() }
    addToken(kind, start, count, start, count, false, tokenLine, tokenColumn)
  }

  private readOperatorOrPunctuation(): none {
    start := pos
    tokenLine := line
    tokenColumn := column
    ch := peek()

    if ch == '(' { emit(TokenType.LeftParen, tokenLine, tokenColumn, start, 1); return }
    if ch == ')' { emit(TokenType.RightParen, tokenLine, tokenColumn, start, 1); return }
    if ch == '{' {
      advance()
      if braceDepth.length > 0 { braceDepth[braceDepth.length - 1] = braceDepth[braceDepth.length - 1] + 1 }
      addToken(TokenType.LeftBrace, start, 1, start, 1, false, tokenLine, tokenColumn)
      return
    }
    if ch == '}' {
      advance()
      if braceDepth.length > 0 { braceDepth[braceDepth.length - 1] = braceDepth[braceDepth.length - 1] - 1 }
      addToken(TokenType.RightBrace, start, 1, start, 1, false, tokenLine, tokenColumn)
      return
    }
    if ch == '[' { emit(TokenType.LeftBracket, tokenLine, tokenColumn, start, 1); return }
    if ch == ']' { emit(TokenType.RightBracket, tokenLine, tokenColumn, start, 1); return }
    if ch == ',' { emit(TokenType.Comma, tokenLine, tokenColumn, start, 1); return }
    if ch == ';' { emit(TokenType.Semicolon, tokenLine, tokenColumn, start, 1); return }
    if ch == '~' { emit(TokenType.Tilde, tokenLine, tokenColumn, start, 1); return }

    if ch == '.' {
      if peek(1) == '.' && peek(2) == '.' { emit(TokenType.Ellipsis, tokenLine, tokenColumn, start, 3) }
      else if peek(1) == '.' && peek(2) == '<' { emit(TokenType.DotDotLess, tokenLine, tokenColumn, start, 3) }
      else if peek(1) == '.' { emit(TokenType.DotDot, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Dot, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == ':' {
      if peek(1) == ':' { emit(TokenType.DoubleColon, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '=' { emit(TokenType.ColonEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Colon, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '=' {
      if peek(1) == '=' { emit(TokenType.EqualEqual, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '>' { emit(TokenType.Arrow, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Equal, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '+' {
      if peek(1) == '=' { emit(TokenType.PlusEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Plus, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '-' {
      if peek(1) == '>' { emit(TokenType.RightArrow, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '=' { emit(TokenType.MinusEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Minus, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '*' {
      if peek(1) == '*' && peek(2) == '=' { emit(TokenType.StarStarEqual, tokenLine, tokenColumn, start, 3) }
      else if peek(1) == '*' { emit(TokenType.StarStar, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '=' { emit(TokenType.StarEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Star, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '/' {
      if peek(1) == '=' { emit(TokenType.SlashEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Slash, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '%' {
      if peek(1) == '=' { emit(TokenType.PercentEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Percent, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '\\' {
      if peek(1) == '=' { emit(TokenType.BackslashEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Backslash, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '&' {
      if peek(1) == '&' { emit(TokenType.AmpersandAmpersand, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '=' { emit(TokenType.AmpersandEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Ampersand, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '|' {
      if peek(1) == '|' { emit(TokenType.PipePipe, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '=' { emit(TokenType.PipeEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Pipe, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '^' {
      if peek(1) == '=' { emit(TokenType.CaretEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Caret, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '<' {
      if peek(1) == '<' && peek(2) == '=' { emit(TokenType.LessLessEqual, tokenLine, tokenColumn, start, 3) }
      else if peek(1) == '<' { emit(TokenType.LessLess, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '-' { emit(TokenType.LeftArrow, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '=' { emit(TokenType.LessEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Less, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '>' {
      if peek(1) == '>' && peek(2) == '>' && peek(3) == '=' { emit(TokenType.GreaterGreaterEqual, tokenLine, tokenColumn, start, 4) }
      else if peek(1) == '>' && peek(2) == '>' { emit(TokenType.GreaterGreaterGreater, tokenLine, tokenColumn, start, 3) }
      else if peek(1) == '>' && peek(2) == '=' { emit(TokenType.GreaterGreaterEqual, tokenLine, tokenColumn, start, 3) }
      else if peek(1) == '>' { emit(TokenType.GreaterGreater, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '=' { emit(TokenType.GreaterEqual, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Greater, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '!' {
      if peek(1) == '=' { emit(TokenType.BangEqual, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '.' { emit(TokenType.BangDot, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Bang, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '?' {
      if peek(1) == '?' && peek(2) == '=' { emit(TokenType.QuestionQuestionEqual, tokenLine, tokenColumn, start, 3) }
      else if peek(1) == '?' { emit(TokenType.QuestionQuestion, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '.' { emit(TokenType.QuestionDot, tokenLine, tokenColumn, start, 2) }
      else if peek(1) == '[' { emit(TokenType.QuestionBracket, tokenLine, tokenColumn, start, 2) }
      else { emit(TokenType.Question, tokenLine, tokenColumn, start, 1) }
      return
    }
    if ch == '@' && pos + 7 <= source.length && source.substring(pos, pos + 7) == "@caller" && !isIdentPart(peek(7)) {
      emit(TokenType.CallerIntrinsic, tokenLine, tokenColumn, start, 7)
      return
    }

    code := int(ch)
    if code < 32 || code == 127 {
      diagnostic("Unexpected character with code ${code}", line, column)
      advance()
      return
    }
    width := utf8SequenceLength(ch)
    while pos < source.length && pos < start + width { advance() }
    diagnostic("Unexpected character: '${source.substring(start, pos)}'", tokenLine, tokenColumn)
  }
}
