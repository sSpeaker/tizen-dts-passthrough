# physmem — allowed physical RAM read/write on the TV via /dev/video40

A general primitive to read and write **physical RAM** on the TV at runtime, without `insmod` and without
running a custom native binary (the TV refuses to execute our own ARM binaries — see
[`04-attempts-and-deadends.md`](04-attempts-and-deadends.md)). This is the mechanism a boot-time applier / Vetro
plugin would use to install all the RAM patches.

## The window
`/dev/video40`'s `mmap` handler uses the mapping's `vm_pgoff` (the file offset in pages) directly as a
**physical page number**. So:
```
mmap(NULL, len, PROT_READ|PROT_WRITE, MAP_SHARED, fd=/dev/video40, offset = phys_page << 12)
```
maps the physical page at `phys_page << 12` into our address space, read/write.

Two requirements, both learned the hard way:
1. **Use the raw `mmap2` syscall, number 192** (32-bit ARM). glibc's `mmap` wrapper with a 64-bit `off_t`
   mangles the page offset and returns a bogus mapping. The syscall takes the offset already in **pages**
   (`phys >> 12`), not bytes.
2. **Run it through the signed `/usr/bin/dotnet`.** The TV allows the stock .NET runtime (the same one Vetro /
   cecspy use) to do this; our own compiled binaries are refused. So the tool is a .NET assembly.

## The tool: edidtool `vpeek` / `vpoke`
Implemented in [`../physmem/vmem.cs`](../physmem/vmem.cs), wired into the existing `edidtool` .NET project
(`Program.cs` dispatches `vpeek`/`vpoke` to `VMem.Run`). P/Invoke of `syscall`, `open`, `munmap`; it maps the
page(s) covering `[phys, phys+len)`, computes the in-page offset, and does the access.

```
dotnet edidtool.dll vpeek <physHex> <len>
    -> prints <len> bytes at the physical address, space-separated hex.

dotnet edidtool.dll vpoke <physHex> <expectHex> <newHex>
    -> reads the current bytes; if they do NOT equal <expectHex>, prints "MISMATCH cur .. exp .." and
       writes NOTHING; if they match, writes <newHex>, reads back, prints "OK wrote .. readback ..".
    -> <expectHex> and <newHex> must be the same length.
```

**Discipline: always go through `vpoke`, never a blind write.** The mandatory expect-check is what makes this
safe — if the bytes at the target aren't what we reverse-engineered (wrong boot, moved page, wrong firmware),
nothing is touched.

Verified on the TV: `vpeek` returns real physical RAM contents (non-zero, no error). The owner's original
proof-of-concept wrote a flag at a session-specific physical address; that exact address is **not stable across
boots**, which is itself a reminder to always expect-check.

## Virtual -> physical (for patching a running process like avocd or a kernel module)
1. Find the target's virtual address (e.g. avocd code at `vaddr = 0x10000 + file_offset`).
2. Read `/proc/<pid>/pagemap` for that virtual page: entry (8 bytes) -> PFN in bits 0..54 (if "present" bit 63
   set). `phys = (PFN << 12) | (vaddr & 0xfff)`.
3. `vpeek` to confirm the bytes, then `vpoke expect new`.

## Caveats
- **I-cache coherency.** A physical write to a code page can leave stale instructions in the CPU instruction
  cache. The kernel-module route flushed with `v7_flush_kern_cache_all`; for a physmem code patch you must
  account for I-cache (e.g. patch while the code is cold, or trigger a path that flushes).
- **COW pages.** Writing a userspace code page via its physical address hits the shared page-cache page; it is
  not written back to disk (clean mapping), so it stays RAM-only, but it affects every mapper of that page.
- **MAP_SHARED on a device mapping** — `munmap` after each op; don't hold mappings.

## Build & deploy
Build the .NET assembly on the dev host and copy it to the TV:
```
cd physmem && dotnet build -c Release -o out          # produces edidtool.dll (net6.0, framework-dependent)
# DEPLOY GOTCHA: a direct scp to /opt/edidtool/edidtool.dll does NOT land reliably (wrong md5).
scp -P 2222 out/edidtool.dll root@TV:/tmp/edidtool.new.dll
ssh -p 2222 root@TV 'md5sum /tmp/edidtool.new.dll'    # must equal the local md5
ssh -p 2222 root@TV 'cp /tmp/edidtool.new.dll /opt/edidtool/edidtool.dll'   # stage -> cp, then re-check md5
```
Run on the TV: `cd /opt/edidtool && dotnet edidtool.dll vpeek <physHex> <len>`.

## Files
| File | Role |
|---|---|
| `physmem/vmem.cs` | the `/dev/video40` mmap2 primitive (`vpeek`/`vpoke`) — the new code |
| `physmem/mem.cs` | earlier `/dev/mem` pread/pwrite variant (`peek`/`poke`/`memscan`) |
| `physmem/Program.cs` | edidtool entry point / command dispatch (also does EDID get/set/ctrl via V4L2) |
| `physmem/edidtool.csproj` | net6.0, `AllowUnsafeBlocks`, framework-dependent (`UseAppHost=false`) |
