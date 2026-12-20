const std = @import("std");
const util = @import("util.zig");

pub const Mem = struct {
    total_kb: ?u64 = null,
    available_kb: ?u64 = null,

    pub fn refresh(self: *Mem, io: std.Io) void {
        var buf: [8 * 1024]u8 = undefined;
        const len = util.readOpt(io, "/proc/meminfo", &buf);
        const text = buf[0..len];
        self.total_kb = value(text, "MemTotal:");
        self.available_kb = value(text, "MemAvailable:");
    }
};

fn value(text: []const u8, key: []const u8) ?u64 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var parts = std.mem.tokenizeScalar(u8, line, ' ');
        const name = parts.next() orelse continue;
        if (!std.mem.eql(u8, name, key)) continue;
        const v = parts.next() orelse return null;
        return std.fmt.parseInt(u64, v, 10) catch null;
    }
    return null;
}
