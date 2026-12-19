# proc-json (Zig)

A lightweight Linux telemetry snapshot agent in Zig. It reads system, filesystem, thermal, pressure, and GPU metrics into fixed backing buffers, parses key values, and writes a single JSON object to `stdout`.

## What It Collects

| JSON Field | Source / Mechanism | Type | Purpose |
| :--- | :--- | :--- | :--- |
| `hostname` | `/proc/sys/kernel/hostname` | string (trimmed) | Kernel node hostname |
| `uptime` | `/proc/uptime` | string (trimmed) | Uptime and idle counters |
| `loadavg` | `/proc/loadavg` | string (trimmed) | Load averages and runnable task counts |
| `mem_total_kb` | `/proc/meminfo` (`MemTotal:`) | `?u64` | Total memory in KiB |
| `mem_available_kb` | `/proc/meminfo` (`MemAvailable:`) | `?u64` | Estimated available memory in KiB |
| `disk` | `statvfs("/")` (libc) | `{ total, avail }` | Root filesystem total and available bytes |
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

## Design Notes

- **Truncation protection:** `readInto` treats a buffer filled to capacity (`data.len == buf.len`) as `error.Truncated`. Required files fail the refresh on truncation; optional files (pressure, GPU, thermal) fall back to empty or `null`.
- **Zero-allocation refreshes:** `SysInfo` stores fixed byte arrays and lengths rather than slices. There are no interior pointers, so the struct can be moved or copied safely.
- **Heap-allocated state:** `SysInfo` (~42 KB of backing buffers, mostly the 32 KiB network buffer and 8 KiB meminfo buffer) is allocated via `init.gpa` in `main` to keep stack usage small.
- **Stdout JSON output:** `toJsonBuf` serializes everything into a 64 KiB output buffer, written with `std.Io.File.stdout().writeStreamingAll`.
- **AMD GPU detection:** scans `/sys/class/drm/card0..card7` and picks the first card whose `device/vendor` is `0x1002` (AMD), so it still works when `card0` is an Intel iGPU. No external tools needed.
- **NVIDIA via NVML, loaded at runtime:** `libnvidia-ml.so.1` is opened with `std.DynLib`, and the few NVML types and functions needed are declared by hand. There is no CUDA toolkit dependency, no `nvml.h`, and no link flags. If the library or a GPU is missing, `Nvml.open()` returns `null` and the NVIDIA fields are simply empty.
- **NVML state lives outside `SysInfo`:** it is opened once in `main` (init is slow) and closed with `defer`. This keeps `SysInfo` pointer-free.
- **Graceful fallbacks:** every optional source degrades to `null` or an empty string rather than failing the snapshot.

## Requirements & Usage

- **OS:** Linux with `/proc` mounted. `/proc/pressure/cpu`, thermal sensors, and GPU sysfs files are optional.
- **libc:** required for `statvfs` (declared as `extern "c"`) and for `std.DynLib` to use `dlopen`. Link with `-lc`.
- **NVIDIA (optional):** the NVIDIA driver's `libnvidia-ml.so.1` (package `nvidia-utils` on Arch). In Docker, run with the NVIDIA container toolkit (`--gpus all`).
- **Zig:** uses `std.Io` and `std.process.Init` (tested with Zig 0.17.1).

```bash
zig run main.zig -lc
# or
zig build-exe main.zig -lc -O ReleaseSafe && ./main
```

Pipe the output into `jq` for a readable view:

```bash
./main | jq .
```

## Platform Notes

- **glibc, 64-bit Linux:** the primary supported target. The hand-written `StatVfs` struct matches the glibc x86_64 layout.
- **musl (64-bit):** `/proc` and `/sys` reads work unchanged, and the `StatVfs` layout should match. A **static** musl binary cannot `dlopen` glibc-based `libnvidia-ml.so`, so NVIDIA fields will be empty there. Use an `nvidia-smi` subprocess fallback if you need them.
- **32-bit targets:** the `StatVfs` layout will be wrong. Use `@cImport` of `sys/statvfs.h` (or `addTranslateC`) instead.

## Limitations & Next Steps

- `network` and `cpu_pressure` are emitted as raw strings, not parsed objects.
- Only the first AMD card and NVIDIA GPU 0 are reported. Multi-GPU support would loop over all cards or `nvmlDeviceGetCount_v2`.
- Missing GPU names are `""` while missing VRAM values are `null`. Making names `?[]const u8` would make the JSON consistent.
- Root (`/`) filesystem stats and `thermal_zone0` are hardcoded. `thermal_zone0` is not guaranteed to be the CPU sensor.
- Buffer sizes are static (8 KiB meminfo, 32 KiB network, 256 B for short files, 64 KiB JSON output).

## License

MIT, see [LICENSE](LICENSE).
