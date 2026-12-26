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
const StructDesc = @import("../middle_end/ir/module.zig").StructDesc;
const IglotValue = @import("values.zig").IglotValue;

pub const Object = union(enum) {
    string: String,
    array: Array,
    dynamic_array: DynamicArray,
    struct_init: StructInit,

    pub const String = struct {
        bytes: []u8,
    };

    pub const Array = struct {
        elements: []IglotValue,
        len: usize,
    };

    pub const DynamicArray = struct {
        elements: []IglotValue,
        len: usize,
    };

    pub const StructInit = struct {
        desc: *const StructDesc,
        fields: []IglotValue,
    };
};
