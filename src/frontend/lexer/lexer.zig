//! Copyright (C) 2026  caelondev
//!
//! This program is free software: you can redistribute it and/or modify
//! it under the terms of the GNU Affero General Public License as published
//! by the Free Software Foundation, either version 3 of the License, or
//! (at your option) any later version.
//!
//! This program is distributed in the hope that it will be useful,
//! but WITHOUT ANY WARRANTY; without even the implied warranty of
//! MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//! GNU Affero General Public License for more details.
//!
//! You should have received a copy of the GNU Affero General Public License
//! along with this program.  If not, see <https://www.gnu.org/licenses/>.
//!
//! The Iglot lexer converts a null-terminated source buffer into a stream
//! of lexical tokens.
//!
//! The lexer recognizes identifiers, keywords, numeric, char and string
//! literals, punctuation, operators, and illegal characters. Whitespace is
//! consumed internally and does not produce tokens.
//!
//! Tokens retain slices of the original source buffer rather than allocating
//! new memory. The caller must therefore keep `source` alive and unchanged
//! for as long as the produced tokens are used. Escapes are validated here
//! but left raw; decode them with `escapes.zig`.
//!
//! Each token also carries source-location information describing its
//! beginning and ending line and column.
//!
//! `IglotLexer.nextToken` advances the lexer by one token on each call and
//! eventually returns an `.eof` token once the source has been exhausted.
//! Lexical errors are represented as `.error` tokens.

const std = @import("std");
const tokens = @import("tokens.zig");
const escapes = @import("escapes.zig");

pub const IglotLexer = struct {
    source: []u8,
    cursor: usize,

    prev_line: usize,
    cur_line: usize,

    prev_col: usize,
    cur_col: usize,

    advanced: bool,

    const State = enum {
        start,
        identifier,
        numeric,
        strings,
        char,
    };

    const Self = @This();
    pub fn init(source: []u8) Self {
        return .{
            .source = source,
            .cursor = 0,

            .prev_col = 1,
            .cur_col = 1,

            .prev_line = 1,
            .cur_line = 1,

            .advanced = false,
        };
    }

    pub fn nextToken(self: *Self) tokens.Token {
        var start = self.cursor;

        lexer: switch (State.start) {
            .start => {
                if (self.isAtEnd()) {
                    return .{
                        .kind = .eof,
                        .lexeme = "END_OF_FILE",
                        .span = .{
                            .column_start = self.cur_col,
                            .column_end = self.cur_col,
                            .line_start = if (self.advanced) self.cur_line - 1 else self.cur_line,
                            .line_end = if (self.advanced) self.cur_line - 1 else self.cur_line,
                        },
                    };
                }

                start = self.cursor;
                self.prev_col = self.cur_col;
                self.prev_line = self.cur_line;

                const c = self.cur();
                switch (c) {
                    // skip whitespaces
                    ' ', '\t', '\n', '\r' => {
                        while (!self.isAtEnd()) {
                            switch (self.cur()) {
                                ' ', '\t', '\n', '\r' => {
                                    if (self.cur() == '\n') {
                                        self.advance();
                                        self.cur_col = 1;
                                        self.cur_line += 1;
                                    } else {
                                        self.advance();
                                    }
                                },
                                else => break,
                            }
                        }

                        continue :lexer .start;
                    },

                    // idents
                    'a'...'z', 'A'...'Z', '_' => {
                        self.advance();
                        continue :lexer .identifier;
                    },

                    '0'...'9' => {
                        self.advance();
                        continue :lexer .numeric;
                    },

                    '"' => {
                        self.advance();
                        start = self.cursor;
                        continue :lexer .strings;
                    },
                    '\'' => {
                        self.advance();
                        start = self.cursor;
                        continue :lexer .char;
                    },

                    '[' => return self.single(.left_bracket),
                    ']' => return self.single(.right_bracket),
                    '{' => return self.single(.left_brace),
                    '}' => return self.single(.right_brace),
                    '(' => return self.single(.left_parenthesis),
                    ')' => return self.single(.right_parenthesis),
                    '+' => return self.single(.plus),
                    '*' => return self.single(.asterisk),
                    '/' => return self.single(.slash),
                    ';' => return self.single(.semicolon),
                    '#' => return self.single(.hashtag),
                    '@' => return self.single(.at),
                    '?' => return self.single(.question),
                    '%' => return self.single(.modulo),
                    '|' => return self.single(.pipe),
                    ',' => return self.single(.comma),

                    '-' => {
                        self.advance();

                        // comment
                        if (self.cur() == '-') {
                            while (!self.isAtEnd() and self.cur() != '\n') {
                                self.advance();
                            }
                            continue :lexer .start;
                        }
                        return self.newToken(.minus, self.source[start..self.cursor]);
                    },

                    '>' => return self.maybeEq(.greater, .greater_equal_to),
                    '<' => return self.maybeEq(.less, .less_equal_to),
                    '=' => return self.maybeEq(.assign, .equal_to),
                    '!' => return self.maybeEq(.bang, .not_equal_to),

                    ':' => {
                        self.advance();

                        if (self.cur() == ':') {
                            self.advance();
                            return self.newToken(.box_colon, self.source[start..self.cursor]);
                        }

                        return self.newToken(.colon, self.source[start..self.cursor]);
                    },
                    '.' => {
                        self.advance();

                        if (self.cur() == '[') {
                            self.advance();
                            return self.newToken(.dot_bracket, self.source[start..self.cursor]);
                        }
                        if (self.cur() == '.') {
                            self.advance();
                            if (self.cur() == '=') {
                                self.advance();
                                return self.newToken(.dot_dot_eq, self.source[start..self.cursor]);
                            }
                            return self.newToken(.dot_dot, self.source[start..self.cursor]);
                        }
                        return self.newToken(.dot, self.source[start..self.cursor]);
                    },

                    else => return self.single(.illegal),
                }
            },

            .identifier => {
                while (!self.isAtEnd()) {
                    switch (self.cur()) {
                        'a'...'z', 'A'...'Z', '_', '0'...'9' => {
                            self.advance();
                        },

                        else => break,
                    }
                }

                const lexeme = self.source[start..self.cursor];
                if (tokens.keywords.get(lexeme)) |kind| {
                    return self.newToken(kind, lexeme);
                } else return self.newToken(.identifier, lexeme);
            },

            .numeric => {
                while (!self.isAtEnd() and std.ascii.isDigit(self.cur())) {
                    self.advance();
                }

                if (!self.isAtEnd() and self.cur() == '.' and std.ascii.isDigit(self.peek())) {
                    self.advance();
                    while (!self.isAtEnd() and std.ascii.isDigit(self.cur())) {
                        self.advance();
                    }
                    return self.newToken(.float, self.source[start..self.cursor]);
                }

                const lexeme = self.source[start..self.cursor];

                if (!self.isAtEnd() and self.cur() == 'w') {
                    self.advance();
                    return self.newToken(.wideint, lexeme);
                }

                return self.newToken(.integer, lexeme);
            },

            .strings => return self.quoted('"', .string),
            .char => return self.quoted('\'', .char),
        }
    }

    fn quoted(self: *Self, quote: u8, kind: tokens.TokenKind) tokens.Token {
        const start = self.cursor;
        var bad_escape = false;

        while (!self.isAtEnd() and self.cur() != quote) {
            const c = self.cur();
            if (c == '\n' and quote == '\'') break;

            self.advance();

            if (c == '\n') {
                self.cur_line += 1;
                self.cur_col = 1;
            } else if (c == '\\') {
                if (escapes.parse(self.source[self.cursor..])) |esc| {
                    for (0..esc.len) |_| self.advance();
                } else |_| {
                    bad_escape = true;
                    if (!self.isAtEnd() and self.cur() != '\n') self.advance();
                }
            }
        }

        if (self.isAtEnd() or self.cur() != quote) {
            return self.errorToken(if (quote == '"')
                "unterminated string literal"
            else
                "unterminated char literal");
        }

        const lexeme = self.source[start..self.cursor];
        self.advance();

        if (bad_escape) return self.errorToken("invalid escape sequence");

        if (kind == .char) {
            _ = escapes.decodeChar(lexeme) catch
                return self.errorToken("char literal must hold exactly one character");
        }

        return self.newToken(kind, lexeme);
    }

    fn single(self: *Self, kind: tokens.TokenKind) tokens.Token {
        const start = self.cursor;
        self.advance();
        return self.newToken(kind, self.source[start..self.cursor]);
    }

    fn maybeEq(self: *Self, plain: tokens.TokenKind, with_eq: tokens.TokenKind) tokens.Token {
        const start = self.cursor;
        self.advance();
        if (self.cur() != '=') return self.newToken(plain, self.source[start..self.cursor]);
        self.advance();
        return self.newToken(with_eq, self.source[start..self.cursor]);
    }

    fn advance(self: *Self) void {
        self.cursor += 1;
        self.cur_col += 1;
        self.advanced = true;
    }

    fn isAtEnd(self: *Self) bool {
        return self.cursor >= self.source.len;
    }

    fn cur(self: *Self) u8 {
        if (self.isAtEnd()) return 0;
        return self.source[self.cursor];
    }

    fn peek(self: *Self) u8 {
        if (self.cursor + 1 >= self.source.len) {
            return 0;
        }

        return self.source[self.cursor + 1];
    }

    fn errorToken(self: *Self, message: []const u8) tokens.Token {
        return self.newToken(.@"error", message);
    }

    fn newToken(self: *Self, kind: tokens.TokenKind, lexeme: []const u8) tokens.Token {
        return .{
            .kind = kind,
            .lexeme = lexeme,
            .span = .{
                .column_start = self.prev_col,
                .column_end = self.cur_col,

                .line_start = self.prev_line,
                .line_end = self.cur_line,
            },
        };
    }
};
