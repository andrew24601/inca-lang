// A library in WebAssembly, whose exported functions JavaScript calls.
//
// Arguments and results cross as JSON. The code for that is Inca, added after
// the end of the entry file, where every type that a function mentions has a
// name. Each function has one line there, so that what is wrong with the line
// can be reported at the function instead.

import { Block, ExportList, FunctionDeclaration, NamedType, SourceSpan, Statement, TypeAnnotation } from "../syntax/ast"
import { Diagnostic, SemanticLocation, SemanticSpan } from "../syntax/semantic"
import { Parser } from "../syntax/parser"

export class LibraryParameter { name: string; optional_: bool }

export class LibraryFunction {
  // Whether it can get to a host function that JavaScript finishes later. Then
  // it returns a promise there.
  let waits: bool = false
  // What JavaScript calls it.
  name: string
  parameters: LibraryParameter[]
  span: SourceSpan
}

export class Library {
  // The whole entry file with the additions.
  text: string
  functions: LibraryFunction[]
  // The line of the file on which the first function's additions are.
  firstLine: int
}

// `none` for a program, which has a main() that takes the place of all this.
export function libraryOf(source: string): Library | none {
  parser := Parser { source }
  statements := parser.parseWithRecovery().statements
  if declared(statements, "main") != none { return none }
  let functions: LibraryFunction[] = []
  let lines = ""
  add := (function_: FunctionDeclaration, name: string): none => {
    if function_.native_ { return }
    functions.push(LibraryFunction {
      name, span: function_.span, parameters: function_.params.map((param): LibraryParameter => LibraryParameter { name: param.name, optional_: param.defaultValue != none }),
    })
    lines += caller(source, function_, name) + "\n"
  }
  for statement of statements {
    case statement {
      function_: FunctionDeclaration -> { if function_.exported { add(function_, function_.name) } }
      list: ExportList -> {
        if list.source != none { continue }
        for specifier of list.specifiers { if function_ := declared(statements, specifier.name) { add(function_, specifier.alias ?? specifier.name) } }
      }
      _ -> { }
    }
  }
  // A program was probably meant, and the checker says what it needs.
  if functions.length == 0 && parser.issues.length == 0 { return none }
  let firstLine = 5
  for index of 0..<source.length { if source[index] == '\n' { firstLine += 1 } }
  text := source + "\nimport { parseJsonValue as inca_parse, formatJsonValue as inca_format } from \"std/json\"\n" +
    "class Inca_failure { panic: string }\nfunction main(): none { }\n" + lines
  return Library { text, functions, firstLine }
}

function declared(statements: Statement[], name: string): FunctionDeclaration | none {
  for statement of statements {
    if function_ := statement as FunctionDeclaration { if function_.name == name { return function_ } }
  }
  return none
}

export function callerName(name: string): string => "inca_call_" + name

// The classes that stand for the arguments and results, and the function that
// takes and returns their JSON.
function caller(source: string, function_: FunctionDeclaration, name: string): string {
  let fields = ""
  let arguments = ""
  for param of function_.params {
    fields += "${slice(source, param.span)}; "
    arguments += "${if arguments == "" then "" else ", "}inca_given.${param.name}"
  }
  call := "${function_.name}(${arguments})"
  let classes = "class Inca_given_${name} { ${fields}} "
  let ending = "${call}; return \"{}\""
  if type_ := function_.returnType {
    if named := type_ as NamedType && named.name == "Result" && named.typeArgs.length == 2 {
      classes += "class Inca_error_${name} { error: ${typeText(source, named.typeArgs[1])} } "
      let success = "_: Success -> \"{}\""
      if !isNone(named.typeArgs[0]) {
        classes += "class Inca_value_${name} { value: ${typeText(source, named.typeArgs[0])} } "
        success = "s: Success -> inca_format(Inca_value_${name} { value: s.value }.toSerialObject())"
      }
      ending = "return case ${call} { ${success}, f: Failure -> inca_format(Inca_error_${name} { error: f.error }.toSerialObject()) }"
    } else if !isNone(type_) {
      classes += "class Inca_value_${name} { value: ${typeText(source, type_)} } "
      ending = "return inca_format(Inca_value_${name} { value: ${call} }.toSerialObject())"
    }
  }
  refuse := "else inca_problem { return inca_format(Inca_failure { panic: inca_problem }.toSerialObject()) }"
  given := if fields == "" then "" else "inca_json := inca_parse(inca_text) ${refuse}; inca_given := Inca_given_${name}.fromSerialValue(inca_json) ${refuse}; "
  return "${classes}function ${callerName(name)}(inca_text: string): string { ${given}${ending} }"
}

function isNone(type_: TypeAnnotation): bool {
  named := type_ as NamedType else { return false }
  return named.name == "none" || named.name == "void"
}

function spanOf(type_: TypeAnnotation): SourceSpan => type_.span
function typeText(source: string, type_: TypeAnnotation): string => slice(source, spanOf(type_))

// On one line, and without comments that would hide what follows.
function slice(source: string, span: SourceSpan): string {
  let text = ""
  let quote = ' '
  let index = span.start.offset
  while index < span.end.offset {
    letter := source[index]
    if quote != ' ' {
      if letter == '\\' { text += source.substring(index, index + 1); index += 1 }
      else if letter == quote { quote = ' ' }
    } else if letter == '"' || letter == '\'' || letter == '`' { quote = letter }
    else if letter == '/' && index + 1 < span.end.offset && source[index + 1] == '/' {
      while index < span.end.offset && source[index] != '\n' { index += 1 }
      text += " "
      continue
    }
    text += if letter == '\n' && quote == ' ' then " " else source.substring(index, index + 1)
    index += 1
  }
  return text
}

// Diagnostics as a person should see them, who does not know of the additions.
export function explained(library: Library, file: string, diagnostics: Diagnostic[]): Diagnostic[] {
  let own: Diagnostic[] = []
  let added: Diagnostic[] = []
  // The generic functions behind JSON, for a class with a field that has none.
  let behind: Diagnostic[] = []
  for item of diagnostics {
    if item.module.endsWith("std/prelude.inca") { behind.push(item); continue }
    if item.module != file || item.span.start.line < library.firstLine - 3 { own.push(item); continue }
    index := item.span.start.line - library.firstLine
    // Of an unfinished last line, for example.
    if index < 0 || index >= library.functions.length { continue }
    function_ := library.functions[index]
    marker := "cannot be: "
    at := item.message.indexOf(marker)
    reason := if at >= 0 then item.message.substring(at + marker.length) else item.message
    message := "\"${function_.name}\" cannot be called from JavaScript: ${reason}"
    if added.some((other): bool => other.message == message) { continue }
    start := SemanticLocation { line: function_.span.start.line, column: function_.span.start.column, offset: function_.span.start.offset }
    added.push(Diagnostic { severity: item.severity, message, module: file, span: SemanticSpan { start, end: start } })
  }
  // The additions repeat what is already wrong with the function itself.
  if own.length > 0 { return own }
  return if added.length > 0 then added else behind
}

// Whether a C header declares a function with INCA_HOST_ASYNC.
export function declaresWaiting(header: string, name: string): bool {
  parts := header.split("INCA_HOST_ASYNC(")
  for index of 1..<parts.length {
    declaration := parts[index].split(";")[0]
    let at = declaration.indexOf(name)
    while at >= 0 {
      let end = at + name.length
      while end < declaration.length && declaration[end] == ' ' { end += 1 }
      if end < declaration.length && declaration[end] == '(' && at > 0 && " *\n\t".contains(declaration.substring(at - 1, at)) { return true }
      rest := declaration.substring(at + 1).indexOf(name)
      at = if rest < 0 then -1 else at + 1 + rest
    }
  }
  return false
}

// What library.js needs to know of the functions.
export function describeFunctions(library: Library): string {
  let text = ""
  for function_ of library.functions {
    let parameters = ""
    for parameter of function_.parameters { parameters += "${if parameters == "" then "" else ", "}[\"${parameter.name}\", ${parameter.optional_}]" }
    text += "${if text == "" then "" else ", "}${function_.name}: { waits: ${function_.waits}, parameters: [${parameters}] }"
  }
  return "{ ${text} }"
}
