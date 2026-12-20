const std = @import("std");
const util = @import("util.zig");

pub const Kernel = struct {
    hostname_buf: [256]u8 = undefined,
    uptime_buf:   [256]u8 = undefined,
    loadavg_buf:  [256]u8 = undefined,
    pressure_buf: [256]u8 = undefined,
    hostname_len: usize = 0,
    uptime_len:   usize = 0,
    loadavg_len:  usize = 0,
    pressure_len: usize = 0,

    pub fn refresh(self: *Kernel, io: std.Io) void {
        self.hostname_len = util.readOpt(io, "/proc/sys/kernel/hostname", &self.hostname_buf);
        self.uptime_len   = util.readOpt(io, "/proc/uptime", &self.uptime_buf);
        self.loadavg_len  = util.readOpt(io, "/proc/loadavg", &self.loadavg_buf);
        self.pressure_len = util.readOpt(io, "/proc/pressure/cpu", &self.pressure_buf);
    }

    pub fn hostname(self: *const Kernel) []const u8 {
        return std.mem.trim(u8, self.hostname_buf[0..self.hostname_len], "\n");
    }
    pub fn uptime(self: *const Kernel) []const u8 {
        return std.mem.trim(u8, self.uptime_buf[0..self.uptime_len], "\n");
    }
    pub fn loadavg(self: *const Kernel) []const u8 {
        return std.mem.trim(u8, self.loadavg_buf[0..self.loadavg_len], "\n");
    }
    pub fn pressure(self: *const Kernel) []const u8 {
        return self.pressure_buf[0..self.pressure_len];
    }
};
