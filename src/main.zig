const std = @import("std");
const builtin = @import("builtin");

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

const disk_paths = [_][*:0]const u8{ "/data", "/" };

fn diskSpaceAny() Disk {
    for (disk_paths) |p| {
        if (diskSpace(p)) |d| return d else |_| {}
    }
    return .{};
}

// NVIDIA NVMLlib, 64-bit
const NvmlReturn = c_int;
const NvmlDevice = *opaque{};
const NvmlMemory = extern struct {
    total: u64,
    free:  u64,
    used:  u64,
};

pub const Nvml = struct {
    lib: std.DynLib,
    dev: NvmlDevice,
    shutdown: *const fn () callconv(.c) NvmlReturn,
    getName: *const fn (NvmlDevice, [*]u8, c_uint) callconv(.c) NvmlReturn,
    getMemory: *const fn (NvmlDevice, *NvmlMemory) callconv(.c) NvmlReturn,

    /// null means "no NVIDIA here" (no driver, no device, init failed)
    pub fn open() ?Nvml {
        var lib = std.DynLib.open("libnvidia-ml.so.1") catch return null;

        const init      = lib.lookup(*const fn () callconv(.c) NvmlReturn, "nvmlInit_v2") orelse return fail(&lib);
        const shutdown  = lib.lookup(*const fn () callconv(.c) NvmlReturn, "nvmlShutdown") orelse return fail(&lib);
        const getHandle = lib.lookup(*const fn (c_uint, *NvmlDevice) callconv(.c) NvmlReturn, "nvmlDeviceGetHandleByIndex_v2") orelse return fail(&lib);
        const getName   = lib.lookup(*const fn (NvmlDevice, [*]u8, c_uint) callconv(.c) NvmlReturn, "nvmlDeviceGetName") orelse return fail(&lib);
        const getMemory = lib.lookup(*const fn (NvmlDevice, *NvmlMemory) callconv(.c) NvmlReturn, "nvmlDeviceGetMemoryInfo") orelse return fail(&lib);

        if (init() != 0) return fail(&lib);
        var dev: NvmlDevice = undefined;
        if (getHandle(0, &dev) != 0) {
            _ = shutdown();
            return fail(&lib);
        }
        return .{ .lib = lib, .dev = dev, .shutdown = shutdown, .getName = getName, .getMemory = getMemory };
    }

    fn fail(lib: *std.DynLib) ?Nvml {
        lib.close();
        return null;
    }

    pub fn close(self: *Nvml) void {
        _ = self.shutdown();
        self.lib.close();
    }
};

extern "c" fn statvfs(path: [*:0]const u8, buf: *StatVfs) c_int;

pub const Disk = struct { total: u64 = 0, avail: u64 = 0 };

/// Reads a whole file into buf A full buffer counts as truncated
fn readInto(io: std.Io, path: []const u8, buf: []u8) ![]u8 {
    const data = try std.Io.Dir.cwd().readFile(io, path, buf);
    if (data.len == buf.len) return error.Truncated;
    return data;
}

/// Optional read: returns 0 length on any failure (missing, denied, truncated)
fn readOpt(io: std.Io, path: []const u8, buf: []u8) usize {
    const data = readInto(io, path, buf) catch return 0;
    return data.len;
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

fn parseSys(text: []const u8) ?u64 {
    return std.fmt.parseInt(u64, std.mem.trim(u8, text, " \n"), 10) catch null;
}

const amd_vendor = "0x1002";

/// Returns the index N of the first /sys/class/drm/cardN whose PCI vendor is AMD
fn findAmdCard(io: std.Io) ?u8 {
    var path_buf: [64]u8 = undefined;
    var buf: [16]u8 = undefined;
    var n: u8 = 0;
    while (n < 8) : (n += 1) {
        const path = std.fmt.bufPrint(&path_buf, "/sys/class/drm/card{d}/device/vendor", .{n}) catch continue;
        const data = readInto(io, path, &buf) catch continue;
        if (std.mem.eql(u8, std.mem.trim(u8, data, " \n"), amd_vendor)) return n;
    }
    return null;
}

/// Reads /sys/class/drm/cardN/device/<name> into buf, returns the length (0 if missing)
fn readCardFile(io: std.Io, card: u8, name: []const u8, buf: []u8) usize {
    var path_buf: [96]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buf, "/sys/class/drm/card{d}/device/{s}", .{ card, name }) catch return 0;
    const data = readInto(io, path, buf) catch return 0;
    return data.len;
}

pub const SysInfo = struct {
    // | Backing buffers | lengths are stored instead of slices, so the struct
    // has no interior pointers and is safe to copy
    meminfo_buf:      [8 * 1024]  u8 = undefined,
    uptime_buf:       [256]       u8 = undefined,
    network_buf:      [32 * 1024] u8 = undefined,
    hostname_buf:     [256]       u8 = undefined,
    pressure_buf:     [256]       u8 = undefined,
    loadavg_buf:      [256]       u8 = undefined,
    //AMD GPU
    amdgpuname_buf:   [256]       u8 = undefined,
    amdtotalvram_buf: [256]       u8 = undefined,
    amdusedvram_buf:  [256]       u8 = undefined,
    // NVIDIA GPU
    nvidia_name_buf:  [96]        u8 = undefined,

    meminfo_len:      usize = 0,
    uptime_len:       usize = 0,
    network_len:      usize = 0,
    hostname_len:     usize = 0,
    pressure_len:     usize = 0,
    loadavg_len:      usize = 0,
    amdgpuname_len:   usize = 0,
    amdtotalvram_len: usize = 0,
    amdusedvram_len:  usize = 0,
    nvidia_name_len:  usize = 0,
    nvidia_totalvram: ?u64 = null,
    nvidia_usedvram:  ?u64 = null,

    disk:             Disk = .{},
    temp_milli_c:     ?i64 = null,

    pub fn refreshNvidia(self: *SysInfo, nv: ?*Nvml) void {
        self.nvidia_name_len = 0;
        self.nvidia_totalvram = null;
        self.nvidia_usedvram = null;
        const n = nv orelse return;

        if (n.getName(n.dev, &self.nvidia_name_buf, self.nvidia_name_buf.len) == 0) {
            self.nvidia_name_len = std.mem.indexOfScalar(u8, &self.nvidia_name_buf, 0) orelse self.nvidia_name_buf.len;
        }
        var mem: NvmlMemory = undefined;
        if (n.getMemory(n.dev, &mem) == 0) {
            self.nvidia_totalvram = mem.total;
            self.nvidia_usedvram = mem.used;
        }
    }

    pub fn nvidiaName(self: *const SysInfo) []const u8 {
        return self.nvidia_name_buf[0..self.nvidia_name_len];
    }

    pub fn refresh(self: *SysInfo, io: std.Io) !void {
        self.meminfo_len      = readOpt(io, "/proc/meminfo", &self.meminfo_buf);
        self.uptime_len       = readOpt(io, "/proc/uptime", &self.uptime_buf);
        self.network_len      = readOpt(io, "/proc/net/dev", &self.network_buf);
        self.hostname_len     = readOpt(io, "/proc/sys/kernel/hostname", &self.hostname_buf);
        self.loadavg_len      = readOpt(io, "/proc/loadavg", &self.loadavg_buf);

        // optional: AMD GPU support
        self.amdgpuname_len = 0;
        self.amdtotalvram_len = 0;
        self.amdusedvram_len = 0;
        if (findAmdCard(io)) |card| {
            self.amdgpuname_len   = readCardFile(io, card, "product_name", &self.amdgpuname_buf);
            self.amdtotalvram_len = readCardFile(io, card, "mem_info_vram_total", &self.amdtotalvram_buf);
            self.amdusedvram_len  = readCardFile(io, card, "mem_info_vram_used", &self.amdusedvram_buf);
        }
        // optional: some kernels have no pressure info
        self.pressure_len     = if (readInto(io, "/proc/pressure/cpu", &self.pressure_buf)) |data| data.len else |_| 0;

        self.disk             = diskSpaceAny();
        self.temp_milli_c     = readTemp(io);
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

    pub fn amdgpuname(self: *const SysInfo) []const u8 {
        return std.mem.trim(u8, self.amdgpuname_buf[0..self.amdgpuname_len], " \n");
    }

    pub fn amdusedvram(self: *const SysInfo) []const u8 {
        return self.amdusedvram_buf[0..self.amdusedvram_len];
    }

    pub fn amdtotalvram(self: *const SysInfo) []const u8 {
        return self.amdtotalvram_buf[0..self.amdtotalvram_len];
    }

    pub fn toJsonBuf(self: *const SysInfo, out_buf: []u8) ![]const u8 {
        var writer: std.Io.Writer = .fixed(out_buf);
        var stringify: std.json.Stringify = .{ .writer = &writer, .options = .{} };

        try stringify.write(.{
                            .hostname                = self.hostname(),
                            .uptime                  = self.uptime(),
                            .loadavg                 = self.loadavg(),
                            .mem_total_kb            = memValue(self.meminfo(), "MemTotal:"),
                            .mem_available_kb        = memValue(self.meminfo(), "MemAvailable:"),
                            .disk                    = self.disk,
                            .temp_milli_c            = self.temp_milli_c,
                            .network                 = self.network(),
                            .cpu_pressure            = self.pressure(),
                            .amd_gpu_name            = self.amdgpuname(),
                            .amd_vram_total_bytes    = parseSys(self.amdtotalvram()),
                            .amd_vram_used_bytes     = parseSys(self.amdusedvram()),
                            .nvidia_gpu_name         = self.nvidiaName(),
                            .nvidia_vram_total_bytes = self.nvidia_totalvram,
                            .nvidia_vram_used_bytes  = self.nvidia_usedvram,
        });

        return writer.buffered();
    }
};

pub fn main(init: std.process.Init) !void {
    const info = try init.gpa.create(SysInfo);
    defer init.gpa.destroy(info);
    info.* = .{};
    var nvml = Nvml.open();
    defer if (nvml) |*n| n.close();
    try info.refresh(init.io);
    info.refreshNvidia(if (nvml) |*n| n else null);
    // the raw text left is small, so 64 KiB is plenty even after escaping
    const json_buf = try init.gpa.alloc(u8, 64 * 1024);
    defer init.gpa.free(json_buf);

    const json = try info.toJsonBuf(json_buf);
    try std.Io.File.stdout().writeStreamingAll(init.io, json);
}
