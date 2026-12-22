// Command-line entry point. Commands arrive with the checker and emitter.

function main(arguments: string[]): int {
  println("inca 0.0.1: no commands yet; see spec/README.md for status")
  return if arguments.length == 0 then 0 else 2
}
