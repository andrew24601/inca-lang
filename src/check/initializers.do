// Module values may only be built from literals.
//
// They run before main(), in an order that import cycles can disturb. With no
// calls, and with scalar constants set at compile time, order cannot matter.

import { GlobalInfo, Program } from "./program"
import {
  ArrayValue, AsOptional, BinaryNode, CheckedDefault, CheckedModule, Construct, Convert, EnumValue, EnumValues, GlobalValue, JoinText,
  MakeResult, Node, NoneValue, ScalarLiteral, TextLiteral, UnaryNode, Recast, Widen, LambdaNode, MapValue,
} from "./tree"

export function checkInitializers(program: Program, modules: CheckedModule[]): none {
  constants: Set<string> := []
  defaults: Map<string, CheckedDefault[]> := {}
  for module of modules {
    for global of module.globals { if isCompileTime(global.value) { constants.add(global.key) } }
    for key, items of module.fieldDefaults { defaults.set(key, items) }
  }
  rules := Rules { constants, defaults, visiting: [] }
  for module of modules {
    for global of module.globals {
      if rules.literal(global.value) { continue }
      info := program.globals.get(global.key)!
      program.error(info.module, info.span, "A module value must be built from literals; do this work in main() or a function it calls")
    }
  }
}

// Values that C can place in the executable, so reading them is always safe.
export function isCompileTime(node: Node): bool => case node {
  _: ScalarLiteral | TextLiteral | EnumValue -> true
  _ -> false
}

class Rules {
  constants: Set<string>
  defaults: Map<string, CheckedDefault[]>
  visiting: string[]

  literal(node: Node): bool => case node {
    n: ScalarLiteral | TextLiteral | EnumValue | EnumValues | NoneValue -> true
    n: GlobalValue -> constants.has(n.key)
    n: UnaryNode -> literal(n.operand)
    n: BinaryNode -> literal(n.left) && literal(n.right)
    n: Convert -> literal(n.value)
    n: AsOptional -> literal(n.value)
    n: Recast -> literal(n.value)
    n: Widen -> literal(n.value)
    n: LambdaNode -> n.captures.length == 0 && n.this_ == none
    n: MapValue -> n.keys.every(=> literal(it)) && n.values.every(=> literal(it))
    n: JoinText -> n.parts.every(=> literal(it))
    n: ArrayValue -> n.elements.every(=> literal(it))
    n: MakeResult -> if value := n.value then literal(value) else true
    n: Construct -> n.fields.every(=> literal(it.value)) && defaultsAreLiteral(n)
    _ -> false
  }

  private defaultsAreLiteral(node: Construct): bool {
    key := node.type_.key
    // Endless default construction is not an ordering problem.
    if visiting.contains(key) { return true }
    visiting.push(key)
    result := (defaults.get(key) ?? noDefaults()).every((item): bool => node.fields.some(=> it.name == item.name) || literal(item.value))
    _ := visiting.pop()
    return result
  }
}

function noDefaults(): CheckedDefault[] => []
