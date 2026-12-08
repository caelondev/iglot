const std = @import("std");
const ast = @import("../ast.zig");
const IglotParser = @import("../parser.zig").IglotParser;
const parseStatement = @import("parseStatement.zig").parseStatement;
const parseExpression = @import("parseExpression.zig").parseExpression;
const Precedence = @import("../precedence.zig").Precedence;
const parseScopedStatement = @import("block_statement.zig").parseScopedStatement;
const Span = @import("../../lexer/tokens.zig").Span;

pub fn parseForStatement(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Statement {
    const for_kw = parser.cur_tok;

    if (!try parser.expectPeek(allocator, .identifier)) return null;
    var value = identFromCurrent(parser);
    var index: ?ast.IdentifierExpression = null;

    if (parser.peekTokenIs(.comma)) {
        parser.nextToken();
        if (!try parser.expectPeek(allocator, .identifier)) return null;
        index = value;
        value = identFromCurrent(parser);
    }

    if (!try parser.expectPeek(allocator, .in)) return null;
    const iterable = try parseForIterable(parser, allocator) orelse return null;
    if (!try parser.expectPeek(allocator, .colon)) return null;
    const colon = parser.cur_tok;

    const body = try allocator.create(ast.Statement);
    if (parser.peekTokenIs(.left_brace)) {
        const stmts = try parseScopedStatement(parser, allocator) orelse return null;
        body.* = .{ .span = stmts.span, .kind = .{ .scoped = stmts } };
    } else {
        parser.nextToken(); // onto the body's first token
        body.* = try parseStatement(parser, allocator) orelse return null;
    }

    const span: Span = .mergeFromSpans(for_kw.span, colon.span);
    return .{
        .span = span,
        .kind = .{ .for_stmt = .{
            .index = index,
            .value = value,
            .iterable = iterable,
            .body = body,
            .span = span,
        } },
    };
}

fn parseForIterable(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.ForIterable {
    parser.nextToken();
    const first = try parseExpression(parser, allocator, Precedence.lowest.toInt()) orelse return null;

    const inclusive = parser.peekTokenIs(.dot_dot_eq);
    if (!inclusive and !parser.peekTokenIs(.dot_dot))
        return .{ .expr = first };

    parser.nextToken();
    parser.nextToken();
    const end = try parseExpression(parser, allocator, Precedence.lowest.toInt()) orelse return null;

    return .{ .range = .{ .start = first, .end = end, .inclusive = inclusive } };
}

fn identFromCurrent(parser: *IglotParser) ast.IdentifierExpression {
    return .{
        .value = parser.cur_tok.lexeme,
        .span = parser.cur_tok.span,
    };
}
