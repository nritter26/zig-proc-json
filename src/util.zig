const std = @import("std");

/// Reads a whole file into buf. A full buffer counts as truncated
pub fn readInto(io: std.Io, path: []const u8, buf: []u8) ![]u8 {
    const data = try std.Io.Dir.cwd().readFile(io, path, buf);
    if (data.len == buf.len) return error.Truncated;
    return data;
}

/// Optional read: 0 length on any failure (missing, denied, truncated)
pub fn readOpt(io: std.Io, path: []const u8, buf: []u8) usize {
    const data = readInto(io, path, buf) catch return 0;
    return data.len;
}
