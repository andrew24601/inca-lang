import { Assert } from "std/assert"
import {
  Declarations, EnumDeclaration, FieldDeclaration, FunctionDeclaration, TypeDeclaration, ValueType,
  placeDeclarations, reference, runtimePointer, scalar, structValue,
} from "../facts/declarations"
import { Facts } from "../facts/facts"
import { LayoutOptions, LayoutStore } from "../layout/layout"
import { emitHeader } from "./header"
import { fieldName, globalName } from "./names"

function field(name: string, type_: ValueType, hasDefault: bool = false): FieldDeclaration => FieldDeclaration { name, type_, hasDefault }

class World {
  declarations: Declarations = Declarations {}
  store: LayoutStore = LayoutStore {}

  // Lays out the current declarations and returns fresh, empty facts.
  facts(): Facts {
    placeDeclarations(declarations, store, LayoutOptions {})
    return Facts { declarations, store }
  }
}

function sampleWorld(): World {
  world := World {}
  d := world.declarations
  d.types.set("app/state:Cell", TypeDeclaration { key: "app/state:Cell", kind: .Struct, fields: [
    field("row", scalar("int32_t", 4)), field("column", scalar("int32_t", 4)),
  ] })
  d.types.set("app/state:Combat", TypeDeclaration { key: "app/state:Combat", kind: .Class, fields: [field("round", scalar("int32_t", 4))] })
  d.types.set("app/state:Runtime", TypeDeclaration { key: "app/state:Runtime", kind: .Class, fields: [
    field("title", runtimePointer("inca_string")), field("cursor", structValue("app/state:Cell")),
    field("combat", reference("app/state:Combat")), field("dirty", scalar("bool", 1), true),
  ] })
  d.enums.set("app/rules:Kind", EnumDeclaration { key: "app/rules:Kind", variants: ["Attack", "Move"] })
  d.functions.set("app/rules:step", FunctionDeclaration { key: "app/rules:step",
    params: [reference("app/state:Runtime"), structValue("app/state:Cell"), scalar("int32_t", 4)], result: structValue("app/state:Cell") })
  return world
}

// What a small consumer asks for: one pointer field, one variant, one call.
function consume(facts: Facts): string {
  Assert.isTrue(facts.field("app/state:Runtime", "combat") != none)
  Assert.isTrue(facts.variant("app/rules:Kind", "Move") != none)
  Assert.isTrue(facts.function_("app/rules:step") != none)
  return emitHeader(facts)
}

export function testHeaderHoldsOnlyWhatWasUsed(): none {
  Assert.equal(consume(sampleWorld().facts()), `#pragma once
#include "inca.h"

typedef struct i_app_0state_1Cell i_app_0state_1Cell;
typedef struct i_app_0state_1Combat i_app_0state_1Combat;
typedef struct i_app_0state_1Runtime i_app_0state_1Runtime;

enum { i_app_0rules_1Kind_3Move = 1 };

struct i_app_0state_1Runtime {
  char _gap0[40];
  i_app_0state_1Combat *combat;
};
_Static_assert(offsetof(i_app_0state_1Runtime, combat) == 40 && sizeof(((i_app_0state_1Runtime *)0)->combat) == 8, "layout of i_app_0state_1Runtime.combat");

void i_app_0rules_1step(i_app_0state_1Cell *out, i_app_0state_1Runtime *, const i_app_0state_1Cell *, int32_t);
`)
}

export function testUnrelatedEditsLeaveConsumerUntouched(): none {
  world := sampleWorld()
  first := world.facts()
  before := consume(first)
  ownerFacts := world.facts()
  ownerFacts.whole("app/state:Runtime")
  owner := emitHeader(ownerFacts)

  runtime := world.declarations.types.get("app/state:Runtime")!
  runtime.fields = runtime.fields.filter(=> it.name != "title")
  runtime.fields.push(field("score", scalar("int64_t", 8), true))
  runtime.fields.push(field("history", reference("app/state:Combat"), true))
  kind := world.declarations.enums.get("app/rules:Kind")!
  kind.variants = ["Defend", "Attack", "Move"]
  second := world.facts()
  Assert.equal(consume(second), before)
  Assert.equal(second.record(), first.record())

  changed := world.facts()
  changed.whole("app/state:Runtime")
  Assert.notEqual(emitHeader(changed), owner)
}

export function testChangingUsedFieldTypeReachesConsumer(): none {
  world := sampleWorld()
  before := consume(world.facts())
  runtime := world.declarations.types.get("app/state:Runtime")!
  runtime.fields = runtime.fields.map((item) => if item.name == "combat" then field("combat", runtimePointer("inca_string")) else item)
  Assert.notEqual(consume(world.facts()), before)
}

// The header does not show these, so the record itself must change.
export function testClosedSetsAndSignaturesAreRecorded(): none {
  world := sampleWorld()
  world.declarations.implementors.set("app:Shape", ["app:Circle"])
  ask := (facts: Facts): string => {
    _ := facts.variants("app/rules:Kind")
    _ := facts.implementors("app:Shape")
    _ := facts.required("app/state:Runtime")
    _ := facts.function_("app/rules:step")
    _ := facts.trivial("app/state:Cell")
    _ := facts.variant("app/rules:Kind", "Later")
    return facts.record()
  }
  let previous = ask(world.facts())
  d := world.declarations
  edits: ((): none)[] := [
    (): none => d.enums.get("app/rules:Kind")!.variants.push("Defend"),
    (): none => d.enums.get("app/rules:Kind")!.variants.push("Later"),
    (): none => d.implementors.set("app:Shape", ["app:Circle", "app:Square"]),
    (): none => d.types.get("app/state:Runtime")!.fields.push(field("extra", scalar("bool", 1))),
    (): none => d.functions.set("app/rules:step", FunctionDeclaration { key: "app/rules:step", params: [scalar("bool", 1)] }),
    (): none => d.types.get("app/state:Cell")!.fields.push(field("label", runtimePointer("inca_string"))),
  ]
  for index of 0..<edits.length {
    edits[index]()
    now := ask(world.facts())
    Assert.notEqual(now, previous, "edit ${index}")
    previous = now
  }
  // A defaulted field changes nothing for code that constructs the type.
  d.types.get("app/state:Runtime")!.fields.push(field("optional", scalar("bool", 1), true))
  Assert.equal(ask(world.facts()), previous)
}

export function testEmbeddedStructIsCompleteAndSized(): none {
  facts := sampleWorld().facts()
  Assert.isTrue(facts.field("app/state:Runtime", "cursor") != none)
  header := emitHeader(facts)
  Assert.stringContains(header, "_Alignas(4) char _gap0[16];")
  Assert.isTrue(header.indexOf("struct i_app_0state_1Cell {") < header.indexOf("struct i_app_0state_1Runtime {"))
}

export function testNamesStayDistinct(): none {
  keys := ["a/b:c", "a_b:c", "a_0b:c", "a__b:c", "a:b_c", "a:b/c", "a_:c", "a:_c", "a_1c", "a_xb:c", "a.b:c", "a-b:c", "a_x45_b:c"]
  let seen: Set<string> = []
  for key of keys {
    Assert.isFalse(seen.has(globalName(key)), key)
    seen.add(globalName(key))
  }
  Assert.equal(fieldName("int"), "int_")
  Assert.equal(fieldName("int_"), "int__")
  Assert.equal(fieldName("count_"), "count_")
  Assert.equal(fieldName("_gap0"), "_gap0_")
}
