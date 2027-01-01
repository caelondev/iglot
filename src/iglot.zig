//! Copyright (C) 2026  caelondevaga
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
const builtin = @import("builtin");
const IglotCLI = @import("cli/cli.zig").IglotCLI;

pub fn main(init: std.process.Init) !void {
    const args =
        try init.minimal.args.toSlice(init.gpa);
    defer init.gpa.free(args);

    var argsIter = if (builtin.os.tag == .windows)
        try std.process.Args.Iterator.initAllocator(init.minimal.args, init.gpa)
    else
        init.minimal.args.iterate();
    defer if (builtin.os.tag == .windows) argsIter.deinit();

    var cli = IglotCLI.init(args, argsIter);

    try cli.run(
        init.arena,
        init.gpa,
        init.io,
        init.environ_map,
    );
}
