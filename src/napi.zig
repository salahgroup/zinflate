const std = @import("std");
const options = @import("options");
const Decoder = @import("inflate.zig").Decoder;
const Status = @import("inflate.zig").Status;

pub const panic = std.debug.no_panic;

extern fn zinflate_run_wide(*Decoder, [*]const u8, usize, [*]u8, usize) callconv(.c) i32;

var use_wide: bool = false;

const Env = ?*anyopaque;
const Value = ?*anyopaque;
const Info = ?*anyopaque;
const Callback = *const fn (Env, Info) callconv(.c) Value;

extern fn napi_create_function(Env, ?[*]const u8, usize, Callback, ?*anyopaque, *Value) c_int;
extern fn napi_create_int32(Env, i32, *Value) c_int;
extern fn napi_get_value_int32(Env, Value, *i32) c_int;
extern fn napi_create_string_latin1(Env, [*]const u8, usize, *Value) c_int;
extern fn napi_set_named_property(Env, Value, [*:0]const u8, Value) c_int;
extern fn napi_get_cb_info(Env, Info, *usize, [*]Value, ?*Value, ?*?*anyopaque) c_int;
extern fn napi_get_typedarray_info(Env, Value, *c_int, *usize, *?[*]u8, ?*Value, ?*usize) c_int;

const invalid_argument = -2;
const uint8_array = 1;

fn bytes(env: Env, value: Value) ?[]u8 {
    var kind: c_int = -1;
    var length: usize = 0;
    var data: ?[*]u8 = null;
    if (napi_get_typedarray_info(env, value, &kind, &length, &data, null, null) != 0 or kind != uint8_array) return null;
    if (length == 0) return &.{};
    return (data orelse return null)[0..length];
}

fn isAscii(text: []const u8) bool {
    const lanes = 64;
    var index: usize = 0;
    while (text.len - index >= lanes) : (index += lanes) {
        const block: @Vector(lanes, u8) = text[index..][0..lanes].*;
        if (@reduce(.Or, block) >= 128) return false;
    }
    var rest: u8 = 0;
    for (text[index..]) |byte| rest |= byte;
    return rest < 128;
}

fn inflate(env: Env, info: Info) callconv(.c) Value {
    var result: Value = null;
    var count: usize = 4;
    var arguments: [4]Value = @splat(null);
    var status: i32 = invalid_argument;
    if (napi_get_cb_info(env, info, &count, &arguments, null, null) == 0 and count == 4) status = run(env, arguments, &result);
    if (result == null) _ = napi_create_int32(env, status, &result);
    return result;
}

fn run(env: Env, arguments: [4]Value, text: *Value) i32 {
    const state = bytes(env, arguments[0]) orelse return invalid_argument;
    const input = bytes(env, arguments[1]) orelse return invalid_argument;
    const output = bytes(env, arguments[2]) orelse return invalid_argument;
    var start: i32 = -1;
    if (napi_get_value_int32(env, arguments[3], &start) != 0) return invalid_argument;
    if (state.len != @sizeOf(Decoder) or !std.mem.isAligned(@intFromPtr(state.ptr), @alignOf(Decoder))) return invalid_argument;
    if (input.len > std.math.maxInt(u32) or output.len > std.math.maxInt(u32)) return invalid_argument;
    const decoder: *Decoder = @ptrCast(@alignCast(state.ptr));
    const status: Status = if (options.wide and use_wide)
        @fromBackingInt(@intCast(zinflate_run_wide(decoder, input.ptr, input.len, output.ptr, output.len)))
    else
        decoder.run(input, output);
    if (start >= 0 and (status == .need_input or status == .stream_end) and start <= decoder.output_position) {
        const message = output[@intCast(start)..decoder.output_position];
        if (isAscii(message) and napi_create_string_latin1(env, message.ptr, message.len, text) != 0) text.* = null;
    }
    return @backingInt(status);
}

const Registers = struct { b: u32, c: u32 };

fn cpuid(leaf: u32) Registers {
    var a: u32 = undefined;
    var b: u32 = undefined;
    var c: u32 = undefined;
    var d: u32 = undefined;
    asm volatile ("cpuid"
        : [a] "={eax}" (a),
          [b] "={ebx}" (b),
          [c] "={ecx}" (c),
          [d] "={edx}" (d),
        : [leaf] "{eax}" (leaf),
          [sub] "{ecx}" (0),
    );
    return .{ .b = b, .c = c };
}

fn hasWide() bool {
    if (!options.wide) return false;
    const system_and_avx = 1 << 27 | 1 << 28;
    if (cpuid(1).c & system_and_avx != system_and_avx) return false;
    const saved = asm volatile ("xgetbv"
        : [low] "={eax}" (-> u32),
        : [index] "{ecx}" (0),
        : .{ .edx = true });
    const bmi_and_avx2 = 1 << 3 | 1 << 5 | 1 << 8;
    return saved & 6 == 6 and cpuid(7).b & bmi_and_avx2 == bmi_and_avx2;
}

export fn napi_register_module_v1(env: Env, exports: Value) callconv(.c) Value {
    use_wide = hasWide();
    var function: Value = null;
    var size: Value = null;
    if (napi_create_function(env, "inflate", 7, inflate, null, &function) == 0) _ = napi_set_named_property(env, exports, "inflate", function);
    if (napi_create_int32(env, @sizeOf(Decoder), &size) == 0) _ = napi_set_named_property(env, exports, "stateSize", size);
    return exports;
}
