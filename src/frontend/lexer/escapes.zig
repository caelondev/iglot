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

const std = @import("std");

pub const Error = error{ InvalidEscape, InvalidChar };

pub const Escape = struct {
    value: u21,
    len: usize,
    unicode: bool = false,
};

pub fn parse(s: []const u8) Error!Escape {
    if (s.len == 0) return error.InvalidEscape;

    const simple: u8 = switch (s[0]) {
        'n' => '\n',
        't' => '\t',
        'r' => '\r',
        '0' => 0,
        'a' => 0x07,
        'b' => 0x08,
        'f' => 0x0C,
        'v' => 0x0B,
        'e' => 0x1B,
        '\\', '\'', '"' => s[0],
        'x' => {
            if (s.len < 3) return error.InvalidEscape;
            const hi = std.fmt.charToDigit(s[1], 16) catch return error.InvalidEscape;
            const lo = std.fmt.charToDigit(s[2], 16) catch return error.InvalidEscape;
            return .{ .value = hi * 16 + lo, .len = 3 };
        },
        'u' => {
            if (s.len < 4 or s[1] != '{') return error.InvalidEscape;
            var value: u32 = 0;
            var i: usize = 2;
            while (i < s.len and s[i] != '}') : (i += 1) {
                const digit = std.fmt.charToDigit(s[i], 16) catch return error.InvalidEscape;
                value = value * 16 + digit;
                if (value > 0x10FFFF) return error.InvalidEscape;
            }
            if (i == 2 or i >= s.len) return error.InvalidEscape;
            if (value >= 0xD800 and value <= 0xDFFF) return error.InvalidEscape;
            return .{ .value = @intCast(value), .len = i + 1, .unicode = true };
        },
        else => return error.InvalidEscape,
    };

    return .{ .value = simple, .len = 1 };
}

pub fn decodeString(allocator: std.mem.Allocator, raw: []const u8) (Error || std.mem.Allocator.Error)![]u8 {
    const out = try allocator.alloc(u8, raw.len);

    var i: usize = 0;
    var n: usize = 0;
    while (i < raw.len) {
        if (raw[i] != '\\') {
            out[n] = raw[i];
            n += 1;
            i += 1;
            continue;
        }

        const esc = try parse(raw[i + 1 ..]);
        if (esc.unicode) {
            n += std.unicode.utf8Encode(esc.value, out[n..]) catch return error.InvalidEscape;
        } else {
            out[n] = @intCast(esc.value);
            n += 1;
        }
        i += 1 + esc.len;
    }

    return allocator.realloc(out, n);
}

pub fn decodeChar(raw: []const u8) Error!u21 {
    if (raw.len == 0) return error.InvalidChar;

    if (raw[0] == '\\') {
        const esc = try parse(raw[1..]);
        if (1 + esc.len != raw.len) return error.InvalidChar;
        return esc.value;
    }

    const len = std.unicode.utf8ByteSequenceLength(raw[0]) catch return error.InvalidChar;
    if (len != raw.len) return error.InvalidChar;
    return std.unicode.utf8Decode(raw) catch error.InvalidChar;
}
