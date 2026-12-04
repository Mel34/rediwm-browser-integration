pub const c = struct {
    pub const Bus = opaque {};
    pub const struct_media_snapshot = extern struct {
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
    pub const struct_media_service = extern struct {
        bus: ?*Bus,
        context: ?*anyopaque,
        snapshot: *const fn (?*anyopaque, *struct_media_snapshot) callconv(.c) void,
        command: *const fn (?*anyopaque, [*:0]const u8, f64) callconv(.c) c_int,
    };
    pub extern fn media_open(*struct_media_service, [*:0]const u8) c_int;
    pub extern fn media_close(*struct_media_service) void;
    pub extern fn sd_bus_process(?*Bus, ?*?*anyopaque) c_int;
    pub extern fn sd_bus_wait(?*Bus, u64) c_int;
    pub extern "c" fn printf([*:0]const u8, ...) c_int;
    pub extern "c" fn puts([*:0]const u8) c_int;
    pub extern "c" fn fflush(?*anyopaque) c_int;
    pub extern fn report_error([*:0]const u8) c_int;
    pub extern fn media_browser() [*:0]const u8;
    pub extern fn media_now() u64;
    pub extern fn media_init(*u64) c_int;
    pub extern fn media_poll([*]*struct_media_service, c_uint, *c_uint) c_int;
    pub extern fn media_read([*]u8, c_uint) c_int;
    pub extern fn media_write([*]const u8, c_uint) c_int;
    pub extern fn media_changed(*struct_media_service, c_uint, c_int, i64) c_int;
};
