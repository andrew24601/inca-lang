import { Handler } from "../parts/kinds"
export function run(): string { let text = ""; handler: Handler := => { text += msg }; handler("m", 1); return text }
