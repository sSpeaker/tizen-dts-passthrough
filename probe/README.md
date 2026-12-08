# probe/ — live-tracing tools (BLOCKED on this TV, kept for reference)

Native ARM tools intended to trace `avocd` while it decides the output format. **They do not run on the TV:**
it refuses to execute our own native binaries ("Operation not permitted"). This is the constraint that makes
the `/dev/video40` + signed-`dotnet` physmem primitive (see `../physmem/`) the viable path instead.

- `bphit.c` — one-shot breakpoint: PTRACE_SEIZE all threads of a pid, plant a BKPT at an address, print all
  registers on hit, restore. Would have captured avocd's decision inputs/outputs live.
- `ghdump.c` — dump a GLib GHashTable (avocd's property store) given the object address, via `/proc/<pid>/mem`.
- `tgt.c` — a local multithreaded self-test target for `bphit` (verify the tracer logic off-TV).

Build (dev host): `arm-linux-gnueabihf-gcc -O2 -static -o bphit bphit.c` etc. Runs fine on an unrestricted ARM
box; only the TV's exec policy blocks it.
