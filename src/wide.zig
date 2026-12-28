const std = @import("std");
const Decoder = @import("inflate.zig").Decoder;

pub const panic = std.debug.no_panic;

export fn zinflate_run_wide(decoder: *Decoder, input: [*]const u8, input_size: usize, output: [*]u8, output_size: usize) callconv(.c) i32 {
    return @backingInt(decoder.run(input[0..input_size], output[0..output_size]));
}
