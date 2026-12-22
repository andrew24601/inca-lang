// Text form of the layout store: one declaration or slot per line, sorted by
// key so that the file is easy to read and compare.

import { parseInt } from "std/parse"
import { EnumLayout, LayoutStore, Slot, TypeKind, TypeLayout, VariantSlot, layoutProblem } from "./layout"

readonly HEADER = "inca-layout 1"

export function renderLayoutStore(store: LayoutStore): string {
  let lines: string[] = [HEADER, "generation ${store.generation}"]
  typeKeys := store.types.keys()
  typeKeys.sort((a, b) => compareText(a, b))
  for key of typeKeys {
    layout := store.types.get(key)!
    kind := if layout.kind == .Class then "class" else "struct"
    // Keys contain paths, which may have spaces, so a key always comes last.
    lines.push("${kind} ${layout.align} ${layout.capacity} ${key}")
    for slot of layout.slots {
      lines.push("  ${slot.id} ${slot.name} ${slot.offset} ${slot.size} ${slot.align} ${slot.removedAt}")
    }
  }
  enumKeys := store.enums.keys()
  enumKeys.sort((a, b) => compareText(a, b))
  for key of enumKeys {
    lines.push("enum ${key}")
    for variant of store.enums.get(key)!.variants {
      lines.push("  ${variant.value} ${variant.name} ${variant.removedAt}")
    }
  }
  let text = ""
  for line of lines { text += line + "\n" }
  return text
}

export function parseLayoutStore(text: string): Result<LayoutStore, string> {
  lines := text.split("\n")
  if lines[0] != HEADER { return Failure("unknown layout file version") }
  store := LayoutStore {}
  let type_: TypeLayout | none = none
  let enum_: EnumLayout | none = none
  for index of 1..<lines.length {
    line := lines[index]
    if line == "" { continue }
    bad := "layout file line ${index + 1}: ${line}"
    if line.startsWith("  ") {
      parts := line.substring(2).split(" ")
      if layout := type_ {
        if parts.length != 6 { return Failure(bad) }
        numbers := parseNumbers([parts[0], parts[2], parts[3], parts[4], parts[5]]) else { return Failure(bad) }
        layout.slots.push(Slot { id: numbers[0], name: parts[1], offset: numbers[1], size: numbers[2], align: numbers[3], removedAt: numbers[4] })
      } else if layout := enum_ {
        if parts.length != 3 { return Failure(bad) }
        numbers := parseNumbers([parts[0], parts[2]]) else { return Failure(bad) }
        layout.variants.push(VariantSlot { value: numbers[0], name: parts[1], removedAt: numbers[1] })
      } else {
        return Failure(bad)
      }
      continue
    }
    type_ = none
    enum_ = none
    parts := line.split(" ")
    if parts[0] == "generation" && parts.length == 2 {
      numbers := parseNumbers([parts[1]]) else { return Failure(bad) }
      store.generation = numbers[0]
    } else if parts[0] == "enum" && parts.length >= 2 {
      layout := EnumLayout { key: line.substring(5) }
      store.enums.set(layout.key, layout)
      enum_ = layout
    } else if (parts[0] == "class" || parts[0] == "struct") && parts.length >= 4 {
      numbers := parseNumbers([parts[1], parts[2]]) else { return Failure(bad) }
      kind: TypeKind := if parts[0] == "class" then .Class else .Struct
      keyStart := parts[0].length + parts[1].length + parts[2].length + 3
      layout := TypeLayout { key: line.substring(keyStart), kind, align: numbers[0], capacity: numbers[1] }
      store.types.set(layout.key, layout)
      type_ = layout
    } else {
      return Failure(bad)
    }
  }
  // A damaged file must never produce overlapping fields.
  for _, layout of store.types {
    if problem := layoutProblem(layout) { return Failure(problem) }
  }
  for key, layout of store.enums {
    for variant of layout.variants {
      if layout.variants.filter(=> it.value == variant.value).length > 1 { return Failure("${key}: enum value ${variant.value} is used twice") }
    }
  }
  return Success(store)
}

function parseNumbers(texts: string[]): int[] | none {
  let numbers: int[] = []
  for text of texts {
    number := parseInt(text) else { return none }
    if number < 0 { return none }
    numbers.push(number)
  }
  return numbers
}

export function compareText(a: string, b: string): int => if a < b then -1 else if a > b then 1 else 0
