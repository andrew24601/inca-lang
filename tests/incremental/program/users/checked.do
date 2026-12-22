import { Checked } from "../parts/makers"
export function checked(): string => "${Checked("a").isSuccess()} ${Checked { text: "" }.isFailure()}"
