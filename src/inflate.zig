const std = @import("std");

pub const Status = enum(i32) {
    need_input = 0,
    need_output = 1,
    stream_end = 2,
    data_error = -3,
};

const Phase = enum(u32) {
    zlib_header,
    block_header,
    stored_header,
    stored_body,
    dynamic_counts,
    dynamic_precode,
    dynamic_lengths,
    symbols,
    trailer,
    finished,
    failed,
};

const litlen_bits = 11;
const distance_bits = 8;
const precode_bits = 7;
const litlen_full_from = 10;
const distance_mask = (1 << distance_bits) - 1;
const litlen_entries = 2342;
const distance_entries = 402;
const precode_entries = 128;
const max_match = 258;
const max_literals = 3;
const wide = 16;
const copy_margin = max_literals + max_match + 2 * wide;
const fast_input = 16;

const Entry = u32;
const literal_flag: Entry = 1 << 31;
const special_flag: Entry = 1 << 15;
const sub_flag: Entry = 1 << 14;
const end_flag: Entry = 1 << 13;
const invalid_entry: Entry = special_flag | 1 << 8 | 1;

const length_base = [_]u16{ 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 };
const length_extra = [_]u5{ 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
const distance_base = [_]u16{ 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 };
const distance_extra = [_]u5{ 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 };
const precode_order = [_]u8{ 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 };

const Alphabet = enum { precode, litlen, distance };

fn describe(alphabet: Alphabet, symbol: usize) Entry {
    const value: Entry = @intCast(symbol);
    return switch (alphabet) {
        .precode => value << 16,
        .litlen => if (symbol < 256)
            literal_flag | value << 16
        else if (symbol == 256)
            special_flag | end_flag
        else if (symbol - 257 < length_base.len)
            @as(Entry, length_base[symbol - 257]) << 16 | length_extra[symbol - 257]
        else
            special_flag,
        .distance => if (symbol < distance_base.len)
            @as(Entry, distance_base[symbol]) << 16 | distance_extra[symbol]
        else
            special_flag,
    };
}

fn describeAll(comptime alphabet: Alphabet, comptime count: usize) [count]Entry {
    var entries: [count]Entry = undefined;
    for (&entries, 0..) |*entry, symbol| entry.* = describe(alphabet, symbol);
    return entries;
}

const precode_symbols = describeAll(.precode, 19);
const litlen_symbols = describeAll(.litlen, 288);
const distance_symbols = describeAll(.distance, 32);

inline fn withLength(symbol: Entry, length: u32) Entry {
    return symbol + (length << 8 | length);
}

inline fn nextCode(code: u32, length: u32) u32 {
    const mask = (@as(u32, 1) << @intCast(length)) - 1;
    const bit = @as(u32, 1) << @intCast(31 - @clz(code ^ mask));
    return (code & (bit - 1)) | bit;
}

fn buildTable(table: []Entry, largest_root: u5, full_from: u32, lengths: []const u8, symbols: []const Entry, allow_incomplete: bool) ?u5 {
    const lanes = 16;
    var present: [320]u16 = undefined;
    var used: u32 = 0;
    var counts: [16]u32 = @splat(0);
    var start: usize = 0;
    while (start < lengths.len) : (start += lanes) {
        var block: [lanes]u8 = @splat(0);
        if (lengths.len - start >= lanes) block = lengths[start..][0..lanes].* else @memcpy(block[0 .. lengths.len - start], lengths[start..]);
        var pending: u16 = @bitCast(@as(@Vector(lanes, u8), block) != @as(@Vector(lanes, u8), @splat(0)));
        while (pending != 0) : (pending &= pending - 1) {
            const lane = @ctz(pending);
            present[used] = @intCast(start + lane);
            used += 1;
            counts[block[lane] & 15] += 1;
        }
    }

    var left: i32 = 1;
    var longest: u32 = 1;
    var offsets: [17]u32 = @splat(0);
    for (1..16) |length| {
        left = (left << 1) - @as(i32, @intCast(counts[length]));
        if (left < 0) return null;
        offsets[length + 1] = offsets[length] + counts[length];
        if (counts[length] != 0) longest = @intCast(length);
    }

    if (left > 0) {
        if (used > 1 or (used == 1 and (!allow_incomplete or counts[1] != 1))) return null;
        const root = if (full_from == 0) largest_root else 1;
        const size = @as(usize, 1) << root;
        @memset(table[0..size], invalid_entry);
        if (used == 1) {
            var slot: usize = 0;
            while (slot < size) : (slot += 2) table[slot] = withLength(symbols[present[0]], 1);
        }
        return root;
    }

    const root_bits: u5 = if (longest >= full_from) largest_root else @intCast(longest);
    const root_size = @as(u32, 1) << root_bits;
    var sorted: [320]u16 = undefined;
    for (present[0..used]) |symbol| {
        const slot = &offsets[lengths[symbol] & 15];
        sorted[slot.*] = symbol;
        slot.* += 1;
    }

    var length: u32 = 1;
    while (counts[length] == 0) length += 1;
    var remaining = counts[length];
    var index: usize = 0;
    var code: u32 = 0;
    var filled = @as(u32, 1) << @intCast(length);

    while (length <= root_bits) {
        while (remaining > 0) : (remaining -= 1) {
            table[code] = withLength(symbols[sorted[index]], length);
            index += 1;
            if (index == used) {
                while (filled < root_size) : (filled *= 2) @memcpy(table[filled..][0..filled], table[0..filled]);
                return root_bits;
            }
            code = nextCode(code, length);
        }
        while (remaining == 0) {
            length += 1;
            if (length <= root_bits) {
                @memcpy(table[filled..][0..filled], table[0..filled]);
                filled *= 2;
            }
            remaining = counts[length];
        }
    }

    var next_free = root_size;
    var sub_start: u32 = 0;
    var prefix: u32 = std.math.maxInt(u32);
    while (true) {
        if (code & (root_size - 1) != prefix) {
            prefix = code & (root_size - 1);
            sub_start = next_free;
            var sub_bits = length - root_bits;
            var space = remaining;
            while (space < @as(u32, 1) << @intCast(sub_bits)) {
                sub_bits += 1;
                space = space * 2 + counts[root_bits + sub_bits];
            }
            next_free += @as(u32, 1) << @intCast(sub_bits);
            if (next_free > table.len) return null;
            table[prefix] = special_flag | sub_flag | sub_start << 16 | sub_bits << 8 | root_bits;
        }
        const entry = withLength(symbols[sorted[index]], length);
        const step = @as(u32, 1) << @intCast(length - root_bits);
        var slot = sub_start + (code >> root_bits);
        while (slot < next_free) : (slot += step) table[slot] = entry;
        index += 1;
        if (index == used) return root_bits;
        code = nextCode(code, length);
        remaining -= 1;
        while (remaining == 0) {
            length += 1;
            remaining = counts[length];
        }
    }
}

const Tables = extern struct {
    litlen: [litlen_entries]Entry,
    distance: [distance_entries]Entry,
    litlen_root: u32,
};

const fixed_tables: Tables = blk: {
    @setEvalBranchQuota(200_000);
    var tables: Tables = .{ .litlen = @splat(invalid_entry), .distance = @splat(invalid_entry), .litlen_root = 0 };
    var lengths: [288]u8 = undefined;
    @memset(lengths[0..144], 8);
    @memset(lengths[144..256], 9);
    @memset(lengths[256..280], 7);
    @memset(lengths[280..288], 8);
    tables.litlen_root = buildTable(&tables.litlen, litlen_bits, litlen_full_from, &lengths, &litlen_symbols, false) orelse unreachable;
    _ = buildTable(&tables.distance, distance_bits, 0, &@as([32]u8, @splat(5)), &distance_symbols, false) orelse unreachable;
    break :blk tables;
};

inline fn lowBits(value: u64, count: u32) u64 {
    return value & ((@as(u64, 1) << @as(u6, @truncate(count))) -% 1);
}

inline fn lowMask(root: u32, largest: u32) u32 {
    return (@as(u32, 1) << @intCast(@min(root, largest))) - 1;
}

inline fn codeBits(entry: Entry) u32 {
    return entry >> 8 & 15;
}

inline fn allBits(entry: Entry) u32 {
    return entry & 31;
}

inline fn valueOf(entry: Entry, bits: u64) usize {
    return (entry >> 16) +% @as(usize, @truncate(lowBits(bits, allBits(entry)) >> @as(u6, @truncate(codeBits(entry)))));
}

const Bits = struct {
    buffer: u64,
    count: u32,
    in: usize,

    inline fn refillWide(self: *Bits, input: []const u8) void {
        self.buffer |= std.mem.readInt(u64, input[self.in..][0..8], .little) << @as(u6, @truncate(self.count));
        self.in += (63 -% self.count) >> 3 & 7;
        self.count |= 56;
    }

    inline fn refill(self: *Bits, input: []const u8) void {
        if (self.count >= 48) return;
        const left = input.len - self.in;
        if (left >= 8) return self.refillWide(input);
        if (left == 0) return;
        const word = if (input.len >= 8)
            std.mem.readInt(u64, input[input.len - 8 ..][0..8], .little) >> @intCast(64 - 8 * left)
        else word: {
            var word: u64 = 0;
            for (input[self.in..], 0..) |byte, i| word |= @as(u64, byte) << @intCast(8 * i);
            break :word word;
        };
        const taken = @min(left, (63 - self.count) >> 3);
        self.buffer = lowBits(self.buffer, self.count) | word << @intCast(self.count);
        self.in += taken;
        self.count += @intCast(8 * taken);
    }

    inline fn skip(self: *Bits, count: u32) void {
        self.buffer >>= @as(u6, @truncate(count));
        self.count -%= count;
    }
};

pub const Decoder = extern struct {
    input_position: u32 = 0,
    output_position: u32 = 0,
    output_floor: u32 = 0,
    phase: Phase = .zlib_header,
    bit_buffer: u64 = 0,
    bit_count: u32 = 0,
    final: u32 = 0,
    fixed: u32 = 0,
    stored_left: u32 = 0,
    litlen_count: u32 = 0,
    distance_count: u32 = 0,
    precode_count: u32 = 0,
    length_index: u32 = 0,
    precode_root: u32 = 0,
    checked_position: u32 = 0,
    checksum: u32 = 0,
    reserved: u32 = 0,
    lengths: [320]u8 = @splat(0),
    precode: [precode_entries]Entry = @splat(0),
    tables: Tables = .{ .litlen = @splat(0), .distance = @splat(0), .litlen_root = 0 },

    inline fn load(self: *const Decoder) Bits {
        return .{ .buffer = self.bit_buffer, .count = self.bit_count, .in = self.input_position };
    }

    inline fn store(self: *Decoder, bits: Bits) void {
        self.bit_buffer = lowBits(bits.buffer, bits.count);
        self.bit_count = bits.count;
        self.input_position = @intCast(bits.in);
    }

    fn need(self: *Decoder, input: []const u8, count: u32) bool {
        if (self.bit_count < count) {
            var bits = self.load();
            bits.refill(input);
            self.store(bits);
        }
        return self.bit_count >= count;
    }

    fn take(self: *Decoder, count: u6) u32 {
        const value: u32 = @intCast(self.bit_buffer & ((@as(u64, 1) << count) - 1));
        self.bit_buffer >>= count;
        self.bit_count -= count;
        return value;
    }

    fn fail(self: *Decoder) Status {
        self.phase = .failed;
        return .data_error;
    }

    pub fn run(self: *Decoder, input: []const u8, output: []u8) Status {
        self.checked_position = self.output_position;
        const status = self.advance(input, output);
        if (status != .data_error) self.check(output);
        return status;
    }

    fn check(self: *Decoder, output: []const u8) void {
        self.checksum = adler32(self.checksum, output[self.checked_position..self.output_position]);
        self.checked_position = self.output_position;
    }

    fn advance(self: *Decoder, input: []const u8, output: []u8) Status {
        if (self.input_position > input.len or self.output_position > output.len or self.output_floor > self.output_position or self.bit_count > 63) return self.fail();
        while (true) switch (self.phase) {
            .zlib_header => {
                if (!self.need(input, 16)) return .need_input;
                const method = self.take(8);
                const flags = self.take(8);
                if (method & 15 != 8 or method >> 4 > 7 or (method * 256 + flags) % 31 != 0 or flags & 32 != 0) return self.fail();
                self.checksum = 1;
                self.phase = .block_header;
            },
            .block_header => {
                if (self.final != 0) {
                    _ = self.take(@intCast(self.bit_count & 7));
                    self.phase = .trailer;
                    continue;
                }
                if (!self.need(input, 3)) return .need_input;
                self.final = self.take(1);
                switch (self.take(2)) {
                    0 => {
                        _ = self.take(@intCast(self.bit_count & 7));
                        self.phase = .stored_header;
                    },
                    1 => {
                        self.fixed = 1;
                        self.phase = .symbols;
                    },
                    2 => {
                        self.fixed = 0;
                        self.phase = .dynamic_counts;
                    },
                    else => return self.fail(),
                }
            },
            .stored_header => {
                if (!self.need(input, 32)) return .need_input;
                const length = self.take(16);
                if (length ^ self.take(16) != 0xffff) return self.fail();
                self.stored_left = length;
                self.phase = .stored_body;
            },
            .stored_body => {
                while (self.stored_left > 0 and self.bit_count >= 8) {
                    if (self.output_position == output.len) return .need_output;
                    output[self.output_position] = @intCast(self.take(8));
                    self.output_position += 1;
                    self.stored_left -= 1;
                }
                const count = @min(self.stored_left, input.len - self.input_position, output.len - self.output_position);
                @memcpy(output[self.output_position..][0..count], input[self.input_position..][0..count]);
                self.input_position += @intCast(count);
                self.output_position += @intCast(count);
                self.stored_left -= @intCast(count);
                if (self.stored_left > 0) return if (self.input_position == input.len) .need_input else .need_output;
                self.phase = .block_header;
            },
            .dynamic_counts => {
                if (!self.need(input, 14)) return .need_input;
                self.litlen_count = self.take(5) + 257;
                self.distance_count = self.take(5) + 1;
                self.precode_count = self.take(4) + 4;
                if (self.litlen_count > 286 or self.distance_count > 30) return self.fail();
                self.length_index = 0;
                @memset(self.lengths[0..19], 0);
                self.phase = .dynamic_precode;
            },
            .dynamic_precode => {
                while (self.length_index < self.precode_count) : (self.length_index += 1) {
                    if (!self.need(input, 3)) return .need_input;
                    self.lengths[precode_order[self.length_index]] = @intCast(self.take(3));
                }
                self.precode_root = buildTable(&self.precode, precode_bits, precode_bits, self.lengths[0..19], &precode_symbols, false) orelse return self.fail();
                self.length_index = 0;
                self.phase = .dynamic_lengths;
            },
            .dynamic_lengths => {
                if (self.readLengths(input)) |status| return if (status == .data_error) self.fail() else status;
                if (self.lengths[256] == 0) return self.fail();
                const total = self.litlen_count + self.distance_count;
                self.tables.litlen_root = buildTable(&self.tables.litlen, litlen_bits, litlen_full_from, self.lengths[0..self.litlen_count], &litlen_symbols, true) orelse return self.fail();
                _ = buildTable(&self.tables.distance, distance_bits, 0, self.lengths[self.litlen_count..total], &distance_symbols, true) orelse return self.fail();
                self.phase = .symbols;
            },
            .symbols => {
                const status = self.decode(input, output, if (self.fixed != 0) &fixed_tables else &self.tables);
                if (status) |value| return if (value == .data_error) self.fail() else value;
                self.phase = .block_header;
            },
            .trailer => {
                if (!self.need(input, 32)) return .need_input;
                self.check(output);
                if (@byteSwap(self.take(32)) != self.checksum) return self.fail();
                self.phase = .finished;
            },
            .finished => return .stream_end,
            .failed => return .data_error,
        };
    }

    fn readLengths(self: *Decoder, input: []const u8) ?Status {
        const total = self.litlen_count + self.distance_count;
        const mask = lowMask(self.precode_root, precode_bits);
        var bits = self.load();
        var index = self.length_index;
        defer {
            self.store(bits);
            self.length_index = index;
        }
        while (index < total) {
            if (bits.count < 14) bits.refill(input);
            const entry = self.precode[@intCast(bits.buffer & mask)];
            const length = allBits(entry);
            const symbol = entry >> 16;
            if (length > bits.count) return .need_input;
            if (symbol < 16) {
                bits.skip(length);
                self.lengths[index] = @intCast(symbol);
                index += 1;
                continue;
            }
            const extra: u32 = switch (symbol) {
                16 => 2,
                17 => 3,
                else => 7,
            };
            if (bits.count < length + extra) return .need_input;
            bits.skip(length);
            const repeat = @as(u32, @intCast(lowBits(bits.buffer, extra))) + @as(u32, if (symbol == 18) 11 else 3);
            bits.skip(extra);
            if (symbol == 16 and index == 0) return .data_error;
            if (repeat > total - index) return .data_error;
            const value = if (symbol == 16) self.lengths[index - 1] else 0;
            @memset(self.lengths[index..][0..repeat], value);
            index += repeat;
        }
        return null;
    }

    fn decode(self: *Decoder, input: []const u8, output: []u8, tables: *const Tables) ?Status {
        const litlen = &tables.litlen;
        const distances = &tables.distance;
        const litlen_mask = lowMask(tables.litlen_root, litlen_bits);
        var bits = self.load();
        var out: usize = self.output_position;
        const floor: usize = self.output_floor;
        defer {
            self.store(bits);
            self.output_position = @intCast(out);
        }

        if (input.len - bits.in >= fast_input and output.len - out >= copy_margin) {
            const outcome = if (tables.litlen_root == litlen_bits)
                decodeFast(true, &bits, input, output, &out, floor, tables)
            else
                decodeFast(false, &bits, input, output, &out, floor, tables);
            switch (outcome) {
                .more => {},
                .block_end => return null,
                .invalid => return .data_error,
            }
        }

        while (true) {
            if (output.len - out < copy_margin) return .need_output;
            bits.refill(input);
            var entry = litlen[@intCast(bits.buffer & litlen_mask)];
            if (entry & sub_flag != 0 and entry & literal_flag == 0 and entry & special_flag != 0) entry = litlen[(entry >> 16) + @as(usize, @intCast(lowBits(bits.buffer >> litlen_bits, codeBits(entry))))];
            if (codeBits(entry) > bits.count) return .need_input;
            if (entry & literal_flag != 0) {
                bits.skip(allBits(entry));
                output[out] = @truncate(entry >> 16);
                out += 1;
                continue;
            }
            if (entry & special_flag != 0) {
                if (entry & end_flag == 0) return .data_error;
                bits.skip(allBits(entry));
                return null;
            }
            if (allBits(entry) > bits.count) return .need_input;
            var ahead = bits;
            const length = valueOf(entry, ahead.buffer);
            ahead.skip(allBits(entry));
            var offset = distances[@intCast(ahead.buffer & distance_mask)];
            if (offset & sub_flag != 0 and offset & special_flag != 0) offset = distances[(offset >> 16) + @as(usize, @intCast(lowBits(ahead.buffer >> distance_bits, codeBits(offset))))];
            if (codeBits(offset) > ahead.count) return .need_input;
            if (offset & special_flag != 0) return .data_error;
            if (allBits(offset) > ahead.count) return .need_input;
            const distance = valueOf(offset, ahead.buffer);
            if (distance > out - floor) return .data_error;
            ahead.skip(allBits(offset));
            bits = ahead;
            copy(output, out, distance, length);
            out += length;
        }
    }
};

const Outcome = enum { more, block_end, invalid };

inline fn shift(value: u64, count: u32) u64 {
    return value >> @as(u6, @truncate(count));
}

inline fn lookup(table: [*]const Entry, buffer: u64, mask: u32) Entry {
    return table[@as(u32, @truncate(buffer)) & mask];
}

inline fn valueFast(entry: Entry, buffer: u64) u32 {
    const mask = (@as(u32, 1) << @as(u5, @truncate(entry))) -% 1;
    return (entry >> 16) +% ((@as(u32, @truncate(buffer)) & mask) >> @as(u5, @truncate(entry >> 8)));
}

inline fn move(comptime size: usize, target: [*]u8, source: [*]const u8) void {
    target[0..size].* = source[0..size].*;
}

noinline fn decodeFast(comptime full: bool, bits: *Bits, input: []const u8, output: []u8, position: *usize, floor: usize, tables: *const Tables) Outcome {
    @setRuntimeSafety(false);
    const litlen = &tables.litlen;
    const distances = &tables.distance;
    const litlen_mask: u32 = if (full) (1 << litlen_bits) - 1 else lowMask(tables.litlen_root, litlen_bits);
    const last_in = input.ptr + (input.len - fast_input);
    const last_out = output.ptr + (output.len - copy_margin);
    const first_out = output.ptr + floor;
    var in = input.ptr + bits.in;
    var out = output.ptr + position.*;
    var buffer = bits.buffer;
    var count = bits.count;
    defer {
        bits.in = in - input.ptr;
        bits.buffer = buffer;
        bits.count = count & 63;
        position.* = out - output.ptr;
    }

    buffer |= std.mem.readInt(u64, in[0..8], .little) << @as(u6, @truncate(count));
    in += (63 -% count) >> 3 & 7;
    count |= 56;
    var entry = lookup(litlen, buffer, litlen_mask);

    while (@intFromPtr(in) <= @intFromPtr(last_in) and @intFromPtr(out) <= @intFromPtr(last_out)) {
        if (entry & literal_flag != 0) {
            out[0] = @truncate(entry >> 16);
            out += 1;
            buffer = shift(buffer, entry);
            count -%= entry;
            entry = lookup(litlen, buffer, litlen_mask);
            if (entry & literal_flag != 0) {
                out[0] = @truncate(entry >> 16);
                out += 1;
                buffer = shift(buffer, entry);
                count -%= entry;
                entry = lookup(litlen, buffer, litlen_mask);
                if (entry & literal_flag != 0) {
                    out[0] = @truncate(entry >> 16);
                    out += 1;
                    buffer = shift(buffer, entry);
                    count -%= entry;
                    buffer |= std.mem.readInt(u64, in[0..8], .little) << @as(u6, @truncate(count));
                    in += (63 -% count) >> 3 & 7;
                    count |= 56;
                    entry = lookup(litlen, buffer, litlen_mask);
                    continue;
                }
            }
        }
        if (entry & special_flag != 0) {
            @branchHint(.unlikely);
            if (entry & sub_flag != 0) entry = subEntry(litlen, entry, buffer, litlen_bits);
            if (entry & literal_flag != 0) {
                out[0] = @truncate(entry >> 16);
                out += 1;
                buffer = shift(buffer, entry);
                count -%= entry;
                buffer |= std.mem.readInt(u64, in[0..8], .little) << @as(u6, @truncate(count));
                in += (63 -% count) >> 3 & 7;
                count |= 56;
                entry = lookup(litlen, buffer, litlen_mask);
                continue;
            }
            if (entry & special_flag != 0) {
                if (entry & end_flag == 0) return .invalid;
                buffer = shift(buffer, entry);
                count -%= entry;
                return .block_end;
            }
        }
        const length = valueFast(entry, buffer);
        buffer = shift(buffer, entry);
        count -%= entry;
        if (@as(u6, @truncate(count)) < 28) {
            @branchHint(.unlikely);
            buffer |= std.mem.readInt(u64, in[0..8], .little) << @as(u6, @truncate(count));
            in += (63 -% count) >> 3 & 7;
            count |= 56;
        }
        var offset = lookup(distances, buffer, distance_mask);
        if (offset & special_flag != 0) {
            @branchHint(.unlikely);
            if (offset & sub_flag != 0) offset = subEntry(distances, offset, buffer, distance_bits);
            if (offset & special_flag != 0) return .invalid;
        }
        const distance: usize = valueFast(offset, buffer);
        buffer = shift(buffer, offset);
        if (distance > @intFromPtr(out) - @intFromPtr(first_out)) {
            @branchHint(.cold);
            return .invalid;
        }
        count -%= offset;
        buffer |= std.mem.readInt(u64, in[0..8], .little) << @as(u6, @truncate(count));
        in += (63 -% count) >> 3 & 7;
        count |= 56;
        entry = lookup(litlen, buffer, litlen_mask);

        var target = out;
        var source: [*]const u8 = out - distance;
        out += length;
        if (distance >= wide) {
            move(wide, target, source);
            move(wide, target + wide, source + wide);
            if (length > 2 * wide) {
                @branchHint(.unlikely);
                while (true) {
                    target += 2 * wide;
                    source += 2 * wide;
                    move(wide, target, source);
                    move(wide, target + wide, source + wide);
                    if (@intFromPtr(target) + 2 * wide >= @intFromPtr(out)) break;
                }
            }
        } else if (distance == 1) {
            @branchHint(.unlikely);
            @memset(target[0..length], source[0]);
        } else {
            for (target[0..length], source[0..length]) |*to, *from| to.* = from.*;
        }
    }
    return .more;
}

fn subEntry(table: []const Entry, entry: Entry, buffer: u64, root_bits: u6) Entry {
    @setRuntimeSafety(true);
    return table[(entry >> 16) + @as(usize, @intCast(lowBits(buffer >> root_bits, codeBits(entry))))];
}

inline fn copy(output: []u8, out: usize, distance: usize, length: usize) void {
    const target = output[out..][0 .. max_match + 2 * wide];
    const source = output[out - distance ..][0 .. max_match + 2 * wide];
    if (distance >= wide) {
        target[0..wide].* = source[0..wide].*;
        target[wide..][0..wide].* = source[wide..][0..wide].*;
        if (length > 2 * wide) {
            var copied: usize = 2 * wide;
            while (copied < @min(length, max_match)) : (copied += wide) target[copied..][0..wide].* = source[copied..][0..wide].*;
        }
    } else if (distance >= 8) {
        var copied: usize = 0;
        while (copied < length) : (copied += 8) target[copied..][0..8].* = source[copied..][0..8].*;
    } else if (distance == 1) {
        @memset(target[0..length], source[0]);
    } else {
        for (target[0..length], source[0..length]) |*to, *from| to.* = from.*;
    }
}

const checksum_lanes = 32;
const checksum_block = 4096;

fn adler32(start: u32, data: []const u8) u32 {
    const Wide = @Vector(checksum_lanes, u16);
    const Sums = @Vector(checksum_lanes / 4, u32);
    var low = start & 0xffff;
    var high = start >> 16;
    var rest = data;
    while (rest.len >= checksum_lanes) {
        const size = @min(rest.len, checksum_block) & ~@as(usize, checksum_lanes - 1);
        const block = rest[0..size];
        var columns: Wide = @splat(0);
        var sums: Sums = @splat(0);
        var before: Sums = @splat(0);
        var index: usize = 0;
        while (index < size) : (index += checksum_lanes) {
            const bytes: @Vector(checksum_lanes, u8) = block[index..][0..checksum_lanes].*;
            before +%= sums;
            sums +%= quarterSums(bytes);
            columns +%= bytes;
        }
        const weights: @Vector(checksum_lanes, u32) = comptime blk: {
            var values: [checksum_lanes]u32 = undefined;
            for (&values, 0..) |*value, lane| value.* = checksum_lanes - lane;
            break :blk values;
        };
        high += low * @as(u32, @intCast(size)) + checksum_lanes * @reduce(.Add, before) + @reduce(.Add, @as(@Vector(checksum_lanes, u32), columns) * weights);
        low += @reduce(.Add, sums);
        low %= 65521;
        high %= 65521;
        rest = rest[size..];
    }
    for (rest) |byte| {
        low += byte;
        high += low;
    }
    return (high % 65521) << 16 | low % 65521;
}

inline fn quarterSums(bytes: @Vector(checksum_lanes, u8)) @Vector(checksum_lanes / 4, u32) {
    const Pair = @Vector(checksum_lanes / 2, u16);
    const Quad = @Vector(checksum_lanes / 4, u32);
    const pairs: Pair = @bitCast(bytes);
    const halves = (pairs & @as(Pair, @splat(255))) +% (pairs >> @splat(8));
    const quads: Quad = @bitCast(halves);
    return (quads & @as(Quad, @splat(65535))) +% (quads >> @splat(16));
}
