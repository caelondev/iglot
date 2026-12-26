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
const ast = @import("../frontend/parser/ast.zig");

const InkDye = @import("inkdye");
const tokens = @import("../frontend/lexer/tokens.zig");
const IglotLexer = @import("../frontend/lexer/lexer.zig").IglotLexer;
const IglotParser = @import("../frontend/parser/parser.zig").IglotParser;
const IglotModule = @import("module.zig").IglotModule;
const IglotDiagnostic = @import("../diagnostics/diagnostics.zig").IglotDiagnostic;
const pathExists = @import("../cli/helpers/path_exists.zig").pathExists;

const renderDiagnostics = @import("../diagnostics/render_diagnostics.zig").renderDiagnostics;

pub const IglotModuleDriver = struct {
    next_id: u32,
    diagnostics: std.ArrayList(IglotDiagnostic),
    errors: usize,
    /// every module seen so far, keyed by resolved path.
    /// a module is registered BEFORE its imports are walked, which is
    /// what makes circular imports terminate.
    modules: std.StringHashMapUnmanaged(*IglotModule),
    /// all loaded modules. dependencies usually come first, but NOT inside
    /// a cycle, so later stages must not rely on this ordering.
    order: std.ArrayList(*IglotModule),
    root_dir: []const u8,

    const Self = @This();
    pub fn init() Self {
        return .{
            .next_id = 0,
            .errors = 0,
            .diagnostics = .empty,
            .modules = .empty,
            .order = .empty,
            .root_dir = "",
        };
    }

    pub fn loadProgram(
        self: *Self,
        allocator: std.mem.Allocator,
        io: std.Io,
        writer: *std.Io.Writer,
        ewriter: *std.Io.Writer,
        dye: *InkDye.RuntimeChameleon,
        entry: []const u8,
    ) !?[]*IglotModule {
        const entry_path = try std.fs.path.resolve(allocator, &.{entry});
        self.root_dir = std.fs.path.dirname(entry_path) orelse ".";

        _ = try self.visit(allocator, io, writer, ewriter, dye, entry_path) orelse return null;

        if (self.errors > 0) return null;
        return self.order.items;
    }

    /// loads a module and everything it imports.
    ///
    /// inside a cycle the returned module may still be loading, so its
    /// `deps` may not be filled in yet. only store the pointer here.
    fn visit(
        self: *Self,
        allocator: std.mem.Allocator,
        io: std.Io,
        writer: *std.Io.Writer,
        ewriter: *std.Io.Writer,
        dye: *InkDye.RuntimeChameleon,
        path: []const u8,
    ) !?*IglotModule {
        // already loaded, or currently loading (a cycle). both are fine
        if (self.modules.get(path)) |m| return m;

        const mod = try allocator.create(IglotModule);
        mod.* = try self.loadModule(allocator, io, writer, ewriter, dye, path) orelse return null;
        try self.modules.put(allocator, path, mod);

        var mod_deps: std.ArrayList(*IglotModule) = .empty;
        const importer_dir = std.fs.path.dirname(path) orelse ".";

        for (mod.program.imports) |*imp| {
            const mod_name = mod.program.module_header.name;
            const imp_name = imp.bindingName();
            if (std.mem.eql(u8, mod_name, imp_name)) {
                try self.fail(allocator, writer, dye, mod.source, path, .{
                    .kind = .SelfImport,
                    .span = imp.span,
                });
                return null;
            }

            const name = try importName(allocator, imp.*);
            const path_span: tokens.Span = .mergeFromSpans(imp.path[0].span, imp.path[imp.path.len - 1].span);

            // `@/` from a file that already lives in the root dir is noise.
            // report it and keep resolving so it doesn't cascade
            if (imp.from_root and std.mem.eql(u8, importer_dir, self.root_dir)) {
                const notes = try allocator.dupe(IglotDiagnostic.Annotation, &.{.{ .note = .{
                    .message = "imports in the root directory are already root-relative, remove `@/`",
                } }});
                try self.fail(allocator, writer, dye, mod.source, path, .{
                    .kind = .RedundantRootPrefix,
                    .span = imp.root_span.?,
                    .annotations = notes,
                });
            }

            const dep_path = try self.resolveImportPath(allocator, importer_dir, imp.*);

            if (!try pathExists(io, dep_path)) {
                try self.fail(allocator, writer, dye, mod.source, path, .{
                    .kind = .{ .ModuleNotFound = .{ .name = name } },
                    .span = path_span,
                });
                return null;
            }

            const dep = try self.visit(allocator, io, writer, ewriter, dye, dep_path) orelse return null;
            try mod_deps.append(allocator, dep);
        }

        mod.deps = try mod_deps.toOwnedSlice(allocator);

        try self.order.append(allocator, mod);
        return mod;
    }

    pub fn loadModule(self: *Self, allocator: std.mem.Allocator, io: std.Io, writer: *std.Io.Writer, ewriter: *std.Io.Writer, dye: *InkDye.RuntimeChameleon, path: []const u8) !?IglotModule {
        if (!std.mem.eql(u8, std.fs.path.extension(path), ".iglot")) {
            try ewriter.print("{s}: expected a .iglot file\n", .{
                try dye.red().bold().fmt("error", .{}),
            });
            return null;
        }

        const cwd = std.Io.Dir.cwd();
        const source = try cwd.readFileAlloc(
            io,
            path,
            allocator,
            .unlimited,
        );

        var lexer = IglotLexer.init(source);
        var parser = try IglotParser.init(allocator, &lexer);

        const program = try parser.parseProgram(allocator) orelse {
            // it is certain that if parseProgram returned null. module name
            // declaration failed. emitting an error
            try renderParserDiagnostics(
                writer,
                allocator,
                dye,
                source,
                &parser,
                path,
            );

            return null;
        };

        if (parser.errors > 0) {
            try renderParserDiagnostics(writer, allocator, dye, source, &parser, path);
            return null;
        }

        const stem = std.fs.path.stem(path);
        if (!std.mem.eql(u8, program.module_header.name, stem)) {
            try self.reportError(allocator, .{
                .kind = .{
                    .ModuleNameMismatch = .{
                        .found = program.module_header.name,
                        .file_name = stem,
                    },
                },
                .span = program.module_header.span,
            });

            try self.renderPending(writer, allocator, dye, source, path);
            return null;
        }

        const id = self.next_id;
        self.next_id += 1;
        return .{ .id = id, .path = path, .source = source, .program = program };
    }

    fn fail(self: *Self, allocator: std.mem.Allocator, writer: *std.Io.Writer, dye: *InkDye.RuntimeChameleon, source: []const u8, path: []const u8, diagnostic: IglotDiagnostic) !void {
        self.errors += 1;
        try renderDiagnostics(writer, allocator, dye, source, diagnostic, path);
        try writer.writeByte('\n');
    }

    fn reportError(self: *Self, allocator: std.mem.Allocator, diagnostic: IglotDiagnostic) !void {
        if (diagnostic.severity == .err) self.errors += 1;
        try self.diagnostics.append(allocator, diagnostic);
    }

    pub fn renderPending(
        self: *const Self,
        writer: *std.Io.Writer,
        allocator: std.mem.Allocator,
        dye: *InkDye.RuntimeChameleon,
        source: []const u8,
        file_path: []const u8,
    ) !void {
        for (self.diagnostics.items) |diagnostic| {
            try renderDiagnostics(writer, allocator, dye, source, diagnostic, file_path);
            try writer.writeByte('\n');
        }
        if (self.errors == 0) return;
        try writer.writeAll(try dye.cyan().fmt("--> ", .{}));
        try writer.print("found {s}\n", .{
            try dye.red().fmt("{d} error(s)", .{self.errors}),
        });
    }

    fn resolveImportPath(self: *Self, allocator: std.mem.Allocator, importer_dir: []const u8, imp: ast.Import) ![]const u8 {
        var parts: std.ArrayList([]const u8) = .empty;
        try parts.append(allocator, if (imp.from_root) self.root_dir else importer_dir);

        // every segment but the last is a directory
        for (imp.path[0 .. imp.path.len - 1]) |seg| {
            try parts.append(allocator, seg.value);
        }

        // the last one is the file
        const file = try std.fmt.allocPrint(allocator, "{s}.iglot", .{imp.path[imp.path.len - 1].value});
        try parts.append(allocator, file);

        return std.fs.path.resolve(allocator, parts.items);
    }
};

fn importName(allocator: std.mem.Allocator, imp: ast.Import) ![]const u8 {
    var buf: std.ArrayList(u8) = .empty;
    if (imp.from_root) try buf.appendSlice(allocator, "@/");
    for (imp.path, 0..) |seg, i| {
        if (i != 0) try buf.append(allocator, '/');
        try buf.appendSlice(allocator, seg.value);
    }
    return buf.items;
}

fn renderParserDiagnostics(
    writer: *std.Io.Writer,
    allocator: std.mem.Allocator,
    dye: *InkDye.RuntimeChameleon,
    source: []const u8,
    parser: *const IglotParser,
    file_path: []const u8,
) !void {
    for (parser.diagnostics.items) |diagnostic| {
        try renderDiagnostics(
            writer,
            allocator,
            dye,
            source,
            diagnostic,
            file_path,
        );

        try writer.writeByte('\n');
    }
    if (parser.errors == 0) return;
    try writer.writeAll(try dye.cyan().fmt("--> ", .{}));
    try writer.print("found {s}\n", .{
        try dye.red().fmt("{d} error(s)", .{
            parser.errors,
        }),
    });
}
