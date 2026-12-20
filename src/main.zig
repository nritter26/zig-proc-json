const std = @import("std");
const Kernel = @import("kernel.zig").Kernel;
const Mem = @import("mem.zig").Mem;
const Net = @import("net.zig").Net;
const Disk = @import("disk.zig").Disk;
const Thermal = @import("thermal.zig").Thermal;
const Amd = @import("gpu_amd.zig").Amd;
const Nvidia = @import("gpu_nvidia.zig").Nvidia;

const Snapshot = struct {
    kernel: Kernel = .{},
    mem: Mem = .{},
    net: Net = .{},
    disk: Disk = .{},
    thermal: Thermal = .{},
    amd: Amd = .{},
    nvidia: Nvidia = .{},

    fn init(self: *Snapshot) void {
        self.nvidia.init();
    }

    fn deinit(self: *Snapshot) void {
        self.nvidia.deinit();
    }

    fn refresh(self: *Snapshot, io: std.Io) void {
        self.kernel.refresh(io);
        self.mem.refresh(io);
        self.net.refresh(io);
        self.disk.refresh();
        self.thermal.refresh(io);
        self.amd.refresh(io);
        self.nvidia.refresh();
    }

    fn toJsonBuf(self: *const Snapshot, out_buf: []u8) ![]const u8 {
        var writer: std.Io.Writer = .fixed(out_buf);
        var stringify: std.json.Stringify = .{ .writer = &writer, .options = .{} };

        try stringify.write(.{
            .hostname                = self.kernel.hostname(),
                            .uptime                  = self.kernel.uptime(),
                            .loadavg                 = self.kernel.loadavg(),
                            .mem_total_kb            = self.mem.total_kb,
                            .mem_available_kb        = self.mem.available_kb,
                            .disk                    = self.disk,
                            .temp_milli_c            = self.thermal.milli_c,
                            .network                 = self.net.raw(),
                            .cpu_pressure            = self.kernel.pressure(),
                            .amd_gpu_name            = self.amd.name(),
                            .amd_vram_total_bytes    = self.amd.vram_total,
                            .amd_vram_used_bytes     = self.amd.vram_used,
                            .nvidia_gpu_name         = self.nvidia.name(),
                            .nvidia_vram_total_bytes = self.nvidia.vram_total,
                            .nvidia_vram_used_bytes  = self.nvidia.vram_used,
        });

        return writer.buffered();
    }
};

pub fn main(init: std.process.Init) !void {
    const snap = try init.gpa.create(Snapshot);
    defer init.gpa.destroy(snap);
    snap.* = .{};
    snap.init();
    defer snap.deinit();

    snap.refresh(init.io);

    // the raw text is small, so 64 KiB is plenty even after escaping
    const json_buf = try init.gpa.alloc(u8, 64 * 1024);
    defer init.gpa.free(json_buf);

    const json = try snap.toJsonBuf(json_buf);
    try std.Io.File.stdout().writeStreamingAll(init.io, json);
}
