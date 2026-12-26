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

pub fn dumpAny(writer: *std.Io.Writer, value: anytype, indent: usize) anyerror!void {
    const T = @TypeOf(value);
    const info = @typeInfo(T);

    switch (info) {
        .pointer => |p| {
            if (p.size == .one) {
                try dumpAny(writer, value.*, indent);
            } else if (p.size == .slice and p.child == u8) {
                try writer.print("\"{s}\"\n", .{value});
            } else if (p.size == .slice) {
                for (value) |item| try dumpAny(writer, item, indent);
            } else {
                try writer.print("{any}\n", .{value});
            }
        },
        .@"struct" => |s| {
            try writer.writeByte('\n');
            inline for (s.field_names) |name| {
                if (comptime std.mem.eql(u8, name, "span")) continue;

                try writeIndent(writer, indent + 1);
                try writer.print("{s}: ", .{name});
                try dumpAny(writer, @field(value, name), indent + 1);
            }
        },
        .@"union" => |u| {
            if (u.tag_type != null) {
                try writer.print("{s} -> ", .{@tagName(value)});
                switch (value) {
                    inline else => |payload| try dumpAny(writer, payload, indent),
                }
            } else {
                try writer.print("{any}\n", .{value});
            }
        },
        .optional => {
            if (value) |payload| {
                try dumpAny(writer, payload, indent);
            } else {
                try writer.writeAll("null\n");
            }
        },
        .@"enum" => try writer.print("{s}\n", .{@tagName(value)}),
        .int, .float, .bool => try writer.print("{any}\n", .{value}),
        else => try writer.print("{any}\n", .{value}),
    }
}

fn writeIndent(writer: *std.Io.Writer, n: usize) !void {
    try writer.splatByteAll(' ', n * 2);
}
