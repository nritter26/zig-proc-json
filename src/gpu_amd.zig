const std = @import("std");
const util = @import("util.zig");

const vendor = "0x1002";

pub const Amd = struct {
    name_buf: [256]u8 = undefined,
    name_len: usize = 0,
    vram_total: ?u64 = null,
    vram_used: ?u64 = null,

    pub fn refresh(self: *Amd, io: std.Io) void {
        self.name_len = 0;
        self.vram_total = null;
        self.vram_used = null;
        const card = findCard(io) orelse return;

        self.name_len = readCard(io, card, "product_name", &self.name_buf);
        self.vram_total = readNum(io, card, "mem_info_vram_total");
        self.vram_used = readNum(io, card, "mem_info_vram_used");
    }

    pub fn name(self: *const Amd) []const u8 {
        return std.mem.trim(u8, self.name_buf[0..self.name_len], " \n");
    }
};

fn findCard(io: std.Io) ?u8 {
    var path_buf: [64]u8 = undefined;
    var buf: [16]u8 = undefined;
    var n: u8 = 0;
    while (n < 8) : (n += 1) {
        const path = std.fmt.bufPrint(&path_buf, "/sys/class/drm/card{d}/device/vendor", .{n}) catch continue;
        const data = util.readInto(io, path, &buf) catch continue;
        if (std.mem.eql(u8, std.mem.trim(u8, data, " \n"), vendor)) return n;
    }
    return null;
}

fn readCard(io: std.Io, card: u8, file: []const u8, buf: []u8) usize {
    var path_buf: [96]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buf, "/sys/class/drm/card{d}/device/{s}", .{ card, file }) catch return 0;
    return util.readOpt(io, path, buf);
}

fn readNum(io: std.Io, card: u8, file: []const u8) ?u64 {
    var buf: [64]u8 = undefined;
    const len = readCard(io, card, file, &buf);
    return std.fmt.parseInt(u64, std.mem.trim(u8, buf[0..len], " \n"), 10) catch null;
}
