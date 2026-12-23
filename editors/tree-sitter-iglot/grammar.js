/**
 * @file A statically typed programming language focused on clarity, explicit control, and readability
 * @author caelondev <me@caelondev.net>
 * @license GNU AGPLV3
 */

/// <reference types="tree-sitter-cli/dsl" />
// @ts-check

const PREC = {
  assign: 1,
  or: 2,
  and: 3,
  equality: 4,
  comparison: 5,
  orelse: 6,
  additive: 7,
  multiplicative: 8,
  unary: 9,
  postfix: 10, // call, index, member
};

/** @type {[string, number][]} */
const BINARY_OPS = [
  ["==", PREC.equality],
  ["!=", PREC.equality],
  ["<", PREC.comparison],
  [">", PREC.comparison],
  ["<=", PREC.comparison],
  [">=", PREC.comparison],
  ["or_else", PREC.orelse],
  ["+", PREC.additive],
  ["-", PREC.additive],
  ["*", PREC.multiplicative],
  ["/", PREC.multiplicative],
  ["%", PREC.multiplicative],
  ["and", PREC.and],
  ["or", PREC.or],
];

/**
 * @param {RuleOrLiteral} rule
 */
function commaSep1(rule) {
  return seq(rule, repeat(seq(",", rule)), optional(","));
}

export default grammar({
  name: "iglot",
  extras: $ => [
    /\s/,
    $.comment,
  ],
  word: $ => $.identifier,
  rules: {
    source_file: $ => seq(
      $.module_decl,
      repeat($.import_decl),
      repeat($._declaration),
    ),

    module_decl: $ => seq(
      "module",
      field("name", $.identifier),
      ";",
    ),

    import_decl: $ => seq(
      "import",
      optional(seq(field("alias", $.identifier), "::")),
      $.import_path,
      ";",
    ),
    import_path: $ => seq(
      optional(seq(field("root", "@"), "/")),
      field("name", $.identifier),
      repeat(seq("/", field("name", $.identifier))),
    ),

    _declaration: $ => choice(
      $.function_decl,
      $.struct_decl,
      $.variable_decl,
      $.impl_decl,
      $.public_visibility,
    ),
    function_decl: $ => seq(
      "fn",
      field("name", $.identifier),
      optional($.generic_param),
      "(",
      field("parameters", optional($.params)),
      ")",
      field("return_type", $._type),
      field("body", $.block),
    ),
    parameter: $ => seq(
      field("name", $.identifier),
      "::",
      field("type", $._type),
    ),
    generic_param: $ => seq("[", commaSep1($.identifier), "]"),
    params: $ => commaSep1($.parameter),

    block: $ => prec(2, seq(
      ":",
      "{",
      repeat($._statement),
      "}",
    )),

    impl_decl: $ => seq(
      "impl",
      field("target", $._type),
      ":",
      choice(
        field("body", $.impl_block), // impl T: { ... }
        $.method_decl,               // impl T:name(...) ret: body
      ),
    ),
    impl_block: $ => seq("{", repeat($.method_decl), "}"),

    method_decl: $ => seq(
      field("name", $.identifier),
      optional($.generic_param), // parsed so sema can reject it with a real error
      "(",
      field("parameters", optional($.method_params)),
      ")",
      field("return_type", $._type),
      field("body", $.block),
    ),
    method_params: $ => choice(
      seq($.self, optional(seq(",", optional(commaSep1($.parameter))))),
      commaSep1($.parameter),
    ),
    self: $ => "self",
    struct_decl: $ => seq("struct", $.identifier, $.type_block),
    type_decl: $ => seq(
      field("name", $.identifier),
      "::",
      field("type", $._type)
    ),
    type_block: $ => seq(":", "{", optional(commaSep1($.type_decl)), "}"),

    public_visibility: $ => seq("pub", ":", $._declaration),

    _type: $ => choice(
      alias($.identifier, $.type_identifier),
      $.primitive_type,
      $.function_type,
      $.nullable,
      $.array,
      $.final,
      $.constant,
      $.module_member,
    ),

    function_type: $ => seq("fn", $.param_types, $._type),
    param_types: $ => seq("(", commaSep1($._type), ")"),

    primitive_type: $ => choice(
      "int", "wideint", "float", "double",
      "bool", "string", "null", "void",
      "char",
    ),

    constant: $ => prec(1, seq("const", $._type)),
    final: $ => prec(1, seq("fin", $._type)),

    nullable: $ => seq(
      "?",
      field("type", $._type),
    ),

    array: $ => seq("[", $._expression, "]", $._type),
    module_member: $ => seq($.identifier, repeat1(seq(".", $.identifier))),

    _statement: $ => choice(
      $.variable_decl,
      $.expression_stmt,
      $.if_stmt,
      $.loop,
      $.switch_stmt,
      $.for_stmt,
      $.while_stmt,
    ),

    while_stmt: $ => seq("while", $._expression, choice(seq(":", $._statement), $.block)),

    for_stmt: $ => seq(
      "for", $.identifier, optional(seq(",", $.identifier)),
      "in", choice($.range, $._expression),
      choice($.block, seq(":", $._statement)),
    ),
    range: $ => seq($._expression, choice("..", "..="), $._expression),

    expression_stmt: $ => seq(
      field("expression", $._expression),
      ";",
    ),

    variable_decl: $ => seq(
      field("name", $.identifier),
      "::",
      optional(field("type", $._type)),
      "=",
      field("value", $._expression),
      ";",
    ),

    if_stmt: $ => prec.right(seq(
      "if",
      $._expression,
      choice($.block, seq(":", $._statement)),
      optional($.else_branch),
    )),

    else_branch: $ =>
      seq("else", choice(seq(":", $._statement), $.block)),
    loop: $ => seq("loop", $.block),

    switch_stmt: $ => seq("switch", $._expression, $.switch_body),
    switch_body: $ => seq(":", "{", repeat($.switch_prong), "}"),
    switch_prong: $ => seq(
      field("pattern", choice($._expression, "else")),
      "=>",
      field("body", choice(
        seq($._expression, optional(",")),
        $.block,
      )),
    ),

    _expression: $ => choice(
      $.boolean,
      $.null,
      $.identifier,
      $.integer,
      $.float,
      $.string,
      $.char,
      $.group,
      $.call,
      $.builtin_call,
      $.binary_expression,
      $.bare_brace,
      $.index,
      $.member,
      $.self,
      $.assign,
      $.break_expr,
      $.continue_expr,
      $.return_expr,
      $.block_expr,
      $.prop_expr,
      $.generic_inst
    ),

    boolean: $ => choice("true", "false"),
    null: $ => "null",
    identifier: $ => /[a-zA-Z_][a-zA-Z0-9_]*/,
    integer: $ => /[0-9]+/,
    float: $ => /[0-9]+\.[0-9]+/,
    comment: _ => /--[^\n]*/,
    string: $ => seq(
      '"',
      repeat(choice(
        $.escape_sequence,
        token.immediate(prec(1, /[^"\\]+/)),
      )),
      token.immediate('"'),
    ),
    char: $ => seq(
      "'",
      choice(
        $.escape_sequence,
        token.immediate(prec(1, /[^'\\\n]/)),
      ),
      token.immediate("'"),
    ),

    escape_sequence: _ => token.immediate(seq(
      "\\",
      choice(
        /[nrt0abfve\\'"]/,
        /x[0-9a-fA-F]{2}/,
        /u\{[0-9a-fA-F]{1,6}\}/,
      ),
    )),
    group: $ => seq("(", $._expression, ")"),
    call: $ => prec.left(PREC.postfix, seq(field("callee", $._expression), "(", optional(commaSep1($._expression)), ")")),
    generic_inst: $ => prec.left(PREC.postfix, seq(field("left", $._expression), $.generic_param)),

    tag: $ => "#",
    builtin_call: $ => prec.left(PREC.postfix, seq(field("callee", $.identifier), $.tag, "(", optional(commaSep1($._expression)), ")")),
    break_expr: $ => "break",
    continue_expr: $ => "continue",

    binary_expression: $ => choice(
      ...BINARY_OPS.map(([op, p]) =>
        prec.left(p, seq(
          field("left", $._expression),
          field("operator", op),
          field("right", $._expression),
        ))
      ),
    ),

    bare_brace: $ => seq(
      "{",
      optional(choice(
        commaSep1($._expression),
        commaSep1($.field_init),
      )),
      "}",
    ),

    field_init: $ => seq(
      ".",
      field("name", $.identifier),
      "=",
      field("value", $._expression),
    ),

    index: $ => prec.left(PREC.postfix, seq(
      field("left", $._expression),
      ".[",
      field("index", $._expression),
      "]",
    )),
    member: $ => prec.left(
      PREC.postfix,
      seq(
        field("object", $._expression),
        ".",
        choice(field("property", $.identifier), "?"),
      ),
    ),
    assign: $ => prec.right(
      PREC.assign,
      seq(
        field("assignee", $._expression),
        "=",
        field("value", $._expression),
      )
    ),
    return_expr: $ => prec.right(seq(
      "return",
      optional(field("value", $._expression)),
    )),
    block_expr: $ => seq("|", $.identifier, "|", $.block),
    prop_expr: $ => seq("prop", "|", $.identifier, "|", $._expression),
  }
});
