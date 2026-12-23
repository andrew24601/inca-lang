// Persistent placement of fields and enum variants.
//
// A build describes the declarations it wants; the store answers with offsets,
// disturbing as few existing placements as possible. See
// spec/incremental-model.md for the rules.

export readonly OBJECT_HEADER_SIZE = 16

export enum TypeKind { Class, Struct }

export class FieldRequest {
  name: string
  size: int
  align: int
}

export class Slot {
  id: int
  name: string
  let offset: int
  let size: int
  let align: int
  // Generation that removed the field, or 0 while it is live.
  let removedAt: int = 0

  isLive(): bool => removedAt == 0
  end(): int => offset + size
}

export class TypeLayout {
  key: string
  kind: TypeKind
  let align: int = 1
  // Bytes that must be allocated. For structs this is also the array stride.
  let capacity: int = 0
  let slots: Slot[] = []

  // Classes start after the object header.
  start(): int => if kind == .Class then OBJECT_HEADER_SIZE else 0

  live(name: string): Slot | none {
    for slot of slots { if slot.isLive() && slot.name == name { return slot } }
    return none
  }
}

export class VariantSlot {
  name: string
  value: int
  let removedAt: int = 0
}

export class EnumLayout {
  key: string
  let variants: VariantSlot[] = []

  live(name: string): VariantSlot | none {
    for variant of variants { if variant.removedAt == 0 && variant.name == name { return variant } }
    return none
  }
}

export class LayoutOptions {
  // Leave room in structs so that small additions do not change their size.
  spareRoom: bool = true
  // Never reuse removed space or ids; see "live reload" in the spec.
  keepRemoved: bool = false
}

export class LayoutStore {
  // 4 for WebAssembly. A store is only ever used for one kind of machine.
  let pointerSize: int = 8
  let generation: int = 1
  types: Map<string, TypeLayout> = {}
  enums: Map<string, EnumLayout> = {}

  placeType(key: string, kind: TypeKind, fields: FieldRequest[], options: LayoutOptions): TypeLayout {
    let layout = TypeLayout { key, kind }
    if existing := types.get(key) {
      // A class and a struct start their fields at different offsets.
      if existing.kind == kind { layout = existing }
    }
    types.set(key, layout)
    removeMissing(layout, fields, generation, options)
    for field of fields {
      if layout.live(field.name) == none { placeField(layout, field) }
    }
    finishSize(layout, options)
    return layout
  }

  placeEnum(key: string, names: string[], options: LayoutOptions): EnumLayout {
    layout := enums.get(key) ?? EnumLayout { key }
    enums.set(key, layout)
    for variant of layout.variants {
      if variant.removedAt == 0 && !names.contains(variant.name) { variant.removedAt = generation }
    }
    if !options.keepRemoved { layout.variants = layout.variants.filter(=> it.removedAt == 0) }
    for name of names {
      if layout.live(name) != none { continue }
      let value = 0
      while layout.variants.some(=> it.value == value) { value += 1 }
      layout.variants.push(VariantSlot { name, value })
    }
    return layout
  }

  // Forget declarations that no longer exist in the program.
  retainOnly(typeKeys: Set<string>, enumKeys: Set<string>): none {
    for key, _ of types { if !typeKeys.has(key) { types.delete(key) } }
    for key, _ of enums { if !enumKeys.has(key) { enums.delete(key) } }
  }
}

export function alignUp(value: int, align: int): int => (value + align - 1) \ align * align

function removeMissing(layout: TypeLayout, fields: FieldRequest[], generation: int, options: LayoutOptions): none {
  let kept: Slot[] = []
  for slot of layout.slots {
    if slot.isLive() {
      wanted := fields.find(=> it.name == slot.name)
      if field := wanted {
        if field.size == slot.size && field.align == slot.align { kept.push(slot); continue }
      }
      slot.removedAt = generation
    }
    // Without keepRemoved the space and the id are free as soon as the build
    // that drops the field succeeds.
    if options.keepRemoved { kept.push(slot) }
  }
  layout.slots = kept
}

function placeField(layout: TypeLayout, field: FieldRequest): none {
  // Gaps lie between occupied ranges, so walking those in order finds the
  // first one that fits. The walk ends past every slot, where there is always
  // room: inside the capacity if possible, otherwise by growing.
  occupied := layout.slots.slice(0, layout.slots.length)
  occupied.sort((a, b) => a.offset - b.offset)
  let offset = alignUp(layout.start(), field.align)
  for slot of occupied {
    if offset + field.size <= slot.offset { break }
    if slot.end() > offset { offset = alignUp(slot.end(), field.align) }
  }
  let id = 0
  while layout.slots.some(=> it.id == id) { id += 1 }
  layout.slots.push(Slot { id, name: field.name, offset, size: field.size, align: field.align })
}

function finishSize(layout: TypeLayout, options: LayoutOptions): none {
  // Class instances always need the header's alignment.
  let align = if layout.kind == .Class then 8 else 1
  let end = layout.start()
  for slot of layout.slots {
    if slot.align > align { align = slot.align }
    if slot.end() > end { end = slot.end() }
  }
  // Keep a larger existing alignment and capacity: lowering either would
  // change the size of every struct that embeds this one, for no benefit.
  if align > layout.align { layout.align = align }
  if end > layout.capacity || layout.capacity == 0 {
    spare := if options.spareRoom && layout.kind == .Struct then (if end \ 4 > 8 then end \ 4 else 8) else 0
    // C has no empty structs.
    layout.capacity = if end + spare == 0 then 1 else end + spare
  }
  layout.capacity = alignUp(layout.capacity, layout.align)
}

// Returns a description of the first broken rule, or none. Used on every store
// read from disk, and by tests after every step.
export function layoutProblem(layout: TypeLayout): string | none {
  if layout.align < 1 || layout.capacity % layout.align != 0 { return "${layout.key}: capacity ${layout.capacity} does not fit alignment ${layout.align}" }
  ordered := layout.slots.slice(0, layout.slots.length)
  ordered.sort((a, b) => a.offset - b.offset)
  let end = layout.start()
  for slot of ordered {
    where_ := "${layout.key}.${slot.name}"
    if slot.size < 1 || slot.align < 1 || slot.align > layout.align { return "${where_}: invalid size ${slot.size} or alignment ${slot.align}" }
    if slot.offset % slot.align != 0 { return "${where_}: offset ${slot.offset} is misaligned" }
    if slot.offset < end { return "${where_}: overlaps the previous field at ${slot.offset}" }
    if slot.end() > layout.capacity { return "${where_}: ends past the capacity ${layout.capacity}" }
    if layout.slots.filter(=> it.id == slot.id).length > 1 { return "${where_}: slot id ${slot.id} is used twice" }
    if slot.isLive() && layout.slots.filter(=> it.isLive() && it.name == slot.name).length > 1 { return "${where_}: placed twice" }
    end = slot.end()
  }
  return none
}
