const std = @import("std");

// glibc, 64-bit Linux layout
const StatVfs = extern struct {
    bsize: c_ulong,
    frsize: c_ulong,
    blocks: u64,
    bfree: u64,
    bavail: u64,
    files: u64,
    ffree: u64,
    favail: u64,
    fsid: c_ulong,
    flag: c_ulong,
    namemax: c_ulong,
    spare: [6]c_int,
};

extern "c" fn statvfs(path: [*:0]const u8, buf: *StatVfs) c_int;

pub const Disk = struct { total: u64 = 0, avail: u64 = 0 };

/// Reads a whole file into buf A full buffer counts as truncated
fn readInto(io: std.Io, path: []const u8, buf: []u8) ![]u8 {
    const data = try std.Io.Dir.cwd().readFile(io, path, buf);
    if (data.len == buf.len) return error.Truncated;
    return data;
}

/// Returns null when there is no sensor
fn readTemp(io: std.Io) ?i64 {
    var buf: [32]u8 = undefined;
    const data = readInto(io, "/sys/class/thermal/thermal_zone0/temp", &buf) catch return null;
    return std.fmt.parseInt(i64, std.mem.trim(u8, data, " \n"), 10) catch null;
}

fn diskSpace(path: [*:0]const u8) !Disk {
    var s: StatVfs = undefined;
    if (statvfs(path, &s) != 0) return error.StatvfsFailed;
    return .{ .total = s.blocks * s.frsize, .avail = s.bavail * s.frsize };
}

fn memValue(text: []const u8, key: []const u8) ?u64 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var parts = std.mem.tokenizeScalar(u8, line, ' ');
        const name = parts.next() orelse continue;
        if (!std.mem.eql(u8, name, key)) continue;
        const value = parts.next() orelse return null;
        return std.fmt.parseInt(u64, value, 10) catch null;
    }
    return null;
}

pub const SysInfo = struct {
    // | Backing buffers | lengths are stored instead of slices, so the struct
    // has no interior pointers and is safe to copy
    meminfo_buf:  [8 * 1024] u8 = undefined,
    uptime_buf:   [256]      u8 = undefined,
    network_buf:  [8 * 1024] u8 = undefined,
    hostname_buf: [256]      u8 = undefined,
    pressure_buf: [256]      u8 = undefined,
    loadavg_buf:  [256]      u8 = undefined,

    meminfo_len:  usize = 0,
    uptime_len:   usize = 0,
    network_len:  usize = 0,
    hostname_len: usize = 0,
    pressure_len: usize = 0,
    loadavg_len:  usize = 0,

    disk:         Disk = .{},
    temp_milli_c: ?i64 = null,

    pub fn refresh(self: *SysInfo, io: std.Io) !void {
        self.meminfo_len  = (try readInto(io, "/proc/meminfo", &self.meminfo_buf)).len;
        self.uptime_len   = (try readInto(io, "/proc/uptime", &self.uptime_buf)).len;
        self.network_len  = (try readInto(io, "/proc/net/dev", &self.network_buf)).len;
        self.hostname_len = (try readInto(io, "/proc/sys/kernel/hostname", &self.hostname_buf)).len;
        self.loadavg_len  = (try readInto(io, "/proc/loadavg", &self.loadavg_buf)).len;

        // optional: some kernels have no pressure info
        self.pressure_len = if (readInto(io, "/proc/pressure/cpu", &self.pressure_buf)) |data| data.len else |_| 0;

        self.disk         = try diskSpace("/");
        self.temp_milli_c = readTemp(io);
    }

    pub fn meminfo(self: *const SysInfo) []const u8 {
        return self.meminfo_buf[0..self.meminfo_len];
    }
    pub fn uptime(self: *const SysInfo) []const u8 {
        return std.mem.trim(u8, self.uptime_buf[0..self.uptime_len], "\n");
    }
    pub fn network(self: *const SysInfo) []const u8 {
        return self.network_buf[0..self.network_len];
    }
    pub fn hostname(self: *const SysInfo) []const u8 {
        return std.mem.trim(u8, self.hostname_buf[0..self.hostname_len], "\n");
    }
    pub fn pressure(self: *const SysInfo) []const u8 {
        return self.pressure_buf[0..self.pressure_len];
    }
    pub fn loadavg(self: *const SysInfo) []const u8 {
        return std.mem.trim(u8, self.loadavg_buf[0..self.loadavg_len], "\n");
    }

    pub fn toJsonBuf(self: *const SysInfo, out_buf: []u8) ![]const u8 {
        var writer: std.Io.Writer = .fixed(out_buf);
        var stringify: std.json.Stringify = .{ .writer = &writer, .options = .{} };

        try stringify.write(.{
            .hostname = self.hostname(),
                            .uptime = self.uptime(),
                            .loadavg = self.loadavg(),
                            .mem_total_kb = memValue(self.meminfo(), "MemTotal:"),
                            .mem_available_kb = memValue(self.meminfo(), "MemAvailable:"),
                            .disk = self.disk,
                            .temp_milli_c = self.temp_milli_c,
                            .network = self.network(),
                            .cpu_pressure = self.pressure(),
        });

        return writer.buffered();
    }
};

pub fn main(init: std.process.Init) !void {
    const info = try init.gpa.create(SysInfo);
    defer init.gpa.destroy(info);
    info.* = .{};

    try info.refresh(init.io);

    // the raw text left is small, so 64 KiB is plenty even after escaping
    const json_buf = try init.gpa.alloc(u8, 64 * 1024);
    defer init.gpa.free(json_buf);

    const json = try info.toJsonBuf(json_buf);
    try std.Io.File.stdout().writeStreamingAll(init.io, json);
}
