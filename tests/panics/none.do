// Unwrapped none
function f(n: int): string | none => if n > 0 then "x" else none
function main(): none { println("before"); println(f(0)!) }
