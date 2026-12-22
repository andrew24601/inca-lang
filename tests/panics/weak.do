// Unwrapped none
class A { n: int }
class B { let a: weak A | none = none }
function main(): none { b := B {}; if true { a := A(1); b.a = a; println("before") }; println(b.a!.n) }
