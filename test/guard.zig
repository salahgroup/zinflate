const std = @import("std");
const Decoder = @import("inflate").Decoder;

extern fn mmap(?*anyopaque, usize, c_int, c_int, c_int, c_long) ?[*]u8;
extern fn mprotect(*anyopaque, usize, c_int) c_int;
extern fn open([*:0]const u8, c_int) c_int;
extern fn read(c_int, [*]u8, usize) isize;
extern fn atoi([*:0]const u8) c_int;
extern fn printf([*:0]const u8, ...) c_int;

const page = 4096;
const input_size = 32 * page;
const output_size = 32 * page;

fn guarded(size: usize) []u8 {
    const area = mmap(null, size + 2 * page, 3, 0x22, -1, 0).?;
    if (mprotect(area, page, 0) != 0 or mprotect(area + page + size, page, 0) != 0) @panic("mprotect");
    return (area + page)[0..size];
}

const Outcome = struct { status: i32, length: usize };

fn play(random: std.Random, input: []u8, output: []u8, packed_data: []const u8, largest_cut: usize) Outcome {
    var decoder: Decoder = .{};
    var at: usize = 0;
    while (true) {
        const size = @min(packed_data.len - at, 1 + random.uintLessThan(usize, largest_cut));
        const window = input[input.len - size ..];
        @memcpy(window, packed_data[at..][0..size]);
        decoder.input_position = 0;
        const status = decoder.run(window, output);
        at += size;
        if (status != .need_input or at == packed_data.len) return .{ .status = @backingInt(status), .length = decoder.output_position };
    }
}

pub export fn main(count: c_int, arguments: [*]const [*:0]const u8) c_int {
    if (count < 4) return 2;
    const corpus = mmap(null, 64 << 20, 3, 0x22, -1, 0).?;
    const file = open(arguments[1], 0);
    var total: usize = 0;
    while (true) {
        const got = read(file, corpus + total, (64 << 20) - total);
        if (got <= 0) break;
        total += @intCast(got);
    }
    var generator = std.Random.DefaultPrng.init(@intCast(atoi(arguments[2])));
    const random = generator.random();
    const input = guarded(input_size);
    const area = guarded(output_size);
    const scratch = guarded(input_size);
    const copy = guarded(output_size);
    var rounds: usize = 0;
    var refused: usize = 0;
    const wanted: usize = @intCast(atoi(arguments[3]));
    while (rounds < wanted) {
        var at: usize = 0;
        while (at < total and rounds < wanted) : (rounds += 1) {
            const packed_size = std.mem.readInt(u32, corpus[at..][0..4], .little);
            const plain_size = std.mem.readInt(u32, corpus[at + 4 ..][0..4], .little);
            const packed_data = corpus[at + 8 ..][0..packed_size];
            const plain = corpus[at + 8 + packed_size ..][0..plain_size];
            at += 8 + @as(usize, packed_size) + plain_size;

            const damaged = scratch[scratch.len - packed_size ..];
            @memcpy(damaged, packed_data);
            const intact = rounds % 4 == 0;
            if (!intact) for (0..1 + random.uintLessThan(usize, 4)) |_| {
                damaged[random.uintLessThan(usize, @min(damaged.len, if (random.boolean()) 80 else damaged.len))] ^= @as(u8, 1) << random.int(u3);
            };
            const room = if (random.boolean()) area.len else @min(area.len, 1 + random.uintLessThan(usize, plain_size + 600));
            const output = area[area.len - room ..];
            const whole = play(random, input, output, damaged, input_size);
            @memcpy(copy[0..whole.length], output[0..whole.length]);
            const cut = play(random, input, output, damaged, 1 + random.uintLessThan(usize, 300));
            const stopped = whole.status == 1 or cut.status == 1;
            const shared = @min(whole.length, cut.length);
            if ((!stopped and (whole.status != cut.status or whole.length != cut.length)) or !std.mem.eql(u8, copy[0..shared], output[0..shared])) {
                _ = printf("round %zu: %d %zu / %d %zu\n", rounds, whole.status, whole.length, cut.status, cut.length);
                return 1;
            }
            if (whole.status < 0) refused += 1;
            if (intact and room >= plain_size + 400 and (whole.status != 2 or !std.mem.eql(u8, plain, output[0..whole.length]))) {
                _ = printf("round %zu: wrong output\n", rounds);
                return 1;
            }
        }
    }
    _ = printf("%zu streams, %zu refused, no access outside the buffers\n", rounds, refused);
    return 0;
}
