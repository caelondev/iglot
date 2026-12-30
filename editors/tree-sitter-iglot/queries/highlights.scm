; keywords
"fn" @keyword
"and" @keyword
"or" @keyword
"struct" @keyword
"module" @keyword
"import" @keyword
"pub" @keyword

"return" @keyword.special
"const" @keyword.special
"fin" @keyword.special
"if" @keyword.special
"else" @keyword.special
"loop" @keyword.special
"switch" @keyword.special
"prop" @keyword.special
"or_else" @keyword.special
"for" @keyword.special
"while" @keyword.special
"in" @keyword.special
"impl" @keyword

(self) @variable.builtin
(break_expr) @keyword.special
(continue_expr) @keyword.special

; comments
(comment) @comment

; symbols
"=" @operator
"|" @punctuation
";" @punctuation.delimiter
":" @punctuation
"::" @punctuation
"{" @punctuation.bracket
"}" @punctuation.bracket
"[" @punctuation.bracket
".[" @punctuation.bracket
"]" @punctuation.bracket
"(" @punctuation.bracket
")" @punctuation.bracket
"?" @punctuation
"@" @punctuation
; "!" @punctuation
"," @punctuation
"." @punctuation
".." @punctuation
"+" @punctuation
"-" @punctuation
"*" @punctuation
"/" @punctuation
"%" @punctuation
">" @punctuation
"<" @punctuation
">=" @punctuation
"<=" @punctuation
"==" @punctuation
"!=" @punctuation
"=>" @punctuation
(tag) @punctuation


; primitives
(boolean) @boolean
(null) @boolean

; types
(primitive_type) @type.builtin
(type_identifier) @type
(generic_param
  (identifier) @type)

; expression
(integer) @number
(float) @number
(string) @string
(char) @string
(escape_sequence) @string.special

(member
  property: (identifier) @property)

(call
  callee: (identifier) @function)

((builtin_call
  callee: (identifier) @function
  (tag) @function)
  (#set! priority 110))

(generic_inst
  left: (identifier) @type)

((generic_inst
  left: (member
    property: (identifier) @type))
  (#set! priority 110))

((call
  callee: (member
    property: (identifier) @function.method))
  (#set! priority 110))

((call
  callee: (generic_inst
    left: (identifier) @function.method))
  (#set! priority 110))

(bare_brace
  (field_init
    name: (identifier) @property))

(member
  property: (identifier) @property)

(method_decl name: (identifier) @function.method)

; x.foo(...)
(call
  callee: (member
    property: (identifier) @function.method.call))

; x.foo[T](...)
(call
  callee: (generic_inst
    (member
      property: (identifier) @function.method.call)))

; decls
(function_decl
  name: (identifier) @function)

(variable_decl
  name: (identifier) @variable)

(struct_decl
  (identifier) @type
  (type_block
    (type_decl
      name: (identifier) @property)))

; modules
(import_path
  name: (identifier) @module)

(import_decl
  alias: (identifier) @module)

(import_path
  name: (identifier) @module .)

(import_path
  root: "@" @keyword)

(import_path "/" @punctuation.delimiter)

; module member paths (a.b.c)
(module_member
  (identifier) @module)

(module_member
  (identifier) @property .)

(module_member
  "." @punctuation.delimiter)
