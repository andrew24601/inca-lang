// Syntax tree data structures for the Doof compiler front end.
//
// Nodes are pure syntax. Checked meaning lives in side tables owned by the
// checker, so an unchanged module's tree never carries stale facts.


export struct AstLocation {
  line: int
  column: int
  offset: int
}

export struct SourceSpan {
  start: AstLocation
  end: AstLocation
}

export class NamedType {
  kind: string
  let name: string
  typeArgs: TypeAnnotation[]
  span: SourceSpan
}

export class ArrayType {
  kind: string
  elementType: TypeAnnotation
  readonly_: bool
  span: SourceSpan
}

export class UnionType {
  kind: string
  types: TypeAnnotation[]
  span: SourceSpan
}

export class AstFunctionType {
  kind: string
  // `isolated (x: int): int`: may be passed to another thread and run there.
  isolated_: bool = false
  params: FunctionTypeParam[]
  returnType: TypeAnnotation
  span: SourceSpan
}

export class WeakType {
  kind: string = "weak-type"
  type_: TypeAnnotation
  span: SourceSpan
}

export class FunctionTypeParam {
  name: string
  type_: TypeAnnotation
  span: SourceSpan
}

export type TypeAnnotation = NamedType | ArrayType | UnionType | AstFunctionType | WeakType

export class IntLiteral {
  kind: string
  value: int
  span: SourceSpan
}

export class LongLiteral {
  kind: string
  value: long
  span: SourceSpan
}

export class FloatLiteral {
  kind: string
  value: float
  raw: string = ""
  span: SourceSpan
}

export class DoubleLiteral {
  kind: string
  value: double
  raw: string = ""
  span: SourceSpan
}

export class StringLiteral {
  kind: string
  value: string
  parts: string[]
  interpolations: Expression[]
  span: SourceSpan
}

export class CharLiteral {
  kind: string
  value: char
  span: SourceSpan
}

export class BoolLiteral {
  kind: string
  value: bool
  span: SourceSpan
}

export class NoneLiteral {
  kind: string
  sourceSpelling: string = "none"
  span: SourceSpan
}

export class Identifier {
  kind: string
  name: string
  span: SourceSpan
}

export class BinaryExpression {
  kind: string
  operator: string
  // The checker lowers a Result `??` operand with a nullable success value
  // through postfix `?`.
  let left: Expression
  right: Expression
  span: SourceSpan
}

export class UnaryExpression {
  kind: string
  operator: string
  // The checker nests a Result unwrap under postfix `!` when the success value
  // is nullable.
  let operand: Expression
  prefix: bool
  span: SourceSpan
}

export class AssignmentExpression {
  kind: string
  operator: string
  target: Expression
  value: Expression
  span: SourceSpan
}

export class MemberExpression {
  completionPoint: bool = false
  kind: string
  // The checker replaces a forced Result receiver (`r!.m`) with its postfix
  // unwrap `(r!)`, and keeps `force` only when the unwrapped value is nullable.
  let object: Expression
  property: string
  // The checker sets `optional` on a plain `.` that short-circuits with an
  // earlier `?.` in the same postfix chain; see `shortCircuit`.
  let optional: bool
  let force: bool
  // Set by the parser on a plain `.` that follows `?.` or `?[]` in the same
  // postfix chain. Parentheses end a chain, so `(a?.b).c` is not marked.
  shortCircuit: bool = false
  // Explicit class type arguments on a static receiver: `Channel<string>.tag`.
  receiverTypeArgs: TypeAnnotation[] = []
  span: SourceSpan
}

export class IndexExpression {
  kind: string
  // The checker lowers a Result receiver of `?[]` through postfix `?`.
  let object: Expression
  index: Expression
  let optional: bool
  // As for MemberExpression: a plain `[]` after `?.` or `?[]` in the chain.
  shortCircuit: bool = false
  span: SourceSpan
}

export class CallArgument {
  name: string | none
  value: Expression
  span: SourceSpan
}

export class CallExpression {
  kind: string
  callee: Expression
  args: CallArgument[]
  typeArgs: TypeAnnotation[] = []
  let span: SourceSpan
}

export class ArrayLiteral {
  kind: string
  elements: Expression[]
  let readonly_: bool
  span: SourceSpan
}

export class ObjectProperty {
  name: string
  // Map entries retain non-string keys as expressions so contextual typing can
  // resolve enum shorthand such as `.Spades` against Map<Suit, V>.
  key: Expression | none = none
  value: Expression | none
  span: SourceSpan
}

export class ObjectLiteral {
  kind: string
  properties: ObjectProperty[]
  spread: Expression | none
  span: SourceSpan
}

export class TupleLiteral {
  kind: string
  elements: Expression[]
  span: SourceSpan
}

export class LambdaExpression {
  kind: string
  params: Parameter[]
  returnType: TypeAnnotation | none
  body: Expression | Block
  parameterless: bool
  trailing: bool
  span: SourceSpan
}

export class IfExpression {
  kind: string
  condition: Expression
  then_: Expression
  else_: Expression
  span: SourceSpan
}

export class ConstructExpression {
  kind: string
  type_: string
  typeArgs: TypeAnnotation[]
  let args: ObjectProperty[]
  spread: Expression | none = none
  spreadFields: string[] = []
  named: bool
  span: SourceSpan
}

export class DotShorthand {
  kind: string
  name: string
  span: SourceSpan
}

export class ThisExpression {
  kind: string
  span: SourceSpan
}

export class CallerExpression {
  kind: string
  span: SourceSpan
}

export class AsyncExpression {
  kind: string
  expression: Expression | Block
  span: SourceSpan
}

export class RetireExpression {
  kind: string
  actor: Expression
  span: SourceSpan
}

export class AsExpression {
  kind: string
  expression: Expression
  targetType: TypeAnnotation
  span: SourceSpan
}

export class ActorCreationExpression {
  kind: string
  className: string
  args: Expression[]
  span: SourceSpan
}

export class YieldBlockExpression {
  kind: string = "yield-block-expression"
  body: Block
  span: SourceSpan
}

export class CatchExpression {
  kind: string = "catch-expression"
  body: Block
  span: SourceSpan
}

// `name := value` or `name: Type := value` as a top-level `&&` operand of an
// `if`, `else if`, `while`, or `if ... then` condition. The clause is true
// when every absent layer of the value is present; `name` then holds the
// present value in later clauses and the guarded body.
export class BindingCondition {
  kind: string = "binding-condition"
  name: string
  type_: TypeAnnotation | none
  value: Expression
  span: SourceSpan
}

export type Expression =
  IntLiteral | LongLiteral | FloatLiteral | DoubleLiteral | StringLiteral |
  CharLiteral | BoolLiteral | NoneLiteral | Identifier | BinaryExpression |
  UnaryExpression | AssignmentExpression | MemberExpression | IndexExpression |
  CallExpression | ArrayLiteral | ObjectLiteral | TupleLiteral |
  LambdaExpression | IfExpression | CaseExpression | ConstructExpression | DotShorthand |
  ThisExpression | CallerExpression | AsyncExpression | RetireExpression | AsExpression | ActorCreationExpression |
  YieldBlockExpression | CatchExpression | BindingCondition

export class Parameter {
  name: string
  description: string = ""
  type_: TypeAnnotation | none
  defaultValue: Expression | none
  span: SourceSpan
}

export class Block {
  kind: string
  statements: Statement[]
  span: SourceSpan
}

export class ConstDeclaration {
  kind: string
  name: string
  description: string = ""
  type_: TypeAnnotation | none
  value: Expression
  exported: bool
  keywordSpan: SourceSpan
  span: SourceSpan
}

export class ReadonlyDeclaration {
  kind: string
  name: string
  description: string = ""
  type_: TypeAnnotation | none
  value: Expression
  exported: bool
  span: SourceSpan
}

export class ImmutableBinding {
  kind: string
  name: string
  type_: TypeAnnotation | none
  value: Expression
  exported: bool
  else_: Block | none = none
  failureName: string | none = none
  span: SourceSpan
}

export class LetDeclaration {
  kind: string
  name: string
  type_: TypeAnnotation | none
  value: Expression
  span: SourceSpan
}

export class FunctionDeclaration {
  kind: string
  name: string
  description: string = ""
  typeParams: readonly string[]
  typeParamConstraints: TypeParameterConstraint[] = []
  params: Parameter[]
  returnType: TypeAnnotation | none
  body: Expression | Block
  exported: bool
  static_: bool
  isolated_: bool
  private_: bool
  bodyless: bool = false
  native_: bool = false
  nativeHeader: string = ""
  nativeCppName: string = ""
  let legacyMethodFunctionSpan: SourceSpan | none = none
  span: SourceSpan
}

export class TypeParameterConstraint {
  type_: TypeAnnotation | none = none
}

export class ReturnStatement {
  kind: string
  value: Expression | none = none
  span: SourceSpan
}

export class YieldStatement {
  kind: string
  value: Expression
  span: SourceSpan
}

export class YieldBlockAssignmentStatement {
  kind: string = "yield-block-assignment-statement"
  name: string
  value: YieldBlockExpression
  span: SourceSpan
}

export class IfStatement {
  kind: string
  condition: Expression
  body: Block
  elseIfs: IfBranch[]
  else_: Block | none
  // `else error { ... }`: the Failure of the last condition, which must be a
  // single Result binding clause.
  elseFailureName: string | none = none
  span: SourceSpan
}

export class CaseExpression {
  kind: string
  subject: Expression
  arms: CaseExpressionArm[]
  span: SourceSpan
}

export class CaseStatement {
  kind: string
  subject: Expression
  arms: CaseArm[]
  span: SourceSpan
}

export class CaseArm {
  kind: string
  patterns: CasePattern[]
  body: Expression | Block
  span: SourceSpan
}

export class CaseExpressionArm {
  kind: string
  patterns: CasePattern[]
  body: Expression | Block
  span: SourceSpan
}

export class TypePattern {
  kind: string
  name: string
  type_: TypeAnnotation
  span: SourceSpan
}

export class WildcardPattern {
  kind: string
  span: SourceSpan
}

export class ValuePattern {
  kind: string
  value: Expression
  span: SourceSpan
}

export class RangePattern {
  kind: string
  start: Expression | none
  end: Expression | none
  inclusive: bool
  span: SourceSpan
}

export type CasePattern = TypePattern | WildcardPattern | ValuePattern | RangePattern

export class IfBranch {
  condition: Expression
  body: Block
  span: SourceSpan
}

export class WhileStatement {
  kind: string
  condition: Expression
  body: Block
  label: string | none
  then_: Block | none
  span: SourceSpan
}

export class ForStatement {
  kind: string
  init: Statement[]
  condition: Expression | none
  update: Expression[]
  body: Block
  label: string | none
  then_: Block | none
  span: SourceSpan
}

export class ForOfStatement {
  kind: string
  bindings: string[]
  iterable: Expression
  body: Block
  label: string | none
  then_: Block | none
  span: SourceSpan
}

export class WithBinding {
  name: string
  type_: TypeAnnotation | none
  value: Expression
  span: SourceSpan
}

export class WithStatement {
  kind: string
  bindings: WithBinding[]
  body: Block
  span: SourceSpan
}

export class BreakStatement {
  kind: string
  label: string | none
  span: SourceSpan
}

export class ContinueStatement {
  kind: string
  label: string | none
  span: SourceSpan
}

export class ExpressionStatement {
  kind: string
  expression: Expression
  span: SourceSpan
}

export class DestructuringStatement {
  kind: string
  bindings: string[] = []
  namedBindings: DestructureBinding[] = []
  bindingKind: string
  value: Expression
  span: SourceSpan
}

export class DestructureBinding {
  name: string
  alias: string | none = none
  span: SourceSpan
}

// Statement-level Result propagation used by std/json and std/fs.
export class TryStatement {
  kind: string
  binding: ConstDeclaration | ReadonlyDeclaration | ImmutableBinding | LetDeclaration | ExpressionStatement | DestructuringStatement
  span: SourceSpan
}

export class ClassDeclaration {
  kind: string
  name: string
  description: string = ""
  struct_: bool = false
  typeParams: readonly string[]
  typeParamConstraints: TypeParameterConstraint[] = []
  implements_: NamedType[]
  let fields: ClassField[]
  // `...Source` members, expanded into `fields` by the analyzer.
  inclusions: FieldInclusion[] = []
  methods: FunctionDeclaration[]
  destructor_: Block | none = none
  exported: bool
  private_: bool
  native_: bool = false
  // `import isolated class`: the native author promises instances are safe to
  // share across actor domains.
  nativeIsolated: bool = false
  nativeHeader: string = ""
  nativeCppName: string = ""
  span: SourceSpan
}

export class ClassField {
  kind: string
  names: string[]
  descriptions: string[] = []
  type_: TypeAnnotation | none
  defaultValue: Expression | none
  static_: bool
  const_: bool = false
  // Span of the deprecated `const` keyword; literal-valued `name: "value"` fields leave it unset.
  legacyConstSpan: SourceSpan | none = none
  let_: bool = false
  readonly_: bool
  weak_: bool = false
  private_: bool
  span: SourceSpan
}

// `...Source` or `...Source<Args>` in a class or struct body.
export class FieldInclusion {
  kind: string
  type_: NamedType
  // Number of hand-written fields declared before the inclusion.
  position: int
  span: SourceSpan
}

export class InterfaceDeclaration {
  kind: string
  name: string
  description: string = ""
  typeParams: readonly string[]
  typeParamConstraints: TypeParameterConstraint[] = []
  fields: InterfaceField[]
  methods: FunctionDeclaration[]
  // Static members form a contract for type-parameter bounds (`T.zero()`); they
  // are no part of what a class must have to implement it.
  staticFields: InterfaceField[] = []
  staticMethods: FunctionDeclaration[] = []
  exported: bool
  span: SourceSpan
}

export class InterfaceField {
  kind: string
  name: string
  description: string = ""
  type_: TypeAnnotation
  let_: bool = false
  readonly_: bool = false
  span: SourceSpan
}

export class EnumDeclaration {
  kind: string
  name: string
  description: string = ""
  variants: EnumVariant[]
  exported: bool
  span: SourceSpan
}

export class EnumVariant {
  kind: string
  name: string
  description: string = ""
  value: Expression | none
  span: SourceSpan
}

export class TypeAliasDeclaration {
  kind: string
  name: string
  description: string = ""
  typeParams: readonly string[]
  typeParamConstraints: TypeParameterConstraint[] = []
  type_: TypeAnnotation
  exported: bool
  span: SourceSpan
}

export class NamedImport {
  kind: string
  name: string
  alias: string | none
  span: SourceSpan
}

export class ImportDeclaration {
  kind: string
  specifiers: NamedImport[]
  source: string
  typeOnly: bool
  span: SourceSpan
}

export class MockImportMapping {
  dependency: string
  replacement: string
  span: SourceSpan
}

export class MockImportDirective {
  kind: string
  sourcePattern: string
  mappings: MockImportMapping[]
  span: SourceSpan
}

export class ExportSpecifier {
  name: string
  alias: string | none
  span: SourceSpan
}

export class ExportList {
  kind: string
  specifiers: ExportSpecifier[]
  source: string | none
  span: SourceSpan
}

export type Statement =
  ConstDeclaration | ReadonlyDeclaration | ImmutableBinding | LetDeclaration |
  FunctionDeclaration | ClassDeclaration | InterfaceDeclaration |
  EnumDeclaration | TypeAliasDeclaration | ImportDeclaration | MockImportDirective |
  ExportList | IfStatement | CaseStatement | WhileStatement |
  ForStatement | ForOfStatement | WithStatement | ReturnStatement |
  YieldStatement | BreakStatement | ContinueStatement | ExpressionStatement |
  DestructuringStatement | TryStatement | YieldBlockAssignmentStatement | Block

export class Program {
  kind: string
  statements: Statement[]
  span: SourceSpan
}
