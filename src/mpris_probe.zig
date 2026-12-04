const c = struct {
    const Bus = opaque {};
    const struct_media_snapshot = extern struct {
        identity: [*:0]const u8,
        desktop: [*:0]const u8,
        track: [*:0]const u8,
        title: [*:0]const u8,
        url: [*:0]const u8,
        artist: [*:0]const u8,
        album: [*:0]const u8,
        art: [*:0]const u8,
        playing: c_int,
        next: c_int,
        previous: c_int,
        seekable: c_int,
        position: i64,
        duration: i64,
        rate: f64,
    };
    const struct_media_service = extern struct {
        bus: ?*Bus,
        context: ?*anyopaque,
        snapshot: *const fn (?*anyopaque, *struct_media_snapshot) callconv(.c) void,
        command: *const fn (?*anyopaque, [*:0]const u8, f64) callconv(.c) c_int,
    };
    extern fn media_open(*struct_media_service, [*:0]const u8) c_int;
    extern fn media_close(*struct_media_service) void;
    extern fn sd_bus_process(?*Bus, ?*?*anyopaque) c_int;
    extern fn sd_bus_wait(?*Bus, u64) c_int;
    extern "c" fn printf([*:0]const u8, ...) c_int;
    extern "c" fn puts([*:0]const u8) c_int;
    extern "c" fn fflush(?*anyopaque) c_int;
};

fn snapshot(_: ?*anyopaque, out: *c.struct_media_snapshot) callconv(.c) void {
    out.* = .{
        .identity = "RediWM Probe",
        .desktop = "firefox",
        .track = "/org/mpris/MediaPlayer2/probe/t1",
        .title = "Native MPRIS test",
        .url = "https://example.com/",
        .artist = "RediWM",
        .album = "Integration test",
        .art = "",
        .playing = 0,
        .next = 1,
        .previous = 1,
        .seekable = 1,
        .position = 5000000,
        .duration = 120000000,
        .rate = 1,
    };
}

fn command(_: ?*anyopaque, cmd: [*:0]const u8, to: f64) callconv(.c) c_int {
    _ = c.printf("command=%s to=%.3f\n", cmd, to);
    _ = c.fflush(null);
    return 0;
}

pub fn main() !void {
    var service: c.struct_media_service = .{
        .bus = null,
        .context = null,
        .snapshot = snapshot,
        .command = command,
    };
    if (c.media_open(&service, "org.mpris.MediaPlayer2.rediwm_probe") < 0) return error.BusRegistration;
    defer c.media_close(&service);
    _ = c.puts("RediWM MPRIS probe ready");
    _ = c.fflush(null);
    while (true) {
        const result = c.sd_bus_process(service.bus, null);
        if (result < 0) return error.BusProcess;
        if (result > 0) continue;
        if (c.sd_bus_wait(service.bus, ~@as(u64, 0)) < 0) return error.BusWait;
    }
}
