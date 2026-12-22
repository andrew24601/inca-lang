import { formatJsonValue } from "std/json"
import { Bird, Horse, Save, Spot } from "../parts/saved"
export function written(): string {
  save := Save { title: "t", spot: Spot { across: 1 }, beasts: [Bird { name: "b" }, Horse {}] }
  return formatJsonValue(save.toSerialObject())
}
