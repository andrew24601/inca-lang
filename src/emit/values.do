// Maps checked types and declarations onto C storage.

import { ClassInfo, FunctionInfo, GlobalInfo, Program } from "../check/program"
import { Type } from "../check/types"
import {
  Declarations, EnumDeclaration, FieldDeclaration, FunctionDeclaration, GlobalDeclaration, TypeDeclaration, ValueType,
  optionalCarrier, reference, resultCarrier, runtimePointer, scalar, structValue,
} from "../facts/declarations"

// `none` for types that hold no value.
export function storage(type_: Type): ValueType | none => case type_.kind {
  .Unknown | .None | .Never -> none
  .Bool -> scalar("bool", 1)
  .Byte -> scalar("uint8_t", 1)
  .Int | .Enum -> scalar("int32_t", 4)
  .Long -> scalar("int64_t", 8)
  .Float -> scalar("float", 4)
  .Double -> scalar("double", 8)
  .Char -> scalar("uint32_t", 4)
  .String -> runtimePointer("inca_string")
  .Array -> runtimePointer("inca_array")
  .Range -> scalar("inca_range", 8)
  .Class -> reference(type_.key)
  .Struct -> structValue(type_.key)
  .Optional -> optionalStorage(storage(type_.args[0]))
  .Result -> resultCarrier(storage(type_.args[0]), storage(type_.args[1]))
  // A pattern binding stands for its payload.
  .Success | .Failure -> storage(type_.args[0])
}

// Pointers use NULL for none.
function optionalStorage(value: ValueType | none): ValueType | none {
  present := value else { return none }
  return if present.kind == .Runtime || present.kind == .Reference then present else optionalCarrier(present)
}

// Whether an absent value of this optional type is a null pointer.
export function isNullable(type_: Type): bool =>
  type_.kind == .Optional && (storage(type_)?.kind ?? .Scalar) != .Carrier

export function buildDeclarations(program: Program): Declarations {
  declarations := Declarations {}
  for key, class_ of program.classes { declarations.types.set(key, typeDeclaration(key, class_)) }
  for key, enum_ of program.enums {
    declarations.enums.set(key, EnumDeclaration { key, variants: enum_.declaration.variants.map((variant): string => variant.name) })
  }
  for key, function_ of program.functions { declarations.functions.set(key, functionDeclaration(function_)) }
  for module of program.modules {
    for _, entity of module.own {
      if global := entity as GlobalInfo {
        if type_ := global.type_ { if stored := storage(type_) { declarations.globals.set(global.key, GlobalDeclaration { key: global.key, type_: stored }) } }
      }
    }
  }
  return declarations
}

function typeDeclaration(key: string, class_: ClassInfo): TypeDeclaration {
  let fields: FieldDeclaration[] = []
  for field of class_.fields {
    if type_ := storage(field.type_) {
      fields.push(FieldDeclaration { name: field.name, type_, mutable: field.mutable, hasDefault: field.default_ != none })
    }
  }
  return TypeDeclaration { key, kind: if class_.type_.kind == .Struct then .Struct else .Class, fields }
}

function functionDeclaration(function_: FunctionInfo): FunctionDeclaration {
  let params: ValueType[] = []
  for param of function_.params { if type_ := storage(param.type_) { params.push(type_) } }
  let self: ValueType | none = none
  if owner := function_.owner && !function_.static_ { self = storage(owner.type_) }
  return FunctionDeclaration { key: function_.key, self, params, result: storage(function_.result), isolated_: function_.declaration.isolated_ }
}
