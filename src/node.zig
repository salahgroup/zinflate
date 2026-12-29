const std = @import("std");
const windows = @import("builtin").os.tag == .windows;

pub const Env = ?*anyopaque;
pub const Value = ?*anyopaque;
pub const Info = ?*anyopaque;
pub const Callback = *const fn (Env, Info) callconv(.c) Value;

const linked = struct {
    pub extern fn napi_create_function(Env, ?[*]const u8, usize, Callback, ?*anyopaque, *Value) c_int;
    pub extern fn napi_create_int32(Env, i32, *Value) c_int;
    pub extern fn napi_get_value_int32(Env, Value, *i32) c_int;
    pub extern fn napi_create_string_latin1(Env, [*]const u8, usize, *Value) c_int;
    pub extern fn napi_set_named_property(Env, Value, [*:0]const u8, Value) c_int;
    pub extern fn napi_get_cb_info(Env, Info, *usize, [*]Value, ?*Value, ?*?*anyopaque) c_int;
    pub extern fn napi_get_typedarray_info(Env, Value, *c_int, *usize, *?[*]u8, ?*Value, ?*usize) c_int;
    pub extern fn napi_throw_error(Env, ?[*:0]const u8, [*:0]const u8) c_int;
};

const Found = struct {
    napi_create_function: *const @TypeOf(linked.napi_create_function),
    napi_create_int32: *const @TypeOf(linked.napi_create_int32),
    napi_get_value_int32: *const @TypeOf(linked.napi_get_value_int32),
    napi_create_string_latin1: *const @TypeOf(linked.napi_create_string_latin1),
    napi_set_named_property: *const @TypeOf(linked.napi_set_named_property),
    napi_get_cb_info: *const @TypeOf(linked.napi_get_cb_info),
    napi_get_typedarray_info: *const @TypeOf(linked.napi_get_typedarray_info),
};

var found: Found = undefined;

pub const api = if (windows) &found else linked;

extern "kernel32" fn GetModuleHandleW(?[*:0]const u16) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetProcAddress(*anyopaque, [*:0]const u8) callconv(.winapi) ?*const anyopaque;

pub fn load(env: Env) bool {
    if (!windows) return true;
    const program = GetModuleHandleW(null) orelse return false;
    inline for (@typeInfo(Found).@"struct".field_names) |name| {
        const address = GetProcAddress(program, name) orelse {
            if (GetProcAddress(program, "napi_throw_error")) |throw| {
                _ = @as(*const @TypeOf(linked.napi_throw_error), @ptrCast(@alignCast(throw)))(env, null, name ++ " is missing from this program");
            }
            return false;
        };
        @field(found, name) = @ptrCast(@alignCast(address));
    }
    return true;
}
