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

const paths = [_][*:0]const u8{
    "/data/data/com.termux/files/home",
    "/data",
    "/",
};

pub const Disk = struct {
    total: u64 = 0,
    avail: u64 = 0,

    /// First path that statvfs accepts wins; stays zero if all fail
    pub fn refresh(self: *Disk) void {
        self.* = .{};
        for (paths) |p| {
            var s: StatVfs = undefined;
            if (statvfs(p, &s) != 0) continue;
            self.* = .{ .total = s.blocks * s.frsize, .avail = s.bavail * s.frsize };
            return;
        }
    }
};
