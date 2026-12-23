const std = @import("std");
const ast = @import("../ast.zig");
const IglotParser = @import("../parser.zig").IglotParser;
const pt = @import("../type/parse_type_expression.zig");
const fn_parser = @import("function_declaration.zig");
const tokens = @import("../../lexer/tokens.zig");
const Span = tokens.Span;

pub fn parseImplStatement(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Statement {
    const keyword = parser.cur_tok;

    parser.nextToken();
    const target = try pt.parseTypeExpression(parser, allocator) orelse {
        parser.skipMalformedBody();
        return null;
    };

    if (!try parser.expectPeek(allocator, .colon)) {
        parser.skipMalformedBody();
        return null;
    }

    var methods: std.ArrayList(ast.MethodDeclaration) = .empty;

    if (parser.peekIs(.left_brace)) {
        parser.nextToken();

        while (!parser.peekIs(.right_brace) and !parser.peekIs(.eof)) {
            if (!try parser.expectPeek(allocator, .identifier)) {
                parser.skipMalformedBody();
                return null;
            }
            const method = try parseMethod(parser, allocator, target) orelse return null;
            try methods.append(allocator, method);
        }

        if (!try parser.expectPeek(allocator, .right_brace)) return null;
    } else {
        // single form: impl T:name(...) ret: body
        if (!try parser.expectPeek(allocator, .identifier)) {
            parser.skipMalformedBody();
            return null;
        }
        const method = try parseMethod(parser, allocator, target) orelse return null;
        try methods.append(allocator, method);
    }

    const span = Span.mergeFromSpans(keyword.span, parser.cur_tok.span);
    return .{
        .span = span,
        .kind = .{ .impl_stmt = .{
            .target = target,
            .methods = try methods.toOwnedSlice(allocator),
            .span = span,
        } },
    };
}

fn parseMethod(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
    target: ast.TypeExpression,
) !?ast.MethodDeclaration {
    const name = parser.cur_tok;

    const generics = try fn_parser.parseFunctionGenerics(parser, allocator) orelse {
        parser.skipMalformedBody();
        return null;
    };

    if (!try parser.expectPeek(allocator, .left_parenthesis)) {
        parser.skipMalformedBody();
        return null;
    }

    const params = try fn_parser.parseFunctionParameters(parser, allocator, target) orelse {
        parser.skipMalformedBody();
        return null;
    };
    const end_params_span = parser.cur_tok.span;

    const tail = try fn_parser.parseReturnTypeAndBody(parser, allocator) orelse return null;

    return .{
        .kind = if (params.has_self) .instance else .static,
        .func = .{
            .identifier = .{ .value = name.lexeme, .span = name.span },
            .generics = generics,
            .return_type = tail.return_type,
            .parameters = params.items,
            .body = tail.body,
            .span = Span.mergeFromSpans(name.span, end_params_span),
        },
    };
}
