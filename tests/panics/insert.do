// Index out of bounds: 3
function main(): none { items := ["a" + "b"]; items.insert(1, "c"); println("before"); items.insert(3, "d" + "e") }
