// A string cannot be longer than 2147483647 bytes
function main(): none { println("before"); println("ab".repeat(1073741824).length) }
