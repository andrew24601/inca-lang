// The only way for a module to learn about declarations.
//
// Each query records its answer, so after a module is compiled `recorded` is
// its complete dependency list. The header emitter works from the same record.
// See spec/incremental-model.md.

import { LayoutStore, Slot } from "../layout/layout"
import { Declarations, FunctionDeclaration, GlobalDeclaration, ValueType } from "./declarations"

export class FieldFact {
  name: string
  type_: ValueType
  slot: Slot
  mutable: bool
}

// The part of one class or struct that a module has asked about.
export class TypeView {
  key: string
  fields: FieldFact[] = []
  // Set once the module depends on the size as well as on fields.
  let sized: bool = false
}

export class VariantFact {
  enumKey: string
  name: string
  value: int
}

export class Facts {
  declarations: Declarations
  store: LayoutStore
  // Fact name to answer. Two builds with equal records need no recompile.
  recorded: Map<string, string> = {}
  views: Map<string, TypeView> = {}
  variantFacts: VariantFact[] = []
  functionFacts: FunctionDeclaration[] = []
  // Types used only by name, such as a local pointer. Needs no fact: the name
  // can change only when this module's own source does.
  named: Set<string> = []
  carriers: Map<string, ValueType> = {}
  globalFacts: Map<string, GlobalDeclaration> = {}
  helpers: Set<string> = []
  pointedCarriers: Set<string> = []

  mention(typeKey: string): none { named.add(typeKey) }

  field(typeKey: string, name: string): FieldFact | none {
    fact := "field ${typeKey}.${name}"
    declaration := declarations.types.get(typeKey) else { return missing(fact) }
    field := declaration.fields.find(=> it.name == name) else { return missing(fact) }
    slot := store.types.get(typeKey)!.live(name)!
    recorded.set(fact, "offset ${slot.offset} slot ${slot.id} mutable ${field.mutable} ${describe(field.type_)}")
    view := viewOf(typeKey)
    if seen := view.fields.find(=> it.name == name) { return seen }
    result := FieldFact { name, type_: field.type_, slot, mutable: field.mutable }
    view.fields.push(result)
    use(field.type_)
    return result
  }

  // Holding a value of this type. Anything stored in place needs its size.
  use(type_: ValueType): none {
    case type_.kind {
      .Scalar | .Runtime | .Any -> { }
      .Reference -> { mention(type_.name) }
      .Struct -> { size(type_.name) }
      .Carrier -> {
        if carriers.has(type_.name) { return }
        carriers.set(type_.name, type_)
        if part := type_.value { use(part) }
        if part := type_.error { use(part) }
      }
    }
  }

  global(key: string): none {
    declaration := declarations.globals.get(key) else { recorded.set("global ${key}", "missing"); return }
    recorded.set("global ${key}", describe(declaration.type_))
    use(declaration.type_)
    globalFacts.set(key, declaration)
  }

  // A function the owner of a declaration always generates. Its prototype
  // follows from the declaration's kind, so it needs no fact of its own.
  helper(prototype: string): none { helpers.add(prototype) }

  // Storing, copying or indexing a struct by value; allocating a class.
  size(typeKey: string): none {
    layout := store.types.get(typeKey) else { return missingSize("size ${typeKey}") }
    recorded.set("size ${typeKey}", "${layout.capacity} align ${layout.align}")
    viewOf(typeKey).sized = true
  }

  // Everything, for the module that declares the type.
  whole(typeKey: string): none {
    declaration := declarations.types.get(typeKey) else { return missingSize("size ${typeKey}") }
    size(typeKey)
    for item of declaration.fields { _ := field(typeKey, item.name) }
  }

  // Whether a struct can be copied and dropped as plain bytes.
  trivial(typeKey: string): bool {
    answer := isTrivial(typeKey)
    recorded.set("trivial ${typeKey}", "${answer}")
    return answer
  }

  required(typeKey: string): string[] {
    let names: string[] = []
    if declaration := declarations.types.get(typeKey) {
      for item of declaration.fields { if !item.hasDefault { names.push(item.name) } }
    }
    recorded.set("required ${typeKey}", sortedList(names))
    return names
  }

  variant(enumKey: string, name: string): int | none {
    fact := "variant ${enumKey}.${name}"
    slot := store.enums.get(enumKey)?.live(name) else {
      recorded.set(fact, "missing")
      return none
    }
    if !recorded.has(fact) { variantFacts.push(VariantFact { enumKey, name, value: slot.value }) }
    recorded.set(fact, "${slot.value}")
    return slot.value
  }

  // Only for an exhaustive `case`: any change to the set is a change here.
  variants(enumKey: string): string[] {
    names: string[] := declarations.enums.get(enumKey)?.variants ?? []
    recorded.set("variants ${enumKey}", sortedList(names))
    return names
  }

  implementors(interfaceKey: string): string[] {
    names: string[] := declarations.implementors.get(interfaceKey) ?? []
    recorded.set("implementors ${interfaceKey}", sortedList(names))
    return names
  }

  function_(key: string): FunctionDeclaration | none {
    fact := "function ${key}"
    declaration := declarations.functions.get(key) else {
      recorded.set(fact, "missing")
      return none
    }
    if !recorded.has(fact) {
      functionFacts.push(declaration)
      if self := declaration.self { useInSignature(self) }
      for param of declaration.params { useInSignature(param) }
      if result := declaration.result { useInSignature(result) }
    }
    let signature = if declaration.isolated_ then "isolated (" else "("
    for param of declaration.params { signature += "${describe(param)}, " }
    result := declaration.result
    signature += ") " + (if result == none then "none" else describe(result!))
    recorded.set(fact, signature)
    return declaration
  }

  // Repeats a question by the name it was recorded under.
  ask(fact: string): string {
    space := fact.indexOf(" ")
    subject := fact.substring(space + 1)
    let dot = subject.length - 1
    while dot > 0 && subject[dot] != '.' { dot -= 1 }
    case fact.substring(0, space) {
      "field" -> { _ := field(subject.substring(0, dot), subject.substring(dot + 1)) }
      "variant" -> { _ := variant(subject.substring(0, dot), subject.substring(dot + 1)) }
      "global" -> { global(subject) }
      "size" -> { size(subject) }
      "trivial" -> { _ := trivial(subject) }
      "required" -> { _ := required(subject) }
      "variants" -> { _ := variants(subject) }
      "implementors" -> { _ := implementors(subject) }
      "function" -> { _ := function_(subject) }
      _ -> { panic("unknown fact ${fact}") }
    }
    return recorded.get(fact)!
  }

  // The record as text, independent of the order questions were asked in.
  record(): string {
    keys := recorded.keys()
    keys.sort((a, b) => if a < b then -1 else if a > b then 1 else 0)
    let text = ""
    for key of keys { text += "${key} = ${recorded.get(key)!}\n" }
    return text
  }

  // Types passed by pointer need only be declared.
  private useInSignature(type_: ValueType): none {
    if !type_.holdsStruct() { use(type_) }
    else if type_.kind == .Struct { mention(type_.name) }
    else { pointedCarriers.add(type_.name) }
  }

  private missing(fact: string): FieldFact | none {
    recorded.set(fact, "missing")
    return none
  }

  private missingSize(fact: string): none { recorded.set(fact, "missing") }

  private viewOf(typeKey: string): TypeView {
    if view := views.get(typeKey) { return view }
    view := TypeView { key: typeKey }
    views.set(typeKey, view)
    return view
  }

  // Reads declarations without recording: the answer covers nested structs, so
  // the single "trivial" fact is enough.
  private isTrivial(typeKey: string): bool {
    declaration := declarations.types.get(typeKey) else { return false }
    return declaration.fields.every(=> isPlain(it.type_))
  }

  private isPlain(type_: ValueType): bool => case type_.kind {
    .Scalar -> true
    .Struct -> isTrivial(type_.name)
    .Runtime | .Reference | .Any -> false
    .Carrier -> isPlainPart(type_.value) && isPlainPart(type_.error)
  }

  private isPlainPart(part: ValueType | none): bool {
    if type_ := part { return isPlain(type_) }
    return true
  }
}

function describe(type_: ValueType): string => "${type_.kind.name} ${type_.name}"

function sortedList(names: string[]): string {
  ordered := names.slice(0, names.length)
  ordered.sort((a, b) => if a < b then -1 else if a > b then 1 else 0)
  let text = ""
  for name of ordered { text += name + " " }
  return text
}
