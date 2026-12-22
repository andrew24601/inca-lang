// What the rest of the compiler knows about a program's declarations, reduced
// to what affects generated C. The checker will build this from source; tests
// build it by hand.
//
// A declaration's key is "<module path without extension>:<name>".

import { FieldRequest, LayoutOptions, LayoutStore, TypeKind } from "../layout/layout"

export enum ValueKind {
  // A C type of known size; `name` is its spelling.
  Scalar,
  // A pointer owned by the runtime library, such as a string.
  Runtime,
  // A pointer to a class instance; `name` is the class key.
  Reference,
  // A struct stored in place; `name` is the struct key.
  Struct,
}

export class ValueType {
  kind: ValueKind
  name: string
  size: int = 8
}

export function scalar(name: string, size: int): ValueType => ValueType { kind: .Scalar, name, size }
export function runtimePointer(name: string): ValueType => ValueType { kind: .Runtime, name }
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
  params: ValueType[] = []
  result: ValueType | none = none
  // Declared in source, never inferred.
  isolated_: bool = false
}

export class Declarations {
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
    let size = field.type_.size
    let align = size
    if field.type_.kind == .Struct {
      placeWithContents(field.type_.name, declarations, store, options, placed, path)
      inner := store.types.get(field.type_.name)!
      size = inner.capacity
      align = inner.align
    }
    requests.push(FieldRequest { name: field.name, size, align })
  }
  store.placeType(key, declaration.kind, requests, options)
  placed.add(key)
  _ := path.pop()
}
