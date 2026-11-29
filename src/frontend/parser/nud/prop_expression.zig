const std = @import("std");
const ast = @import("../ast.zig");
const IglotParser = @import("../parser.zig").IglotParser;
const parseExpression = @import("../statements/parseExpression.zig").parseExpression;
const parseScope = @import("../statements/block_statement.zig").parseScopedStatement;
const pt = @import("../type/parse_type_expression.zig");
const Precedence = @import("../precedence.zig").Precedence;
const Span = @import("../../lexer/tokens.zig").Span;

pub fn parsePropExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Expression {
    const kw = parser.cur_tok;
    if (!try parser.expectPeek(allocator, .pipe)) return null;
    if (!try parser.expectPeek(allocator, .identifier)) return null;
    const label = parser.cur_tok;
    if (!try parser.expectPeek(allocator, .pipe)) return null;
    parser.nextToken();
    const value = try allocator.create(ast.Expression);
    value.* = try parseExpression(parser, allocator, Precedence.lowest.toInt()) orelse return null;

    const s: Span = .mergeFromSpans(kw.span, parser.cur_tok.span);
    return .{
        .span = s,
        .expr = .{
            .prop_expr = .{
                .label = .{ .span = label.span, .value = label.lexeme },
                .value = value,
                .span = s,
            },
        },
    };
}
