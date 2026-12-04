const std = @import("std");
const builtin = @import("builtin");

pub const max_message: usize = 1024 * 1024;
pub const Header = [4]u8;

pub fn decodeHeader(header: Header) error{InvalidLength}!usize {
    const length = std.mem.readInt(u32, &header, builtin.cpu.arch.endian());
    if (length == 0 or length > max_message) return error.InvalidLength;
    return @intCast(length);
}

pub fn encodeHeader(length: usize) error{InvalidLength}!Header {
    if (length == 0 or length > max_message) return error.InvalidLength;
    var header: Header = undefined;
    std.mem.writeInt(u32, &header, @intCast(length), builtin.cpu.arch.endian());
    return header;
}

test "native endian framing round trip" {
    for ([_]usize{ 1, 256, max_message }) |length| {
        try std.testing.expectEqual(length, try decodeHeader(try encodeHeader(length)));
    }
}

test "reject empty and oversized frames" {
    try std.testing.expectError(error.InvalidLength, encodeHeader(0));
    try std.testing.expectError(error.InvalidLength, encodeHeader(max_message + 1));
    try std.testing.expectError(error.InvalidLength, decodeHeader(.{ 0, 0, 0, 0 }));
    try std.testing.expectError(error.InvalidLength, decodeHeader(.{ 255, 255, 255, 255 }));
}
