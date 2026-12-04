const c = @cImport({
    @cInclude("mpris_bus.h");
    @cInclude("stdio.h");
    @cInclude("unistd.h");
});

fn snapshot(_: ?*anyopaque, out: [*c]c.struct_media_snapshot) callconv(.c) void {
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

fn command(_: ?*anyopaque, cmd: [*c]const u8, to: f64) callconv(.c) c_int {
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
