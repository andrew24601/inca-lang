import { Assert as EditorAssert } from "std/assert"
import { Assert } from "std/assert"
import { Lexer, TokenType, charTokenValue, isContextualKeyword, isNumericLiteral, tokenValue } from "./lexer"

function types(source: string): TokenType[] {
  return Lexer { source }.tokenize().map(=> it.kind)
}

function assertTypes(actual: TokenType[], expected: TokenType[]): none {
  Assert.equal(actual.length, expected.length)
  for i of 0..<expected.length { Assert.equal(actual[i], expected[i]) }
}

readonly LARGE_SOURCE_BLOCK = "export class Point {\n  x, y: float\n  function display(): string {\n    return `Point: \${x}, \${y}`\n  }\n}\n\nfunction compute(value: int): int {\n  if value <= 0 { return 0 }\n  return (value * 2 + 1) ** 2\n}\n\n// operators, comments, literals, and keywords\n"

export function testHotPathTokens(): none {
  actual := types("let value := 42 + 3.5f // comment\nvalue")
  expected := [TokenType.Let, TokenType.Identifier, TokenType.ColonEqual,
    TokenType.IntLiteral, TokenType.Plus, TokenType.FloatLiteral,
    TokenType.Identifier, TokenType.EndOfFile]
  assertTypes(actual, expected)
}

export function testKeywordsAndOperators(): none {
  actual := types("function try! a() -> int { return a != 0 && true }")
  expected := [TokenType.Function, TokenType.Identifier, TokenType.Identifier,
    TokenType.LeftParen, TokenType.RightParen, TokenType.RightArrow,
    TokenType.Identifier, TokenType.LeftBrace, TokenType.Return,
    TokenType.Identifier, TokenType.BangEqual, TokenType.IntLiteral,
    TokenType.AmpersandAmpersand, TokenType.True, TokenType.RightBrace,
    TokenType.EndOfFile]
  assertTypes(actual, expected)
}

export function testAllKeywords(): none {
  actual := types("const readonly let function return yield if else then while for of break continue case class struct interface implements enum type import export as true false none null void try catch static this weak destructor async retire isolated private mock")
  expected := [TokenType.Const, TokenType.Readonly, TokenType.Let, TokenType.Function,
    TokenType.Return, TokenType.Yield, TokenType.If, TokenType.Else, TokenType.Then,
    TokenType.While, TokenType.For, TokenType.Of, TokenType.Break, TokenType.Continue,
    TokenType.Case, TokenType.Class, TokenType.Struct, TokenType.Interface,
    TokenType.Implements, TokenType.Enum, TokenType.Type, TokenType.Import,
    TokenType.Export, TokenType.As, TokenType.True, TokenType.False,
    TokenType.None, TokenType.Null, TokenType.Void, TokenType.Try, TokenType.Catch, TokenType.Static,
    TokenType.This, TokenType.Weak, TokenType.Destructor, TokenType.Async,
    TokenType.Retire, TokenType.Isolated, TokenType.Private,
    TokenType.Mock, TokenType.EndOfFile]
  assertTypes(actual, expected)
}

export function testFromAndWithAreContextualIdentifiers(): none {
  source := "from fromage \"from\" with"
  tokens := Lexer { source }.tokenize()
  assertTypes(tokens.map(=> it.kind), [TokenType.Identifier, TokenType.Identifier, TokenType.StringLiteral, TokenType.Identifier, TokenType.EndOfFile])
  Assert.isTrue(isContextualKeyword(tokens[3], source, "with"))
  Assert.isTrue(isContextualKeyword(tokens[0], source, "from"))
  Assert.isFalse(isContextualKeyword(tokens[1], source, "from"))
  Assert.isFalse(isContextualKeyword(tokens[2], source, "from"))
}

export function testNumericFormsAndSeparators(): none {
  lexer := Lexer { source: "0xFF_FF 0b1010_0001 42L 3.14 3.14f 30__000" }
  tokens := lexer.tokenize()
  Assert.equal(tokenValue(tokens[0], lexer.source), "0xFFFF")
  Assert.equal(tokenValue(tokens[1], lexer.source), "0b10100001")
  Assert.equal(tokens[2].kind, TokenType.LongLiteral)
  Assert.equal(tokens[3].kind, TokenType.DoubleLiteral)
  Assert.equal(tokens[4].kind, TokenType.FloatLiteral)
  Assert.equal(lexer.diagnostics.length, 1)
}

export function testNumericLiteralKinds(): none {
  tokens := Lexer { source: "1 2L 3.0 4.0f 'c' \"s\" true" }.tokenize()
  for i of 0..<4 { Assert.isTrue(isNumericLiteral(tokens[i].kind)) }
  for i of 4..<tokens.length { Assert.isFalse(isNumericLiteral(tokens[i].kind)) }
}

export function testLargeSourceCorpus(): none {
  source := LARGE_SOURCE_BLOCK.repeat(128)
  tokens := Lexer { source }.tokenize()
  Assert.equal(source.length, 31872)
  Assert.equal(tokens.length, 6785)
  Assert.equal(tokens[tokens.length - 1].kind, TokenType.EndOfFile)
}

export function testPositionsAndValues(): none {
  source := "let\n  x = 30_000"
  tokens := Lexer { source }.tokenize()
  Assert.equal(tokens[0].line, 1)
  Assert.equal(tokens[1].line, 2)
  Assert.equal(tokens[1].column, 3)
  Assert.equal(tokenValue(tokens[3], source), "30000")
  Assert.equal(tokens[3].offset, 10)
}

export function testUnicodeCharacterLiteralsAreSingleTokens(): none {
  accent := "é"
  face := "🙂"
  source := "'" + accent + "' '" + face + "'"
  tokens := Lexer { source }.tokenize()
  assertTypes(tokens.map(=> it.kind), [TokenType.CharLiteral, TokenType.CharLiteral, TokenType.EndOfFile])
  Assert.equal(tokenValue(tokens[0], source), accent)
  Assert.equal(tokenValue(tokens[1], source), face)
  Assert.equal(int(charTokenValue(tokens[0], source)), 233)
  Assert.equal(int(charTokenValue(tokens[1], source)), 128578)
}

export function testStringEscapeDecodingPreservesUnicodeBytes(): none {
  accent := "é"
  face := "🙂"
  source := "\"" + accent + "\\r\\n" + face + "\""
  tokens := Lexer { source }.tokenize()
  Assert.equal(tokenValue(tokens[0], source), accent + "\r\n" + face)
}

export function testUnknownEscapes(): none {
  for source of ["\"\\q\"", "\"\\u{41}\"", "'\\x'", "\"\\é\"", "\"${"\$"}{1} \\e\"", "`\\/`"] {
    lexer := Lexer { source }
    _ := lexer.tokenize()
    Assert.equal(lexer.diagnostics.length, 1)
    Assert.stringContains(lexer.diagnostics[0].message, "is not an escape; write \"\\\\\" for a backslash")
  }
  lexer := Lexer { source: "\"\\n\\t\\r\\0\\\\\\\"\\'\\`\\$ \\\n\"" }
  _ := lexer.tokenize()
  Assert.equal(lexer.diagnostics.length, 0)
}

export function testStringEscapeDecodingPreservesEmbeddedNul(): none {
  source := "\"a\\07\""
  tokens := Lexer { source }.tokenize()
  decoded := tokenValue(tokens[0], source)
  Assert.equal(decoded, "a" + string('\0') + "7")
  Assert.equal(decoded.length, 3)
}

export function testShebangIsIgnoredAtSourceStart(): none {
  source := "#!/usr/bin/env doof\nfunction main(): none {}"
  lexer := Lexer { source }
  tokens := lexer.tokenize()
  Assert.equal(lexer.diagnostics.length, 0)
  Assert.equal(tokens[0].kind, TokenType.Function)
  Assert.equal(tokens[0].line, 2)
  Assert.equal(tokens[0].column, 1)
  Assert.equal(tokens[0].offset, 20)
}

export function testShebangSupportsCRLF(): none {
  source := "#!/usr/bin/env doof\r\nfunction main(): none {}"
  tokens := Lexer { source }.tokenize()
  Assert.equal(tokens[0].kind, TokenType.Function)
  Assert.equal(tokens[0].line, 2)
  Assert.equal(tokens[0].column, 1)
  Assert.equal(tokens[0].offset, 21)
}

export function testShebangMayEndAtEndOfFile(): none {
  lexer := Lexer { source: "#!/usr/bin/env doof" }
  tokens := lexer.tokenize()
  Assert.equal(lexer.diagnostics.length, 0)
  Assert.equal(tokens.length, 1)
  Assert.equal(tokens[0].kind, TokenType.EndOfFile)
  Assert.equal(tokens[0].offset, 19)
}

export function testShebangIsRejectedAwayFromSourceStart(): none {
  lexer := Lexer { source: "\n#!/usr/bin/env doof" }
  lexer.tokenize()
  Assert.equal(lexer.diagnostics.length, 1)
  Assert.equal(lexer.diagnostics[0].message, "Unexpected character: '#'")
  Assert.equal(lexer.diagnostics[0].line, 2)
  Assert.equal(lexer.diagnostics[0].column, 1)
}

export function testLexesCallerIntrinsicAsOneToken(): none {
  source := "source: SourceLocation = @caller,"
  tokens := Lexer { source }.tokenize()
  Assert.equal(tokens[4].kind, TokenType.CallerIntrinsic)
  Assert.equal(tokens[4].line, 1)
  Assert.equal(tokens[4].column, 26)
  Assert.equal(tokenValue(tokens[5], source), ",", "token=" + tokenValue(tokens[5], source))
  Assert.equal(tokens[5].kind, TokenType.Comma)
}

export function testInterpolationAndComments(): none {
  source := "`hello \${name}!`"
  tokens := Lexer { source }.tokenize()
  Assert.equal(tokens[0].kind, TokenType.TemplateLiteralStart)
  Assert.equal(tokens[1].kind, TokenType.Identifier)
  Assert.equal(tokens[2].kind, TokenType.TemplateLiteralEnd)
  Assert.equal(tokenValue(tokens[2], source), "!")
  Assert.equal(tokens[3].kind, TokenType.EndOfFile)
}

export function testLexesTypedTagsWithRawTextAndLambdaAttributes(): none {
  source := "view := <Panel title=\"Welcome\" onClick=>println(\"hello\")>\n  Hello {name}\n  <Icon name=\"star\"/>\n</Panel>"
  lexer := Lexer { source }
  tokens := lexer.tokenize()
  Assert.equal(lexer.diagnostics.length, 0)
  let textCount = 0
  let arrowCount = 0
  for token of tokens {
    if token.kind == TokenType.TagText {
      textCount = textCount + 1
      if tokenValue(token, source).contains("Hello") { Assert.stringContains(tokenValue(token, source), "  Hello ") }
    }
    if token.kind == TokenType.Arrow { arrowCount = arrowCount + 1 }
  }
  Assert.equal(textCount, 3)
  Assert.equal(arrowCount, 1)
}

export function testLexesComparisonsInsideDelimitedTagShorthandAttributes(): none {
  greater := types("<Badge visible=>(count > 0)/>")
  assertTypes(greater, [TokenType.TagOpen, TokenType.Identifier, TokenType.Identifier,
    TokenType.Arrow, TokenType.LeftParen, TokenType.Identifier, TokenType.Greater,
    TokenType.IntLiteral, TokenType.RightParen, TokenType.Slash, TokenType.Greater,
    TokenType.EndOfFile])

  less := types("<Badge visible=>(count < 10)/>")
  assertTypes(less, [TokenType.TagOpen, TokenType.Identifier, TokenType.Identifier,
    TokenType.Arrow, TokenType.LeftParen, TokenType.Identifier, TokenType.Less,
    TokenType.IntLiteral, TokenType.RightParen, TokenType.Slash, TokenType.Greater,
    TokenType.EndOfFile])
}

export function testMultipleInterpolations(): none {
  tokens := Lexer { source: "\"\${first} and \${second}\"" }.tokenize()
  Assert.equal(tokens.length, 6)
  Assert.equal(tokens[0].kind, TokenType.TemplateLiteralStart)
  Assert.equal(tokens[1].kind, TokenType.Identifier)
  Assert.equal(tokens[2].kind, TokenType.TemplateLiteralMiddle)
  Assert.equal(tokens[3].kind, TokenType.Identifier)
  Assert.equal(tokens[4].kind, TokenType.TemplateLiteralEnd)
  Assert.equal(tokens[5].kind, TokenType.EndOfFile)
}

export function testDiagnosesInterpolationThatEndsAtEof(): none {
  lexer := Lexer { source: "\"value: \${42" }
  lexer.tokenize()
  Assert.equal(lexer.diagnostics.length, 1)
  Assert.equal(lexer.diagnostics[0].message, "Unterminated string interpolation")
  Assert.equal(lexer.diagnostics[0].line, 1)
  Assert.equal(lexer.diagnostics[0].column, 9)
}

export function testDiagnostics(): none {
  lexer := Lexer { source: "/* never ends" }
  lexer.tokenize()
  Assert.equal(lexer.diagnostics.length, 1)
  Assert.equal(lexer.diagnostics[0].message, "Unterminated block comment")
}

export function testEditorLexerRetainsCommentTriviaWithoutChangingTokens(): none {
  source := "/* preserve\n * indentation */\nfunction main(): none {} // tail"
  ordinary := Lexer { source }.tokenize()
  editor := Lexer { source, retainTrivia: true }
  tokens := editor.tokenize()
  EditorAssert.equal(tokens.length, ordinary.length)
  EditorAssert.equal(editor.trivia.length, 2)
  EditorAssert.equal(source.substring(editor.trivia[0].start, editor.trivia[0].end), "/* preserve\n * indentation */")
}

export function testExponentLiteralsAreFloatingPoint(): none {
  for source of ["1e10", "1E10", "1e-10", "1e+3", "6.02e23", "1_000e3", "2.5E-3"] {
    lexer := Lexer { source }
    tokens := lexer.tokenize()
    Assert.equal(tokens[0].kind, TokenType.DoubleLiteral)
    Assert.equal(tokens[1].kind, TokenType.EndOfFile)
    Assert.equal(lexer.diagnostics.length, 0)
  }
  floats := Lexer { source: "2.5e3f" }.tokenize()
  Assert.equal(floats[0].kind, TokenType.FloatLiteral)
  Assert.equal(tokenValue(floats[0], "2.5e3f"), "2.5e3")
  Assert.equal(tokenValue(Lexer { source: "1_000e3" }.tokenize()[0], "1_000e3"), "1000e3")
}

export function testExponentNeedsDigits(): none {
  // Without digits after it, `e` starts an identifier as before.
  assertTypes(types("1e"), [TokenType.IntLiteral, TokenType.EndOfFile])
  assertTypes(types("1e+x"), [TokenType.IntLiteral, TokenType.Plus, TokenType.Identifier, TokenType.EndOfFile])
  assertTypes(types("0x1e5"), [TokenType.IntLiteral, TokenType.EndOfFile])
}

export function testLongLiteralsRejectFractionsAndExponents(): none {
  for source of ["1e5L", "1.5L"] {
    lexer := Lexer { source }
    lexer.tokenize()
    Assert.equal(lexer.diagnostics.length, 1)
    Assert.equal(lexer.diagnostics[0].message, "Long literals must be whole numbers without a fraction or exponent")
  }
}

export function testLoneQuestionIsAPostfixToken(): none {
  assertTypes(types("a? ?? b?.c?[0]"), [
    TokenType.Identifier, TokenType.Question, TokenType.QuestionQuestion, TokenType.Identifier,
    TokenType.QuestionDot, TokenType.Identifier, TokenType.QuestionBracket, TokenType.IntLiteral,
    TokenType.RightBracket, TokenType.EndOfFile,
  ])
}

function saidAbout(source: string): string {
  lexer := Lexer { source }
  _ := lexer.tokenize()
  let text = ""
  for diagnostic of lexer.diagnostics { text += (if text == "" then "" else "; ") + "${diagnostic.line}:${diagnostic.column} ${diagnostic.message}" }
  return text
}

export function testNumbersThatAreNone(): none {
  for number of ["12abc", "0xZZ", "0x", "0b12", "0b", "1.5e", "42Lx", "1.5fx", "1e+"] {
    shown := if number == "1e+" then "1e" else number
    Assert.equal(saidAbout("x := ${number}"), "1:6 \"${shown}\" is not a number")
  }
  for number of ["0xFFL", "1..5", "1e5", "7f", "2.5f"] { Assert.equal(saidAbout(number), "", number) }
}

export function testCharacterLiterals(): none {
  Assert.equal(saidAbout("f('', 'a')"), "1:3 A character literal needs a character")
  Assert.equal(saidAbout("'ab' + 1"), "1:1 A character literal holds one character; write a string as \"...\"")
  Assert.equal(saidAbout("x := 'a\ny"), "1:6 Unterminated character literal")
  Assert.equal(saidAbout("'a' '\\n' 'é' '\\''"), "")
  Assert.equal(saidAbout("'\\"), "1:1 Unterminated character literal")
  Assert.equal(saidAbout("\"\\"), "1:1 Unterminated string literal")
}

export function testCharactersThatDoNotBelong(): none {
  Assert.equal(saidAbout("é := 1"), "1:1 Unexpected character: 'é'")
  Assert.equal(saidAbout("a \0"), "1:3 Unexpected character with code 0")
}

export function testALoneLessThanInATagIsText(): none {
  source := "x := <A>1 < 2 <"
  tokens := Lexer { source }.tokenize()
  Assert.equal(tokens[tokens.length - 2].kind, TokenType.TagText)
  Assert.equal(tokenValue(tokens[tokens.length - 2], source), "1 < 2 <")
}
