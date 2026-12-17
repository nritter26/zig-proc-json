const std = @import("std");

pub const SysInfo = struct {
    // Backing buffers. SysInfo is heap-allocated by main() so the ~105 KB
    // doesn't blow the stack frame
    meminfo_buf:   [8  * 1024]u8 = undefined,  // /proc/meminfo  ~1.5–2 KB
    stat_buf:      [64 * 1024]u8 = undefined,  // /proc/stat     ~80 B/core
    uptime_buf:    [256]u8       = undefined,  // /proc/uptime   ~20 B
    diskstats_buf: [32 * 1024]u8 = undefined,  // /proc/diskstats ~100 B/disk
    loadavg_buf:   [256]u8       = undefined,  // /proc/loadavg  ~30 B

    // Populated byte counts Slices are derived through accessors rather than
    // stored, so SysInfo has no interior pointers and can safely be copied or
    // moved
    meminfo_len:   usize = 0,
    stat_len:      usize = 0,
    uptime_len:    usize = 0,
    diskstats_len: usize = 0,
    loadavg_len:   usize = 0,

    // Awww Me want procfs lib but zig no got YET... me so sad :(

    pub fn refresh(self: *SysInfo, io: std.Io) !void {
        const dir = std.Io.Dir.cwd();
        self.meminfo_len   = (try dir.readFile(io, "/proc/meminfo",   &self.meminfo_buf)).len;
        self.stat_len      = (try dir.readFile(io, "/proc/stat",      &self.stat_buf)).len;
        self.uptime_len    = (try dir.readFile(io, "/proc/uptime",    &self.uptime_buf)).len;
        self.diskstats_len = (try dir.readFile(io, "/proc/diskstats", &self.diskstats_buf)).len;
        self.loadavg_len   = (try dir.readFile(io, "/proc/loadavg",   &self.loadavg_buf)).len;
    }

    pub fn meminfo(self: *const SysInfo) []const u8   { return self.meminfo_buf[0..self.meminfo_len]; }
    pub fn stat(self: *const SysInfo) []const u8      { return self.stat_buf[0..self.stat_len]; }
    pub fn uptime(self: *const SysInfo) []const u8    { return self.uptime_buf[0..self.uptime_len]; }
    pub fn diskstats(self: *const SysInfo) []const u8 { return self.diskstats_buf[0..self.diskstats_len]; }
    pub fn loadavg(self: *const SysInfo) []const u8   { return self.loadavg_buf[0..self.loadavg_len]; }

    pub fn toJsonBuf(self: *const SysInfo, out_buf: []u8) ![]const u8 {
        var writer: std.Io.Writer = .fixed(out_buf);
        var stringify: std.json.Stringify = .{
            .writer = &writer,
            .options = .{},
        };

        try stringify.write(.{
            .meminfo   = self.meminfo(),
                            .stat      = self.stat(),
                            .uptime    = self.uptime(),
                            .diskstats = self.diskstats(),
                            .loadavg   = self.loadavg(),
        });

        return writer.buffered();
    }
};

pub fn main(init: std.process.Init) !void {
    const info = try init.gpa.create(SysInfo);
    defer init.gpa.destroy(info);
    info.* = .{};

    try info.refresh(init.io);

    // Raw sources total ~105 KB. JSON escaping (each '\n' becomes "\\n", each
    // '"' becomes "\\\"") roughly doubles newline-heavy /proc text, so 256 KB
    // leaves comfortable headroom
    const json_buf = try init.gpa.alloc(u8, 256 * 1024);
    defer init.gpa.free(json_buf);

    const json = try info.toJsonBuf(json_buf);

    std.debug.print("{s}\n", .{json});
}
