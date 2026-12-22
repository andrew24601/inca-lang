import { LIMIT, Mode, TITLE } from "./parts/kinds"
import { modeName } from "./parts"
import { Square } from "./parts/shapes"
import { colorName, describe, grow, make, named, total } from "./use_shapes"
import { keyed, points } from "./use_points"
import { biggest, boxes, talk } from "./use_boxes"
import { events, nodes } from "./use_events"
import { all } from "./users/all"
function main(): none {
  shapes := make()
  println("${total(shapes)} ${LIMIT} ${TITLE} ${modeName(Mode.Fast)} ${modeName(.Slow)}")
  for shape of shapes { grow(shape); println("${describe(shape)} ${named(shape)}") }
  Square.made += 1
  println("${Square.made} ${colorName(.Green)} ${points()} ${keyed()}")
  println("${boxes()} ${biggest()} ${talk()}")
  println("${events()} ${nodes()}")
  println(all())
}
