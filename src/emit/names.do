// C names for source declarations.
//
// The mapping never sends two declarations to one name, and depends only on
// the declaration itself, so adding a module can never rename another's.

readonly RESERVED: readonly Set<string> = [
  "auto", "break", "case", "char", "const", "continue", "default", "do", "double", "else", "enum", "extern", "float",
  "for", "goto", "if", "inline", "int", "long", "register", "restrict", "return", "short", "signed", "sizeof", "static",
  "struct", "switch", "typedef", "union", "unsigned", "void", "volatile", "while", "asm", "typeof",
  "bool", "true", "false", "offsetof", "NULL", "errno", "stdin", "stdout", "stderr", "assert", "main", "unix", "linux",
]

// '/' becomes "_0", ':' "_1", '.' "_3" and other characters "_x<code>_". A
// source '_' stays as it is unless that would read as one of those; then "_2".
export function globalName(key: string): string {
  let name = "i_"
  for index of 0..<key.length {
    c := key[index]
    if isAlphanumeric(c) { name += string(c) }
    else if c == '/' { name += "_0" }
    else if c == ':' { name += "_1" }
    else if c == '.' { name += "_3" }
    else if c == '_' { name += if underscoreIsPlain(key, index) then "_" else "_2" }
    else { name += "_x${int(c)}_" }
  }
  return name
}

// A function generated alongside a declaration, such as its allocator.
export function helperName(key: string, what: string): string => "${globalName(key)}_7${what}"

function underscoreIsPlain(key: string, index: int): bool {
  if index + 1 >= key.length { return false }
  next := key[index + 1]
  return isLetter(next) && next != 'x'
}

// Reserved words gain an underscore, and so does any name that already looks
// like a reserved word with underscores, which keeps the two apart.
export function fieldName(name: string): string {
  let end = name.length
  while end > 0 && name[end - 1] == '_' { end -= 1 }
  stem := name.substring(0, end)
  return if RESERVED.has(stem) || name.startsWith("_gap") then name + "_" else name
}

function isLetter(c: char): bool => (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
function isAlphanumeric(c: char): bool => isLetter(c) || (c >= '0' && c <= '9')
