import { parseJsonValue } from "std/json"
import { Save } from "../parts/saved"
export function loaded(text: string): string {
  json := parseJsonValue(text) else error { return error }
  save := Save.fromSerialValue(json) else error { return error }
  let legs = 0
  for beast of save.beasts { legs += beast.legs() }
  return "${save.title} ${legs}"
}
