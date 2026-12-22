// Unwrapped a Failure: no "luck"
function f(): Result<int, string> => Failure("no \"luck\"")
function main(): none { println("before"); println(f()!) }
