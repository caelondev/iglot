const std = @import("std");
const ast = @import("../ast.zig");
const IglotParser = @import("../parser.zig").IglotParser;
const parseStatement = @import("parseStatement.zig").parseStatement;
const parseScopedStatement = @import("block_statement.zig").parseScopedStatement;
const Span = @import("../../lexer/tokens.zig").Span;

pub fn parseVisibilityStatement(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Statement {
    const pub_kw = parser.cur_tok;
    if (!try parser.expectPeek(allocator, .colon)) return null;

    const body = try allocator.create(ast.Statement);
    if (parser.peekTokenIs(.left_brace)) {
        const s = try parseScopedStatement(parser, allocator) orelse return null;
        body.* = .{
            .kind = .{ .scoped = s },
            .span = s.span,
        };
    } else {
        parser.nextToken();
        body.* = try parseStatement(parser, allocator) orelse return null;
    }

    const span = Span.mergeFromSpans(pub_kw.span, parser.cur_tok.span);
    return .{
        .span = span,
        .kind = .{
            .visibility_stmt = .{
                .body = body,
                .span = span,
            },
        },
    };
}
