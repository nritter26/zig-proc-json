const std = @import("std");
const util = @import("util.zig");

pub const Thermal = struct {
    milli_c: ?i64 = null,

    pub fn refresh(self: *Thermal, io: std.Io) void {
        var buf: [32]u8 = undefined;
        const data = util.readInto(io, "/sys/class/thermal/thermal_zone0/temp", &buf) catch {
            self.milli_c = null;
            return;
        };
        self.milli_c = std.fmt.parseInt(i64, std.mem.trim(u8, data, " \n"), 10) catch null;
    }
};
