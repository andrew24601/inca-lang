import { Square } from "../parts/shapes"
export readonly TALL = Square.HEIGHT
export function scaled<T>(value: T): string => "${value} ${TALL}"
export function run(): string => "${TALL}"
