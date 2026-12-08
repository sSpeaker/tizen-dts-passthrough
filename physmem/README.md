# physmem/ — allowed physical RAM R/W on the TV (WORKING)

A .NET tool (runs under the TV's signed `/usr/bin/dotnet`) that reads/writes **physical RAM** through
`/dev/video40`'s mmap handler (which treats `vm_pgoff` as a physical page number). Full writeup:
[`../docs/03-physmem-video40.md`](../docs/03-physmem-video40.md).

This is the whole `edidtool` project (the physmem primitive lives inside it):
- `vmem.cs` — **the new primitive**: `vpeek`/`vpoke` via raw `mmap2` syscall 192.
- `mem.cs` — older `/dev/mem` peek/poke/memscan.
- `Program.cs`, `edidtool.csproj` — the tool that also does EDID get/set and the `DATA_RELOAD` V4L2 ctrl.

Build: `dotnet build -c Release -o out`. Deploy via `/tmp` staging + md5 check (see the stage doc — direct scp
to `/opt/edidtool` is unreliable). Always use `vpoke` (expect-check) rather than a blind write.
