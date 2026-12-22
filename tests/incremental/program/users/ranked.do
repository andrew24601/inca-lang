import { formatJsonValue } from "std/json"
import { Beast, Rank } from "../parts/saved"
export function ranked(json: SerialValue): string {
  case Beast.fromSerialValue(json) {
    beast: Success -> { return "${beast.value.legs()} ${formatJsonValue(Rank.High.toSerialValue())}" }
    problem: Failure -> { return problem.error }
  }
}
