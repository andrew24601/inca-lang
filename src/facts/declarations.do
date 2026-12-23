// What the rest of the compiler knows about a program's declarations, reduced
// to what affects generated C. The checker will build this from source; tests
// build it by hand.
//
// A declaration's key is "<module path without extension>:<name>".

import { globalName } from "../emit/names"
import { FieldRequest, LayoutOptions, LayoutStore, TypeKind, alignUp } from "../layout/layout"

export enum ValueKind {
  // A C type of known size; `name` is its spelling.
  Scalar,
  // A pointer owned by the runtime library, such as a string.
  Runtime,
  // A pointer to a class instance; `name` is the class key.
  Reference,
  // A struct stored in place; `name` is the struct key.
  Struct,
  // `inca_any`: a mixed union, which knows what it holds.
  Any,
  // A generated tagged struct for an optional or a Result; `name` is its C
  // name, which spells out its contents. Every module defines the ones it uses.
  Carrier,
}

export class ValueType {
  kind: ValueKind
  name: string
  // Not of pointers, whose size the layout store knows.
  size: int = 8
  // A pointer that may be NULL, or a carrier for `T | none`.
  optional_: bool = false
  // Carriers only. A missing part holds no value, as in Result<none, E>.
  value: ValueType | none = none
  error: ValueType | none = none

  // Whether the C type depends on the layout of some user struct. Those are
  // passed by pointer, because modules can hold different views of them.
  holdsStruct(): bool {
    if kind == .Struct { return true }
    if part := value && part.holdsStruct() { return true }
    if part := error && part.holdsStruct() { return true }
    return false
  }
}

// The brackets "_4", "_5" and "_6" never occur in other generated names, so
// different contents always give different names.
export function optionalCarrier(value: ValueType): ValueType =>
  ValueType { kind: .Carrier, name: "inca_optional_4${carrierPart(value)}_6", size: 0, optional_: true, value }

export function resultCarrier(value: ValueType | none, error: ValueType | none): ValueType =>
  ValueType { kind: .Carrier, name: "inca_result_4${carrierPart(value)}_5${carrierPart(error)}_6", size: 0, value, error }

function carrierPart(type_: ValueType | none): string {
  if part := type_ { return if part.kind == .Reference || part.kind == .Struct then globalName(part.name) else part.name }
  return "none"
}

export function scalar(name: string, size: int): ValueType => ValueType { kind: .Scalar, name, size }
export function runtimePointer(name: string): ValueType => ValueType { kind: .Runtime, name }
export function anyValue(): ValueType => ValueType { kind: .Any, name: "inca_any", size: 16 }
export function reference(key: string): ValueType => ValueType { kind: .Reference, name: key }
export function structValue(key: string): ValueType => ValueType { kind: .Struct, name: key, size: 0 }

export class FieldDeclaration {
  name: string
  type_: ValueType
  mutable: bool = false
  hasDefault: bool = false
}

export class TypeDeclaration {
  key: string
  kind: TypeKind
  let fields: FieldDeclaration[] = []
}

export class EnumDeclaration {
  key: string
  let variants: string[] = []
}

export class FunctionDeclaration {
  key: string
  // The receiver of a method, passed first and always by pointer.
  self: ValueType | none = none
  params: ValueType[] = []
  result: ValueType | none = none
}

export class GlobalDeclaration {
  key: string
  type_: ValueType
}

export class Declarations {
  globals: Map<string, GlobalDeclaration> = {}
  types: Map<string, TypeDeclaration> = {}
  enums: Map<string, EnumDeclaration> = {}
  functions: Map<string, FunctionDeclaration> = {}
  implementors: Map<string, string[]> = {}
}

// Places every declaration. Structs go before the types that contain them,
// because a container needs the final size of what it embeds.
export function placeDeclarations(declarations: Declarations, store: LayoutStore, options: LayoutOptions): none {
  let typeKeys: Set<string> = []
  let enumKeys: Set<string> = []
  let placed: Set<string> = []
  for key, _ of declarations.types { typeKeys.add(key) }
  for key, _ of declarations.enums { enumKeys.add(key) }
  store.retainOnly(typeKeys, enumKeys)
  for key, _ of declarations.types { placeWithContents(key, declarations, store, options, placed, []) }
  for key, declaration of declarations.enums { store.placeEnum(key, declaration.variants, options) }
}

function placeWithContents(
  key: string, declarations: Declarations, store: LayoutStore, options: LayoutOptions,
  placed: Set<string>, path: string[],
): none {
  if placed.has(key) { return }
  // The checker reports this to the user before layout starts.
  if path.contains(key) { panic("struct ${key} contains itself") }
  declaration := declarations.types.get(key) else { panic("unknown type ${key}") }
  path.push(key)
  let requests: FieldRequest[] = []
  for field of declaration.fields {
    placeStructsIn(field.type_, declarations, store, options, placed, path)
    space := spaceFor(field.type_, store)
    requests.push(FieldRequest { name: field.name, size: space.size, align: space.align })
  }
  store.placeType(key, declaration.kind, requests, options)
  placed.add(key)
  _ := path.pop()
}

function placeStructsIn(
  type_: ValueType, declarations: Declarations, store: LayoutStore, options: LayoutOptions, placed: Set<string>, path: string[],
): none {
  if type_.kind == .Struct { placeWithContents(type_.name, declarations, store, options, placed, path) }
  if part := type_.value { placeStructsIn(part, declarations, store, options, placed, path) }
  if part := type_.error { placeStructsIn(part, declarations, store, options, placed, path) }
}

export class Space { size: int; align: int }

// Follows C's rules for the carrier struct the header emitter writes: a bool,
// then the value, or a union of the value and the error.
export function spaceFor(type_: ValueType, store: LayoutStore): Space {
  if type_.kind == .Struct {
    layout := store.types.get(type_.name)!
    return Space { size: layout.capacity, align: layout.align }
  }
  if type_.kind == .Runtime || type_.kind == .Reference { return Space { size: store.pointerSize, align: store.pointerSize } }
  if type_.kind != .Carrier { return Space { size: type_.size, align: if type_.size > 8 then 8 else type_.size } }
  let size = 0
  let align = 1
  for item of [type_.value, type_.error] {
    if part := item {
      space := spaceFor(part, store)
      if space.size > size { size = space.size }
      if space.align > align { align = space.align }
    }
  }
  if size == 0 { return Space { size: 1, align: 1 } }
  return Space { size: align + alignUp(size, align), align }
}
