const std = @import("std");
const ast = @import("../ast.zig");
const IglotParser = @import("../parser.zig").IglotParser;
const parseExpression = @import("../statements/parseExpression.zig").parseExpression;
const parseScopedStatement = @import("../statements/block_statement.zig").parseScopedStatement;
const pt = @import("../type/parse_type_expression.zig");
const Precedence = @import("../precedence.zig").Precedence;
const Span = @import("../../lexer/tokens.zig").Span;

pub fn parseBlockExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Expression {
    const pipe = parser.cur_tok;
    if (!try parser.expectPeek(allocator, .identifier)) return null;
    const label = parser.cur_tok;
    if (!try parser.expectPeek(allocator, .pipe)) return null;
    if (!try parser.expectPeek(allocator, .colon)) return null;
    const body = try parseScopedStatement(parser, allocator) orelse return null;

    const s: Span = .mergeFromSpans(pipe.span, parser.cur_tok.span);
    return .{
        .expr = .{
            .block_expr = .{
                .label = .{ .span = label.span, .value = label.lexeme },
                .body = body,
                .span = s,
            },
        },
        .span = s,
    };
}
