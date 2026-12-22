import { Assert } from "std/assert"
import { FieldRequest, LayoutOptions, LayoutStore, TypeKind, TypeLayout, layoutProblem } from "./layout"
import { parseLayoutStore, renderLayoutStore } from "./layout-file"

function field(name: string, size: int, align: int = 0): FieldRequest => FieldRequest { name, size, align: if align == 0 then size else align }

function place(store: LayoutStore, kind: TypeKind, fields: FieldRequest[], options: LayoutOptions = LayoutOptions {}): TypeLayout {
  layout := store.placeType("m:T", kind, fields, options)
  if problem := layoutProblem(layout) { Assert.fail(problem) }
  return layout
}

export function testNewFieldFillsPadding(): none {
  store := LayoutStore {}
  first := place(store, .Class, [field("flag", 1), field("next", 8)])
  Assert.equal(first.live("flag")!.offset, 16)
  Assert.equal(first.live("next")!.offset, 24)
  capacity := first.capacity
  second := place(store, .Class, [field("count", 4), field("flag", 1), field("next", 8)])
  Assert.equal(second.live("count")!.offset, 20)
  Assert.equal(second.live("next")!.offset, 24)
  Assert.equal(second.capacity, capacity)
}

export function testRemovedSpaceIsReused(): none {
  store := LayoutStore {}
  place(store, .Class, [field("a", 8), field("b", 8), field("c", 8)])
  place(store, .Class, [field("a", 8), field("c", 8)])
  layout := place(store, .Class, [field("a", 8), field("c", 8), field("d", 8)])
  Assert.equal(layout.live("d")!.offset, 24)
  Assert.equal(layout.live("d")!.id, 1)
  Assert.equal(layout.live("c")!.offset, 32)
}

export function testKeepRemovedNeverReusesSpaceOrIds(): none {
  store := LayoutStore {}
  options := LayoutOptions { keepRemoved: true }
  place(store, .Class, [field("a", 8), field("b", 8)], options)
  place(store, .Class, [field("b", 8)], options)
  layout := place(store, .Class, [field("b", 8), field("c", 8)], options)
  Assert.equal(layout.live("c")!.offset, 32)
  Assert.equal(layout.live("c")!.id, 2)
}

export function testResizedFieldMovesAndOthersStay(): none {
  store := LayoutStore {}
  place(store, .Class, [field("a", 4), field("b", 4), field("c", 8)])
  layout := place(store, .Class, [field("a", 8), field("b", 4), field("c", 8)])
  Assert.equal(layout.live("b")!.offset, 20)
  Assert.equal(layout.live("c")!.offset, 24)
  Assert.equal(layout.live("a")!.offset, 32)
}

export function testStructSpareRoomAbsorbsSmallAdditions(): none {
  store := LayoutStore {}
  first := place(store, .Struct, [field("x", 8), field("y", 8)])
  Assert.equal(first.capacity, 24)
  second := place(store, .Struct, [field("x", 8), field("y", 8), field("z", 8)])
  Assert.equal(second.capacity, 24)
}

export function testReleaseLayoutHasNoSpareRoom(): none {
  layout := place(LayoutStore {}, .Struct, [field("row", 4), field("column", 4)], LayoutOptions { spareRoom: false })
  Assert.equal(layout.capacity, 8)
  Assert.equal(place(LayoutStore {}, .Struct, [], LayoutOptions { spareRoom: false }).capacity, 1)
}

export function testChangingClassToStructStartsAgain(): none {
  store := LayoutStore {}
  place(store, .Class, [field("x", 8)])
  Assert.equal(place(store, .Struct, [field("x", 8)]).live("x")!.offset, 0)
}

export function testEnumValuesSurviveInsertion(): none {
  store := LayoutStore {}
  store.placeEnum("m:E", ["North", "South"], LayoutOptions {})
  layout := store.placeEnum("m:E", ["East", "North", "South"], LayoutOptions {})
  Assert.equal(layout.live("North")!.value, 0)
  Assert.equal(layout.live("South")!.value, 1)
  Assert.equal(layout.live("East")!.value, 2)
  kept := store.placeEnum("m:E", ["East", "South", "West"], LayoutOptions { keepRemoved: true })
  Assert.equal(kept.live("West")!.value, 3)
}

export function testFileRoundTripAndDamage(): none {
  store := LayoutStore { generation: 7 }
  store.placeType("my app/state:Runtime", .Class, [field("combat", 8), field("ready", 1)], LayoutOptions {})
  store.placeType("a:Point", .Struct, [field("x", 8)], LayoutOptions {})
  store.placeEnum("a:Kind", ["Attack", "Move"], LayoutOptions {})
  text := renderLayoutStore(store)
  loaded := parseLayoutStore(text)!
  Assert.equal(renderLayoutStore(loaded), text)
  Assert.equal(loaded.generation, 7)
  Assert.equal(loaded.types.get("my app/state:Runtime")!.live("ready")!.offset, 24)
  // A hand-edited offset that overlaps another field must be refused.
  damaged := parseLayoutStore(text.replaceAll("ready 24", "ready 16"))
  if _ := damaged { Assert.fail("expected the damaged file to be refused") }
}

// Applies long random edit sequences and checks the promises in the spec after
// every step: valid layouts, and no live field moving unless it was resized.
export function testRandomEditSequences(): none {
  let seed = 12345L
  next := (limit: int): int => {
    seed = (seed * 1103515245L + 12345L) % 2147483648L
    return int((seed \ 65536L) % long(limit))
  }
  sizes := [1, 2, 4, 8, 16]
  for round of 0..<60 {
    options := LayoutOptions { keepRemoved: round % 3 == 0, spareRoom: round % 2 == 0 }
    kind: TypeKind := if round % 4 < 2 then .Class else .Struct
    store := LayoutStore {}
    let fields: FieldRequest[] = []
    let created = 0
    for step of 0..<60 {
      let before: Map<string, string> = {}
      for item of fields {
        if slot := store.types.get("m:T")?.live(item.name) { before.set(item.name, "${slot.offset} ${slot.id} ${slot.size}") }
      }
      action := next(10)
      if action < 5 || fields.length == 0 {
        created += 1
        fields.push(field("f${created}", sizes[next(5)]))
      } else if action < 8 {
        victim := fields[next(fields.length)].name
        fields = fields.filter(=> it.name != victim)
      } else {
        at := next(fields.length)
        fields[at] = field(fields[at].name, sizes[next(5)])
      }
      store.generation += 1
      layout := place(store, kind, fields, options)
      Assert.equal(layout.slots.filter(=> it.isLive()).length, fields.length)
      for item of fields {
        slot := layout.live(item.name)!
        Assert.equal(slot.size, item.size)
        if old := before.get(item.name) {
          if old.endsWith(" ${item.size}") { Assert.equal("${slot.offset} ${slot.id} ${slot.size}", old, "round ${round} step ${step}") }
        }
      }
    }
  }
}
