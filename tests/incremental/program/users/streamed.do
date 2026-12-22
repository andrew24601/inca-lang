import { Counting } from "../parts/makers"
export function streamed(): int { let sum = 0; stream := Counting {}; for item of stream { sum += item }; return sum }
