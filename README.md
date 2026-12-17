# proc-json (Zig)

A lightweight Linux `/proc` snapshot utility agent in Zig that reads key system metrics into fixed backing buffers and serializes them into a single JSON object.

## What It Collects

| Field | Source | Buffer Size | Purpose |
| :--- | :--- | :--- | :--- |
| `meminfo` | `/proc/meminfo` | 8 KB | Memory usage and slab/cache stats |
| `stat` | `/proc/stat` | 64 KB | CPU times, interrupts, context switches |
| `uptime` | `/proc/uptime` | 256 B | System uptime and idle time |
| `diskstats` | `/proc/diskstats` | 32 KB | Block device I/O counters |
| `loadavg` | `/proc/loadavg` | 256 B | Load averages and runnable task counts |

## Design Notes

* **Zero-allocation refreshes:** `SysInfo` holds fixed byte arrays and lengths rather than slices, avoiding interior pointers so the struct can be moved or copied safely.
* **Heap-allocated state:** `SysInfo` (~105 KB) is allocated via `init.gpa` in `main` to keep stack usage small.
* **JSON output:** `toJsonBuf` encodes all five snapshots into a caller-supplied output buffer (`256 KB` in `main` to account for escaped newlines and quotes).

## Requirements & Usage

* **OS:** Linux (requires `/proc`).
* **Zig:** Built using Zig's `std.Io` and `std.process.Init` APIs.

```bash
zig run main.zig
```

## Limitations & Next Steps

* Currently captures raw `/proc` text rather than parsed fields.
* Buffer sizes are static; very large core or disk counts could exceed `stat_buf` or `diskstats_buf` if not tuned.
