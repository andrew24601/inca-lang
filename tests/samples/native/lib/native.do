export import function greet(name: string, times: int): string from "greet.h"
export import function lookup(name: string): string | none from "greet.h" as greet_lookup
export import function sum(values: int[]): long from "greet.h" as greet_sum
export import function applyTwice(f: (x: int): int, x: int): int from "greet.h" as greet_twice
