const std = @import("std");
const pt = @import("../type/parse_type_expression.zig");
const IglotParser = @import("../parser.zig").IglotParser;
const parseExpression = @import("../statements/parseExpression.zig").parseExpression;
const ast = @import("../ast.zig");
const Span = @import("../../lexer/tokens.zig").Span;
const Precedence = @import("../precedence.zig").Precedence;

pub fn parseGenericInstExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
    left: ast.Expression,
) !?ast.Expression {
    const left_ptr = try allocator.create(ast.Expression);
    left_ptr.* = left;

    const types = try parseTypes(parser, allocator) orelse return null;

    return .{
        .span = .mergeFromSpans(left.span, parser.cur_tok.span),
        .expr = .{ .generic_inst = .{ .callee = left_ptr, .type_args = types } },
    };
}

pub fn parseTypes(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?[]ast.TypeExpression {
    var types: std.ArrayList(ast.TypeExpression) = .empty;

    if (parser.peekTokenIs(.right_bracket)) {
        try parser.reportError(allocator, .{
            .span = parser.peek_tok.span,
            .kind = .ExpectedTypeArgument,
        });
        return null;
    }

    while (true) {
        parser.nextToken(); // cur = start of a type
        const t = try pt.parseType(parser, allocator, parser.cur_tok) orelse return null;
        try types.append(allocator, t);

        if (!parser.peekTokenIs(.comma)) break;
        parser.nextToken(); // cur = comma
        if (parser.peekTokenIs(.right_bracket)) break; // trailing comma
    }

    if (!try parser.expectPeek(allocator, .right_bracket)) return null;
    return try types.toOwnedSlice(allocator);
}
