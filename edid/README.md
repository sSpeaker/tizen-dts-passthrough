# edid/ — STAGE A: EDID detour (WORKING)

Makes the TV present an EDID that advertises DTS + DTS-HD on HDMI4, so any source bitstreams DTS to the TV.
Full writeup: [`../docs/01-edid-detour.md`](../docs/01-edid-detour.md).

- **Sources (`.S`, `.py`)** — assemble/build on the dev host (`arm-linux-gnueabihf-as` + pyelftools + Unicorn).
- **`prebuilt/*.ko`** — ready to `insmod` on firmware `T-PTMCDEUC-2220.4` only. Addresses are build-specific.
- **`donor/cmac.ko.donor`** — a stock TV kernel module reused as the hollow target by `mkmod.py`.

Build: `python3 mkmod.py donor/cmac.ko.donor patch.S dtspatch.ko` (and similarly for the handler/installer).
Apply/rollback: see the "Apply sequence" section of the stage doc. Everything is RAM-only and must be
re-applied after each TV reboot; a production applier would do this at boot via the physmem primitive and
gate on the firmware string.
