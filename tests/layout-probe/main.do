// Writes random programs as C to check generated layouts with a real compiler.
//
// Each program goes through a random edit history. An owner file then fills
// every field through its complete view, and consumer files check the fields
// they know through sparse views. scripts/test-layouts.sh compiles and runs it.

import { mkdir, writeText } from "std/fs"
import {
  Declarations, FieldDeclaration, TypeDeclaration, ValueType,
  placeDeclarations, reference, runtimePointer, scalar, structValue,
} from "../../src/facts/declarations"
import { FieldFact, Facts } from "../../src/facts/facts"
import { LayoutOptions, LayoutStore } from "../../src/layout/layout"
import { emitHeader } from "../../src/emit/header"
import { fieldName, globalName } from "../../src/emit/names"

class Random {
  let seed: long
  below(limit: int): int {
    seed = (seed * 1103515245L + 12345L) % 2147483648L
    return int((seed \ 65536L) % long(limit))
  }
}

readonly STRUCTS = 3
readonly CLASSES = 2
readonly CONSUMERS = 3

class Program {
  prefix: string
  random: Random
  declarations: Declarations = Declarations {}
  let created: int = 0

  key(index: int): string => if index < STRUCTS then "${prefix}/data:Part${index}" else "${prefix}/data:Owner${index - STRUCTS}"

  // Structs may only embed lower-numbered structs, so containment is finite.
  newField(typeIndex: int): FieldDeclaration {
    created += 1
    choice := random.below(9)
    let type_ = scalar("int32_t", 4)
    if choice == 0 { type_ = scalar("bool", 1) }
    else if choice == 1 { type_ = scalar("uint8_t", 1) }
    else if choice == 2 { type_ = scalar("double", 8) }
    else if choice == 3 { type_ = scalar("float", 4) }
    else if choice == 4 { type_ = runtimePointer("inca_string") }
    else if choice == 5 { type_ = reference(key(STRUCTS)) }
    else if choice >= 6 && typeIndex > 0 {
      type_ = structValue(key(random.below(if typeIndex < STRUCTS then typeIndex else STRUCTS)))
    }
    // Some names need escaping in C.
    name := if created % 7 == 0 then "f${created}_" else "f${created}"
    return FieldDeclaration { name: if created == 3 then "default" else name, type_ }
  }

  edit(): none {
    index := random.below(STRUCTS + CLASSES)
    declaration := declarations.types.get(key(index))!
    if random.below(5) < 3 || declaration.fields.length == 0 {
      declaration.fields.push(newField(index))
    } else {
      victim := declaration.fields[random.below(declaration.fields.length)].name
      declaration.fields = declaration.fields.filter(=> it.name != victim)
    }
  }
}

function byteFor(field: FieldFact): int => (field.slot.offset * 7 + field.slot.size) % 199 + 1

// Embedded structs are checked as raw bytes here. Their own fields are covered
// where the struct is an object in its own right.
function verb(action: string, field: FieldFact): string {
  target := "&p->${fieldName(field.name)}"
  size := "sizeof p->${fieldName(field.name)}"
  return if action == "fill" then "  memset(${target}, ${byteFor(field)}, ${size});\n" else "  if (!all_bytes(${target}, ${byteFor(field)}, ${size})) return ${field.slot.offset + 1};\n"
}

readonly HELPER = `__attribute__((unused)) static int all_bytes(const void *p, int value, size_t size) {
  const unsigned char *bytes = p;
  for (size_t i = 0; i < size; i++) if (bytes[i] != value) return 0;
  return 1;
}
`

function main(arguments: string[]): int {
  if arguments.length != 1 { println("usage: layout-probe <output directory>"); return 2 }
  directory := arguments[0]
  mkdir(directory) else error { println("cannot create ${directory}: ${error.name}"); return 1 }
  let driver = "#include <stdio.h>\n"
  let body = ""
  for number of 0..<24 {
    program := Program { prefix: "p${number}", random: Random { seed: long(number * 7919 + 17) } }
    options := LayoutOptions { spareRoom: number % 2 == 0, keepRemoved: number % 3 == 0 }
    store := LayoutStore {}
    for index of 0..<STRUCTS + CLASSES {
      program.declarations.types.set(program.key(index), TypeDeclaration { key: program.key(index), kind: if index < STRUCTS then .Struct else .Class })
    }
    for _ of 0..<40 {
      program.edit()
      placeDeclarations(program.declarations, store, options)
      store.generation += 1
    }

    // Owner: complete views, storage, and a filler per type.
    owner := Facts { declarations: program.declarations, store }
    let source = "#include \"${program.prefix}_owner.h\"\n#include <string.h>\n"
    for index of 0..<STRUCTS + CLASSES {
      key := program.key(index)
      owner.whole(key)
      name := globalName(key)
      // Two elements, so that consumers also exercise the array stride.
      source += "static ${name} store_${index}[2];\nvoid *${program.prefix}_get_${index}(void) {\n  for (int i = 0; i < 2; i++) {\n    ${name} *p = &store_${index}[i];\n    (void)p;\n"
      for field of owner.views.get(key)!.fields { source += "  " + verb("fill", field) }
      source += "  }\n  return store_${index};\n}\n"
    }
    writeText("${directory}/${program.prefix}_owner.h", emitHeader(owner))!
    writeText("${directory}/${program.prefix}_owner.c", source)!

    for consumer of 0..<CONSUMERS {
      facts := Facts { declarations: program.declarations, store }
      let checks = ""
      for index of 0..<STRUCTS + CLASSES {
        key := program.key(index)
        name := globalName(key)
        isStruct := index < STRUCTS
        facts.mention(key)
        // Only structs may be sized by a consumer.
        if isStruct && consumer != 1 { facts.size(key) }
        chosen := program.declarations.types.get(key)!.fields.filter(=> program.random.below(3) == 0)
        for item of chosen { _ := facts.field(key, item.name) }
        function_ := "${program.prefix}_check_${consumer}_${index}"
        checks += "int ${function_}(void *address) {\n  ${name} *p = address;\n  (void)p;\n"
        for item of chosen { checks += verb("check", facts.field(key, item.name)!) }
        if isStruct && consumer != 1 {
          checks += "  p = (${name} *)address + 1;\n"
          for item of chosen { checks += verb("check", facts.field(key, item.name)!) }
          // A copy through a sparse view must carry the fields it cannot see.
          checks += "  ${name} copy = *p;\n  if (memcmp(&copy, p, sizeof copy) != 0) return 9999;\n"
        }
        checks += "  return 0;\n}\n"
        driver += "void *${program.prefix}_get_${index}(void);\nint ${function_}(void *);\n"
        body += "  if ((r = ${function_}(${program.prefix}_get_${index}())) != 0) { printf(\"${function_}: failed at %d\\n\", r - 1); failures++; }\n  checks++;\n"
      }
      stem := "${program.prefix}_consumer${consumer}"
      writeText("${directory}/${stem}.h", emitHeader(facts))!
      writeText("${directory}/${stem}.c", "#include \"${stem}.h\"\n#include <string.h>\n${HELPER}${checks}")!
    }
  }
  driver += "int main(void) {\n  int r, failures = 0, checks = 0;\n${body}  printf(\"%d views checked, %d failed\\n\", checks, failures);\n  return failures != 0;\n}\n"
  writeText("${directory}/main.c", driver)!
  return 0
}
