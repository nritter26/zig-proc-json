# proc-json (Zig)

A lightweight Linux telemetry snapshot agent in Zig. It reads system, filesystem, thermal, pressure, and GPU metrics into fixed backing buffers, parses key values, and writes a single JSON object to `stdout`. It runs on desktop and server Linux (glibc) and, as a static musl binary, on Android under Termux.

## What It Collects

| JSON Field | Source / Mechanism | Type | Purpose |
| :--- | :--- | :--- | :--- |
| `hostname` | `/proc/sys/kernel/hostname` | string (trimmed) | Kernel node hostname |
| `uptime` | `/proc/uptime` | string (trimmed) | Uptime and idle counters |
| `loadavg` | `/proc/loadavg` | string (trimmed) | Load averages and runnable task counts |
| `mem_total_kb` | `/proc/meminfo` (`MemTotal:`) | `?u64` | Total memory in KiB |
| `mem_available_kb` | `/proc/meminfo` (`MemAvailable:`) | `?u64` | Estimated available memory in KiB |
| `disk` | `statvfs`, first path that succeeds (see below) | `{ total, avail }` | Filesystem total and available bytes (zeros if every path fails) |
| `temp_milli_c` | `/sys/class/thermal/thermal_zone0/temp` | `?i64` | Temperature in millidegrees Celsius (`null` if unavailable) |
| `network` | `/proc/net/dev` | string (raw) | Per-interface byte and packet counters |
| `cpu_pressure` | `/proc/pressure/cpu` | string (raw) | CPU pressure stall info (empty if absent) |
| `amd_gpu_name` | `/sys/class/drm/cardN/device/product_name` | string | AMD GPU name (empty if absent; often missing on consumer cards) |
| `amd_vram_total_bytes` | `.../device/mem_info_vram_total` | `?u64` | AMD VRAM total in bytes (`null` if no AMD GPU) |
| `amd_vram_used_bytes` | `.../device/mem_info_vram_used` | `?u64` | AMD VRAM used in bytes |
| `nvidia_gpu_name` | NVML `nvmlDeviceGetName` | string | NVIDIA GPU name (empty if no NVIDIA GPU) |
| `nvidia_vram_total_bytes` | NVML `nvmlDeviceGetMemoryInfo` | `?u64` | NVIDIA VRAM total in bytes |
| `nvidia_vram_used_bytes` | NVML `nvmlDeviceGetMemoryInfo` | `?u64` | NVIDIA VRAM used in bytes |

Note the units: memory fields from `/proc/meminfo` are in **KiB**, GPU memory fields are in **bytes**.

## Project Layout

Each data source is a small service that owns its buffers and has a `refresh` method. `main.zig` composes them into a `Snapshot` and builds the JSON.

```
src/
  main.zig        # Snapshot, JSON output, entry point
  util.zig        # readInto / readOpt helpers
  kernel.zig      # hostname, uptime, loadavg, cpu pressure
  mem.zig         # /proc/meminfo (parsed at refresh time)
  net.zig         # /proc/net/dev
  disk.zig        # statvfs with path fallback
  thermal.zig     # thermal_zone0
  gpu_amd.zig     # sysfs drm
  gpu_nvidia.zig  # NVML via dlopen (owns the NVML handle)
```

Adding a source means a new file and one line in `Snapshot`.

## Design Notes

- **Every source is optional:** all reads go through `readOpt`, which returns length `0` on any failure (missing, permission denied, truncated). One unreadable file never aborts the snapshot, and `refresh` cannot fail.
- **Truncation protection:** `readInto` treats a buffer filled to capacity (`data.len == buf.len`) as `error.Truncated`, so a clipped read is reported as empty rather than as bad data.
- **Zero-allocation refreshes:** services store fixed byte arrays and lengths rather than slices. There are no interior pointers, so the structs can be moved or copied safely.
- **Parse at refresh time:** `mem` and the AMD VRAM fields store parsed numbers, so `main` knows nothing about file formats. `mem` reads `/proc/meminfo` into a stack-local 8 KiB buffer.
- **Heap-allocated state:** `Snapshot` (roughly 34 KB, dominated by the 32 KiB network buffer) is allocated via `init.gpa` in `main` to keep stack usage small.
- **Stdout JSON output:** `Snapshot.toJsonBuf` serializes everything into a 64 KiB output buffer, written with `std.Io.File.stdout().writeStreamingAll`.
- **Disk path fallback:** `disk.zig` tries `/data/data/com.termux/files/home`, then `/data`, then `/`, and the first path `statvfs` accepts wins. On Android, `/` is the small read-only system partition, so the Termux home is what reports the real userdata partition. On other systems the first two fail and `/` is used.
- **AMD GPU detection:** scans `/sys/class/drm/card0..card7` and picks the first card whose `device/vendor` is `0x1002` (AMD), so it still works when `card0` is an Intel iGPU. No external tools needed.
- **NVIDIA via NVML, loaded at runtime:** `libnvidia-ml.so.1` is opened with `std.DynLib`, and the few NVML types and functions needed are declared by hand. There is no CUDA toolkit dependency, no `nvml.h`, and no link flags. If the library or a GPU is missing, opening returns `null` and the NVIDIA fields are simply empty.
- **NVML lifecycle lives in the service:** `Nvidia.init()` opens NVML once (init is slow) and `Nvidia.deinit()` closes it, so `main` never touches the handle. The handle is kept in the `Nvidia` service, not in the other services, which stay pointer-free.

## Requirements & Usage

- **OS:** Linux with `/proc` mounted. `/proc/pressure/cpu`, thermal sensors, and GPU sysfs files are optional.
- **libc:** required for `statvfs` (declared as `extern "c"`) and for `std.DynLib` to use `dlopen`. Link with `-lc`.
- **NVIDIA (optional):** the NVIDIA driver's `libnvidia-ml.so.1` (package `nvidia-utils` on Arch). In Docker, run with the NVIDIA container toolkit (`--gpus all`).
- **Zig:** uses `std.Io` and `std.process.Init` (tested with Zig 0.17.1).

```bash
zig run src/main.zig -lc
# or
zig build-exe src/main.zig -lc -O ReleaseSafe && ./main
```

Pipe the output into `jq` for a readable view:

```bash
./main | jq .
```

### Cross-compiling for Android (Termux)

```bash
zig build-exe src/main.zig -lc -target aarch64-linux-musl -O ReleaseSafe
```

Copy the binary into Termux's home (shared storage is mounted `noexec`), then:

```bash
chmod +x main
./main | python3 -m json.tool
```

## Platform Notes

- **glibc, 64-bit Linux:** the primary supported target. The hand-written `StatVfs` struct matches the glibc x86_64 layout.
- **musl (64-bit):** `/proc` and `/sys` reads work unchanged, and the `StatVfs` layout matches in practice (verified on aarch64). A **static** musl binary cannot `dlopen` glibc-based `libnvidia-ml.so`, so NVIDIA fields will be empty there. Use an `nvidia-smi` subprocess fallback if you need them.
- **Android (Termux, aarch64 musl):** memory and disk work. On the tested device `hostname`, `uptime`, `loadavg` and `network` came back empty, and `temp_milli_c`, `cpu_pressure` and the GPU fields are empty or `null`. Android restricts many `/proc` and `/sys` files for apps, so these reads are denied or absent, which is why every source is optional.
- **32-bit targets:** the `StatVfs` layout will be wrong. Use `@cImport` of `sys/statvfs.h` (or `addTranslateC`) instead.

## Limitations & Next Steps

- `network` and `cpu_pressure` are emitted as raw strings, not parsed objects.
- Empty (`""`) and unavailable look the same for string fields. Emitting `null` for sources that returned nothing would let consumers tell a denied read from a legitimately empty value. GPU names are `""` while missing VRAM values are `null`, so making names `?[]const u8` would make the JSON consistent.
- Android fallbacks are not implemented yet. Candidates: `sysinfo()` for uptime and load average (a plain syscall, not affected by `/proc` restrictions), `getprop net.hostname` or `gethostname()` for the hostname, and `/sys/class/net/<iface>/statistics` for traffic. Device name, `ConnectivityManager` and `TrafficStats` are Java-only APIs, so they need `settings`/`termux-*` commands or a companion app.
- Only the first AMD card and NVIDIA GPU 0 are reported. Multi-GPU support would loop over all cards or `nvmlDeviceGetCount_v2`.
- `thermal_zone0` is hardcoded and is not guaranteed to be the CPU sensor. The disk path list is also hardcoded.
- Buffer sizes are static (8 KiB meminfo, 32 KiB network, 256 B for short files, 64 KiB JSON output).

## License

MIT, see [LICENSE](LICENSE).
