import { Base, Wide } from "../parts/copies"
export function copied(): string { base := Base { left: 7 }; wide := Wide { ...base, right: 8 }; return "${wide.left} ${wide.right} ${wide.far}" }
