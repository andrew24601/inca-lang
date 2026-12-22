import { Point } from "./points"
export class Pool { let size: int = 3; static start(): Pool => Pool { size: 4 } }
export function fresh(): Pool => Pool { size: 5 }
export readonly DEPTH = 6
export class Holder { let pool = Pool {}; let other = fresh(); let depth = DEPTH; let begun = Pool.start(); let size = fresh().size; readonly items: int[] = [1, 2] }
export class Kept<T> { value: T; let pool = Pool {}; let count = 1 }
export struct Base { left: int = 1; right: int = 2; readonly notes: int[] = [] }
export struct Wide { left: int = 10; right: int = 20; far: int = 30 }
