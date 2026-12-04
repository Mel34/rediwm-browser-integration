const std = @import("std");
const framing = @import("native_messaging.zig");
const Allocator = std.mem.Allocator;

pub const State = struct {
    type: []const u8,
    id: u32,
    title: [:0]const u8 = "",
    url: [:0]const u8 = "",
    site: [:0]const u8 = "",
    artist: [:0]const u8 = "",
    album: [:0]const u8 = "",
    art: [:0]const u8 = "",
    playing: bool = false,
    position: f64 = 0,
    duration: f64 = 0,
    rate: f64 = 1,
    canNext: bool = false,
    canPrev: bool = false,
    canSeek: bool = false,
    seeked: bool = false,
};

pub const Message = struct {
    parsed: std.json.Parsed(State),

    pub fn parse(allocator: Allocator, bytes: []const u8) !Message {
        if (bytes.len == 0 or bytes.len > framing.max_message) return error.InvalidLength;
        // Require an integer token, not a quoted or fractional tab ID.
        const raw = try std.json.parseFromSlice(std.json.Value, allocator, bytes, .{});
        defer raw.deinit();
        if (raw.value != .object) return error.InvalidMessage;
        const id = raw.value.object.get("id") orelse return error.InvalidMessage;
        if (id != .integer or id.integer < 0 or id.integer > std.math.maxInt(u32)) return error.InvalidMessage;
        const parsed = try std.json.parseFromSlice(State, allocator, bytes, .{
            .allocate = .alloc_always,
            .ignore_unknown_fields = true,
        });
        errdefer parsed.deinit();
        const s = parsed.value;
        if (!std.mem.eql(u8, s.type, "update") and !std.mem.eql(u8, s.type, "remove")) return error.InvalidMessage;
        for ([_][]const u8{ s.title, s.url, s.site, s.artist, s.album, s.art }) |field| {
            if (std.mem.indexOfScalar(u8, field, 0) != null or !std.unicode.utf8ValidateSlice(field)) return error.InvalidMessage;
        }
        for ([_]f64{ s.position, s.duration, s.rate }) |number| {
            if (!std.math.isFinite(number) or number < 0 or number > 1e12) return error.InvalidMessage;
        }
        if (s.rate == 0) return error.InvalidMessage;
        return .{ .parsed = parsed };
    }

    pub fn deinit(self: Message) void {
        self.parsed.deinit();
    }
};

pub const Player = struct {
    message: Message,
    updated_us: u64,
    track: u64 = 1,

    pub fn position(self: *const Player, now_us: u64) f64 {
        const s = self.message.parsed.value;
        const elapsed: f64 = @floatFromInt(now_us -| self.updated_us);
        const pos = s.position + if (s.playing) elapsed / 1e6 * s.rate else 0;
        return if (s.duration > 0) @min(pos, s.duration) else pos;
    }

    pub fn replace(self: *Player, message: Message, now_us: u64) void {
        const old = self.message.parsed.value;
        const new = message.parsed.value;
        if (!std.mem.eql(u8, old.title, new.title) or !std.mem.eql(u8, old.url, new.url)) self.track +%= 1;
        self.message.deinit();
        self.message = message;
        self.updated_us = now_us;
    }
};

pub const Registry = struct {
    allocator: Allocator,
    players: std.AutoHashMapUnmanaged(u32, *Player) = .empty,

    pub fn deinit(self: *Registry) void {
        var it = self.players.valueIterator();
        while (it.next()) |entry| {
            entry.*.message.deinit();
            self.allocator.destroy(entry.*);
        }
        self.players.deinit(self.allocator);
    }

    // Takes ownership of message even on error. Player addresses remain stable.
    pub fn apply(self: *Registry, message: Message, now_us: u64) !void {
        const s = message.parsed.value;
        if (std.mem.eql(u8, s.type, "remove")) {
            defer message.deinit();
            if (self.players.fetchRemove(s.id)) |entry| {
                entry.value.message.deinit();
                self.allocator.destroy(entry.value);
            }
            return;
        }
        if (self.players.get(s.id)) |player| {
            player.replace(message, now_us);
            return;
        }
        errdefer message.deinit();
        if (self.players.count() >= 256) return error.PlayerLimit;
        const player = try self.allocator.create(Player);
        errdefer self.allocator.destroy(player);
        player.* = .{ .message = message, .updated_us = now_us };
        try self.players.put(self.allocator, s.id, player);
    }
};

test "reject malformed messages and invalid ids" {
    for ([_][]const u8{ "{}", "[]", "{", "{\"type\":\"update\",\"id\":-1}", "{\"type\":\"update\",\"id\":\"1\"}", "{\"type\":\"update\",\"id\":1.5}", "{\"type\":\"other\",\"id\":1}" }) |bytes| {
        if (Message.parse(std.testing.allocator, bytes)) |msg| {
            msg.deinit();
            return error.UnexpectedSuccess;
        } else |_| {}
    }
}

test "registry owns metadata, replaces state and removes tabs" {
    const a = std.testing.allocator;
    var registry: Registry = .{ .allocator = a };
    defer registry.deinit();
    const bytes = try a.dupe(u8, "{\"type\":\"update\",\"id\":7,\"title\":\"First\",\"playing\":true,\"position\":3,\"duration\":10}");
    const message = Message.parse(a, bytes) catch |err| {
        a.free(bytes);
        return err;
    };
    a.free(bytes);
    try registry.apply(message, 1000000);
    const player = registry.players.get(7).?;
    try std.testing.expectEqualStrings("First", player.message.parsed.value.title);
    try std.testing.expectEqual(@as(f64, 5), player.position(3000000));
    try std.testing.expectEqual(@as(f64, 10), player.position(20000000));
    try registry.apply(try Message.parse(a, "{\"type\":\"update\",\"id\":7,\"title\":\"Second\",\"position\":4}"), 3000000);
    try std.testing.expectEqual(player, registry.players.get(7).?);
    try std.testing.expectEqual(@as(u64, 2), player.track);
    try std.testing.expectEqual(@as(f64, 4), player.position(9000000));
    try registry.apply(try Message.parse(a, "{\"type\":\"remove\",\"id\":7}"), 9000000);
    try std.testing.expectEqual(@as(usize, 0), registry.players.count());
}
