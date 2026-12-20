const std = @import("std");
const util = @import("util.zig");

pub const Net = struct {
    buf: [32 * 1024]u8 = undefined,
    len: usize = 0,

    pub fn refresh(self: *Net, io: std.Io) void {
        self.len = util.readOpt(io, "/proc/net/dev", &self.buf);
    }
    pub fn raw(self: *const Net) []const u8 {
        return self.buf[0..self.len];
    }
};
