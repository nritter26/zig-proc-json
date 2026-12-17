# proc-json (Zig)

A lightweight Linux telemetry snapshot agent in Zig that reads system, filesystem, thermal, and pressure metrics into fixed backing buffers, parses key memory values, and writes a single JSON object to `stdout`.

## What It Collects

| JSON Field | Source / Mechanism | Buffer / Type | Purpose |
| :--- | :--- | :--- | :--- |
| `hostname` | `/proc/sys/kernel/hostname` | 256 B (trimmed) | Kernel node hostname |
| `uptime` | `/proc/uptime` | 256 B (trimmed) | System uptime and idle counters |
| `loadavg` | `/proc/loadavg` | 256 B (trimmed) | Load averages and runnable task counts |
| `mem_total_kb` | `/proc/meminfo` (`MemTotal:`) | 8 KB buf → `?u64` | Total memory in KiB |
| `mem_available_kb` | `/proc/meminfo` (`MemAvailable:`) | 8 KB buf → `?u64` | Estimated available memory in KiB |
| `disk` | `statvfs("/")` (libc) | `Disk` (`total`, `avail`) | Root filesystem total and available bytes |
| `temp_milli_c` | `/sys/class/thermal/thermal_zone0/temp` | `?i64` | Thermal zone temperature in millidegrees Celsius (`null` if unavailable) |
| `network` | `/proc/net/dev` | 8 KB | Network interface byte and packet counters |
| `cpu_pressure` | `/proc/pressure/cpu` | 256 B (optional) | CPU pressure stall information (empty if absent) |

## Design Notes

- **Truncation protection:** `readInto` treats a buffer filled to capacity (`data.len == buf.len`) as `error.Truncated`.
- **Zero-allocation refreshes:** `SysInfo` stores fixed byte arrays and lengths rather than slices, avoiding interior pointers so the struct can be safely moved or copied.
- **Heap-allocated state:** `SysInfo` (~17 KB of backing buffers plus `Disk` and optional temperature fields) is heap-allocated via `init.gpa` in `main` to keep stack usage small.
- **Stdout JSON output:** `toJsonBuf` serializes all fields into a `64 KiB` output buffer in `main`, streamed directly to `stdout` via `std.Io.File.stdout().writeStreamingAll`.
- **Optional & graceful fallbacks:** `readTemp` returns `null` when no thermal sensor is readable or parseable, and `/proc/pressure/cpu` defaults to empty if not present on the kernel.

## Requirements & Usage

- **OS:** Linux with `/proc` enabled (`/proc/pressure/cpu` and `/sys/class/thermal/thermal_zone0/temp` are optional).
- **C ABI / libc:** Declares `extern "c" fn statvfs` (64-bit Linux glibc `StatVfs` layout). Link libc with `-lc`.
- **Zig:** Built using Zig's `std.Io` and `std.process.Init` (tested with Zig 0.17.1).

```bash
zig run main.zig -lc
```

## Limitations & Next Steps

- `network` and `cpu_pressure` are still emitted as raw strings rather than structured/parsed objects.
- Buffer sizes (`8 KB` for `/proc/meminfo` and `/proc/net/dev`, `256 B` for short `/proc` files, and `64 KiB` for JSON output) are static.
- Root (`/`) filesystem stats and `thermal_zone0` are currently hardcoded.

## License

MIT, see [LICENSE](LICENSE).
