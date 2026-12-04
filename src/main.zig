const std = @import("std");
const player = @import("player.zig");
const framing = @import("native_messaging.zig");
const c = @import("mpris.zig").c;
const a = std.heap.page_allocator;

fn micros(seconds: f64) i64 {
    return @intFromFloat(@min(@max(seconds * 1e6, 0), 9e18));
}

const Tab = struct {
    state: player.Player,
    service: c.struct_media_service,
    identity: []u8,
    track: [128:0]u8 = undefined,

    fn snapshot(ctx: ?*anyopaque, out: *c.struct_media_snapshot) callconv(.c) void {
        const self: *Tab = @ptrCast(@alignCast(ctx.?));
        const s = self.state.message.parsed.value;
        const track = std.fmt.bufPrint(&self.track, "/org/mpris/MediaPlayer2/{s}/tab{d}/t{d}", .{ std.mem.span(c.media_browser()), s.id, self.state.track }) catch unreachable;
        self.track[track.len] = 0;
        out.* = .{
            .identity = @ptrCast(self.identity.ptr),
            .desktop = c.media_browser(),
            .track = @ptrCast(track.ptr),
            .title = if (s.title.len > 0) s.title.ptr else @as([*:0]const u8, @ptrCast(self.identity.ptr)),
            .url = s.url.ptr,
            .artist = if (s.artist.len > 0) s.artist.ptr else s.site.ptr,
            .album = s.album.ptr,
            .art = s.art.ptr,
            .playing = @intFromBool(s.playing),
            .next = @intFromBool(s.canNext),
            .previous = @intFromBool(s.canPrev),
            .seekable = @intFromBool(s.canSeek),
            .position = micros(self.state.position(c.media_now())),
            .duration = micros(s.duration),
            .rate = s.rate,
        };
    }

    fn command(ctx: ?*anyopaque, cmd: [*:0]const u8, to: f64) callconv(.c) c_int {
        const self: *Tab = @ptrCast(@alignCast(ctx.?));
        const id = self.state.message.parsed.value.id;
        var buffer: [256]u8 = undefined;
        const json = std.fmt.bufPrint(buffer[4..], "{{\"id\":{d},\"cmd\":\"{s}\",\"to\":{d}}}", .{ id, std.mem.span(cmd), to }) catch return -5;
        const header = framing.encodeHeader(json.len) catch return -5;
        buffer[0..4].* = header;
        return c.media_write(&buffer, @intCast(json.len + 4));
    }

    fn close(self: *Tab) void {
        c.media_close(&self.service);
        self.state.message.deinit();
        a.free(self.identity);
        a.destroy(self);
    }
};

const Host = struct {
    tabs: std.AutoHashMapUnmanaged(u32, *Tab) = .empty,
    nonce: u64,

    fn deinit(self: *Host) void {
        var it = self.tabs.valueIterator();
        while (it.next()) |tab| tab.*.close();
        self.tabs.deinit(a);
    }

    fn uniqueIdentity(self: *Host, base: []const u8) ![]u8 {
        var suffix: usize = 1;
        while (true) : (suffix += 1) {
            const candidate = if (suffix == 1) try a.dupe(u8, base) else try std.fmt.allocPrint(a, "{s} ({d})", .{ base, suffix });
            defer a.free(candidate);
            var used = false;
            var it = self.tabs.valueIterator();
            while (it.next()) |tab| {
                const identity = tab.*.identity;
                if (std.mem.eql(u8, candidate, identity[0 .. identity.len - 1])) {
                    used = true;
                    break;
                }
            }
            if (used) continue;
            const identity = try a.alloc(u8, candidate.len + 1);
            @memcpy(identity[0..candidate.len], candidate);
            identity[candidate.len] = 0;
            return identity;
        }
    }

    fn apply(self: *Host, message: player.Message) !void {
        const s = message.parsed.value;
        if (std.mem.eql(u8, s.type, "remove")) {
            defer message.deinit();
            if (self.tabs.fetchRemove(s.id)) |entry| entry.value.close();
            return;
        }
        if (self.tabs.get(s.id)) |tab| {
            const old = tab.state.message.parsed.value;
            var mask: c_uint = 0;
            if (old.playing != s.playing) mask |= 1;
            if (!std.mem.eql(u8, old.title, s.title) or !std.mem.eql(u8, old.url, s.url) or !std.mem.eql(u8, old.artist, s.artist) or !std.mem.eql(u8, old.album, s.album) or !std.mem.eql(u8, old.art, s.art) or !std.mem.eql(u8, old.site, s.site) or old.duration != s.duration) mask |= 2;
            if (old.canNext != s.canNext) mask |= 4;
            if (old.canPrev != s.canPrev) mask |= 8;
            if (old.canSeek != s.canSeek) mask |= 16;
            if (old.rate != s.rate) mask |= 32;
            const seeked = s.seeked;
            tab.state.replace(message, c.media_now());
            if (c.media_changed(&tab.service, mask, @intFromBool(seeked), micros(tab.state.position(c.media_now()))) < 0) {
                if (self.tabs.fetchRemove(s.id)) |entry| entry.value.close();
                return error.BusSignal;
            }
            return;
        }
        errdefer message.deinit();
        if (self.tabs.count() >= 256) return error.PlayerLimit;
        const tab = try a.create(Tab);
        errdefer a.destroy(tab);
        const identity_text = if (s.site.len > 0) s.site else std.mem.span(c.media_browser());
        const identity = try self.uniqueIdentity(identity_text);
        errdefer a.free(identity);
        tab.* = .{
            .state = .{ .message = message, .updated_us = c.media_now() },
            .identity = identity,
            .service = .{ .bus = null, .context = tab, .snapshot = Tab.snapshot, .command = Tab.command },
        };
        var name_buffer: [128]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buffer, "org.mpris.MediaPlayer2.{s}.instance{x}.tab{d}", .{ std.mem.span(c.media_browser()), self.nonce, s.id });
        name_buffer[name.len] = 0;
        if (c.media_open(&tab.service, @ptrCast(name.ptr)) < 0) return error.BusRegistration;
        errdefer c.media_close(&tab.service);
        try self.tabs.put(a, s.id, tab);
    }

    fn run(self: *Host) !void {
        const buffer = try a.alloc(u8, framing.max_message);
        defer a.free(buffer);
        var header: framing.Header = undefined;
        var used: usize = 0;
        var length: usize = 0;
        while (true) {
            var services: [256]*c.struct_media_service = undefined;
            var ids: [256]u32 = undefined;
            var count: usize = 0;
            var it = self.tabs.iterator();
            while (it.next()) |entry| {
                services[count] = &entry.value_ptr.*.service;
                ids[count] = entry.key_ptr.*;
                count += 1;
            }
            var failed_index: c_uint = 0;
            const ready = c.media_poll(&services, @intCast(count), &failed_index);
            if (ready == 2) {
                if (self.tabs.fetchRemove(ids[@intCast(failed_index)])) |entry| entry.value.close();
                _ = c.report_error("D-Bus player connection lost");
                continue;
            }
            if (ready < 0) return error.BusPoll;
            if (ready == 0) continue;
            const target = if (length == 0) header[used..] else buffer[used..length];
            const n = c.media_read(target.ptr, @intCast(target.len));
            if (n < 0) return error.NativeRead;
            if (n == 0) {
                if (used != 0 or length != 0) return error.TruncatedFrame;
                return;
            }
            used += @intCast(n);
            if (length == 0 and used == header.len) {
                length = try framing.decodeHeader(header);
                used = 0;
            } else if (length != 0 and used == length) {
                const msg = player.Message.parse(a, buffer[0..length]) catch {
                    length = 0;
                    used = 0;
                    continue;
                };
                length = 0;
                used = 0;
                self.apply(msg) catch |err| {
                    _ = c.report_error(@errorName(err).ptr);
                };
            }
        }
    }
};

pub fn main() !void {
    var nonce: u64 = undefined;
    if (c.media_init(&nonce) < 0) return error.Random;
    var host: Host = .{ .nonce = nonce };
    defer host.deinit();
    try host.run();
}
