const std = @import("std");

const NvmlReturn = c_int;
const NvmlDevice = *opaque {};
const NvmlMemory = extern struct { total: u64, free: u64, used: u64 };

const Nvml = struct {
    lib: std.DynLib,
    dev: NvmlDevice,
    shutdown: *const fn () callconv(.c) NvmlReturn,
    getName: *const fn (NvmlDevice, [*]u8, c_uint) callconv(.c) NvmlReturn,
    getMemory: *const fn (NvmlDevice, *NvmlMemory) callconv(.c) NvmlReturn,

    /// null means "no NVIDIA here" (no driver, no device, init failed)
    fn open() ?Nvml {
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

    fn close(self: *Nvml) void {
        _ = self.shutdown();
        self.lib.close();
    }
};

pub const Nvidia = struct {
    nvml: ?Nvml = null,
    name_buf: [96]u8 = undefined,
    name_len: usize = 0,
    vram_total: ?u64 = null,
    vram_used: ?u64 = null,

    pub fn init(self: *Nvidia) void {
        self.nvml = Nvml.open();
    }

    pub fn deinit(self: *Nvidia) void {
        if (self.nvml) |*n| n.close();
        self.nvml = null;
    }

    pub fn refresh(self: *Nvidia) void {
        self.name_len = 0;
        self.vram_total = null;
        self.vram_used = null;
        const n = if (self.nvml) |*p| p else return;

        if (n.getName(n.dev, &self.name_buf, self.name_buf.len) == 0) {
            self.name_len = std.mem.indexOfScalar(u8, &self.name_buf, 0) orelse self.name_buf.len;
        }
        var mem: NvmlMemory = undefined;
        if (n.getMemory(n.dev, &mem) == 0) {
            self.vram_total = mem.total;
            self.vram_used = mem.used;
        }
    }

    pub fn name(self: *const Nvidia) []const u8 {
        return self.name_buf[0..self.name_len];
    }
};
