# VIctory on Linux

A fork of [VIctory](https://github.com/Marvisak/VIctory), a compatibility layer
that runs an Xbox Series title natively on Windows from files the user supplies,
by way of [Belobug's AMD fork](https://github.com/Belobug/VIctory-Belobug-AMD).

**This fork is for Linux, through GE-Proton.** VIctory hands most of the
title's calls straight to Windows and draws through Direct3D 12, so it runs as
a Windows program under Wine with vkd3d-proton, built on Linux with
`cargo-xwin`. A native port would mean writing Wine's job and a Vulkan back end
over again. Windows still builds and runs as before. Start at
[Installers](#installers), or by hand at
[Running it on Linux](#running-it-on-linux).

**This is the `belobug-linux` branch.** `main` is now
[VIctory xmem](https://github.com/lobomfz/VIctory-xmem): on Linux with an AMD
card it maps the title's memory into the GPU with a patched RADV and runs the
prologue at about twice this branch's frame rate. It cannot run on Windows, so
the Windows installer is released from here.

## Installers

Each `belobug-v*` [release](https://github.com/4G0NYY/VIctory-Belobug-AMD-Linux/releases)
has two small installers, pinned to the release's commit. They download the
toolchain and the source, build VIctory on your PC, ask for your copy's
executable and make a launcher. They install no game files. Run one again to
update.

| | Run | What it does | Launch with |
|---|---|---|---|
| Linux | `bash victory-install-linux.sh` | the packages below (pacman, apt, dnf or zypper), rustup and `cargo-xwin`, `make-proton.sh`, the build, `victory.toml` | `victory-play` or "VIctory" in the applications menu |
| Windows | unzip `victory-install-windows.zip`, double-click `install.cmd` | Git, rustup and the VS 2022 Build Tools through winget if missing, the build, `victory.toml` | "VIctory" in the Start menu |

Everything goes in `~/.local/share/victory` or `%LOCALAPPDATA%\victory`. The
first run takes about an hour and 8-10 GB. The launchers take `play.sh`'s and
`play.ps1`'s options. `scripts/package-installer.sh` makes the release files;
GitHub Actions (`installer.yml`) and GitLab CI (`.gitlab-ci.yml`) run it on
`belobug-linux` and release on `belobug-v*` tags.

## The goal

**A stable 30 fps or more without ray tracing, then as high a frame rate and as
low frame times as the PC allows**, on an AMD RX 7900 XTX first and on PCs with
32 GB (later 16 GB) of RAM.

The way there is **porting, not emulating**: patching the title's renderer so it
behaves the way a PC renderer does, rather than having the layer watch and copy
the console's shared memory every frame. Shaders are translated ahead of time
into a versioned store that is kept between builds. Ray tracing stays optional
and off by default. The picture comes after the frame rate: texture pop-in and
lighting that is too bright or too dark when walking indoors are next in line.

**This repository contains no game files, code or assets.** You need your own
copy of the game. It is not affiliated with or endorsed by the game's developer
or publisher.

## Running it on Linux

### Where it stands (2026-11-28)

One PC: CachyOS (kernel 7.3.5), Ryzen 9 5950X, 62 GB of RAM, Radeon RX 7800 XT
(16 GB, RADV from Mesa 26.3.1), GE-Proton11-14, Series X files. Frame times are
of the opening cutscene in the city at night, 1,000 draws a frame or more,
`play.sh`'s default settings, a warm cache.

| | |
|---|---|
| The world | renders, about **94 ms a frame (about 11 fps)**, p90 106 ms |
| Before the fixes below | 300 ms a frame (3 fps) |
| Shaders that translate | all the title uses: 25,694 in 174 s (the 195 left are unused geometry shaders, as on Windows) |
| Start | the title screen at 30 fps; the RX 7800 XT is picked over the second card by itself |
| Pipelines | kept between runs and started early on the next one |
| `victory-gpu` tests under Wine | 394 of 396 pass; the 2 others are listed under [Differences under Wine](#differences-under-wine) |

Where the 300 ms went, and what took it back:

| Fix | ms a frame |
|---|---|
| 6 of the title's pipelines send vkd3d-proton's DXIL-to-SPIR-V conversion into endless recursion. Wine ended each pipeline worker on the stack overflow with no word, the pipeline stayed "being made", and every frame waited its whole 500 ms budget for it. The compiler guard now catches a stack overflow as it does a crash: the pipeline is left out (2 compute dispatches a frame), listed in `warm-bad.txt` so later runs skip it, and the worker replaced | 300 to 99 |
| `ntdll-placeholder-regions.patch`: Wine says which memory is a placeholder, so holes in title memory are no longer asked about at every refresh (12,000 questions a frame to 184) | 99 to 94 |
| The C runtime is linked into `victory.exe`: Wine's `memcmp` compares 8 bytes at a time and was 18 % of the process's CPU time | the same mean, p90 80 to 71 with the renderer patches on |

What sets the frame now: the card is about 60 % busy and idle the rest of the
time behind the title's own threads and VIctory's submitting thread, which
works 80 of the frame's 85 ms and sleeps about 40 % of it waiting for the
threads it hands refreshes to (`victory-wide`), the title's main thread and the
heap records' thread.

The largest single cost is the guards on view memory. Wine refuses write
watches on views, so VIctory makes view blocks read-only and learns of the
title's writes by their faults (`crate::watch`). Per frame, measured with
`VICTORY_FAULT_BOOK`: 648 faults, each a SIGSEGV, Wine's exception dispatch and
a `VirtualProtect`, about 290 us end to end, most of it waiting for the guards'
lock (101 ms a frame of the title's threads), which the refreshes hold while
they make 217 blocks and 520 other views of the same pages read-only. Every
such `mprotect` also interrupts every core running the process to flush its
TLB (85,000 such interrupts a second on the title's threads).

Wine's memory lock is not what limits it: held about 45 % of the time (33,000
takes a second), but the submitting thread waits for it 3-4 ms a frame. Tried
and not shipped (GE-Proton11-14, the prologue; one run varies by about ±10 ms
from the next):

| Change | ms a frame (98 without) |
|---|---|
| Wine: `NtProtectVirtualMemory` calls `mprotect` after leaving the lock, in ticket order | 105-108: no gain; `mprotect` takes the kernel's mmap lock for writing, which is then the contended one (10.7 to 12.4 us a call) |
| Wine: a write fault in a read-only page is answered from the page bytes without the lock | 97.5 |
| `VICTORY_GUARD_REST` 10 or 30 ms instead of 3 | 107, 112: fewer faults, more copying |
| `VICTORY_PORT_GUARD=1` | 106-108 |
| Wine keeps write watches on views mapped with `MEM_WRITE_WATCH` (userfaultfd, as for allocations), and VIctory maps the title's views so and asks them instead of guarding | the guard faults are gone, but asking costs more than guarding did: 202 ms. A guarded view known clean is answered by its bits; a watched one is a kernel call that walks its page tables (11 GB of ranges a frame, 1,200 calls), and each other view of its pages is a call too (24,500 calls a frame) |
| The same, but views stay guarded and only the blocks the guards leave open (resting after a write) are asked of the kernel, for their written pages instead of all their bytes; rests of 3 ms to 1 s | 108-123: one kernel asking under Wine (20-45 us) costs more than copying a 64 KiB block whole (about 5 us). Longer rests cut the guarding (360 to 60 blocks a frame) but not the frame. On the branch `experiment/view-write-watch` |
| The game kept on one of the 5950X's two core complexes (`taskset -c 0-7,16-23`), so that each TLB flush reaches half the cores | 101-112, the same as without |

So the guards' cost cannot be traded for the kernel's write watch while a Wine
system call costs tens of microseconds.

Smaller changes are measured inside one run: `VICTORY_AB=5,<switch>` flips the
switch every 5 s, and the pairs of phases give the difference to about ±2 ms
(an A/A run: +2.3 ± 2.2).

| Change, in-run A/B | on minus off, ms a frame |
|---|---|
| `VICTORY_VIEWS_KNOWN=1`: view memory once guarded is not asked of the kernel again (it refused 240 askings a frame, each taking Wine's memory lock) | -2.2 ± 2.2 and -2.0 ± 1.6; refused askings 244 to 2, kernel askings 10.9 to 4.7 ms. **On in `play.sh`** |
| `VICTORY_VIEW_GUARD=0` (other views of a page not guarded: writes through them are missed) | -7.2 ± 1.7: what guarding the other views costs |
| The other views' blocks made read-only a run of neighbours at a time | +1.0 ± 1.8: they are seldom neighbours in one view |
| A block written again soon after each take rests longer (`VICTORY_GUARD_HOT=30` without port #6) | +3.0 ± 2.4: the title writes most blocks once a frame, not again within the rest |
| 20 switches tuned on Windows (`ASYNC_SUBMIT`, `UPLOAD_AHEAD`, `JOIN_PARTS`, `SYNC_*`, `ASK_*`, `SPANS_QUICK`, ...) | none past 1.8 standard errors: the defaults stay |

A `VirtualProtect` costs about 30 us under Wine (6 waiting for its lock, 18
holding it, 11 of them the `mprotect`), some 1,400 a frame with the title's
own and the faults'. The faults are spread over some 2,400 blocks, each
written about once a frame, so each one guarded is a fault and a protection
change a frame.

What the frame waits for was found by delaying one stage at a time in an
in-run A/B and watching the frame:

| Delay or change, in-run A/B | on minus off, ms a frame |
|---|---|
| 1 ms more per submission on the submitting thread (16 a frame) | +9.6 ± 2.2: over half its time is on the frame's path |
| 2 ms more per landing before the title is told (some 8 a frame) | +1.0 ± 1.6: the title does not wait for landings |
| Twice the landing threads (8), half (2) | +3.0 ± 1.6, -0.9 ± 1.7 |
| Ten threads beside the submitting one instead of six (`victory-wide`) | -1.3 ± 1.7: its wait for their jobs is not for want of threads |
| Wine answering guard faults without its memory lock (patched `ntdll.so`: 57 to 10 us per fault, 28 ms a frame of the title's threads) | -0.7 ± 2.2, with port #6 +1.1 ± 2.3: not on the frame's path |

So the submitting thread is the one to make cheaper. Its biggest waste was the
search for what shaders wrote to copies of title buffers in the PC's memory:
some 90 MB snapshotted and 100 MB compared a frame, finding nothing. On a
16 GB card only buffers of 4 MiB and more go to the card's memory, where the
card does that search. With `VICTORY_CARD_BUFFERS_MIN_MB=1` the CPU compares
28 MB, the card holds 100 MB more, and the frame went from 100.1 to 88.0 ms
(three alternating runs each, every run within 1.5 ms of its side's mean).
**On in `play.sh`.**

What is left is copy volume: some 95 MB a frame, six threads copying at once
near the memory's bandwidth. `VICTORY_COPY_SAME=1` (diagnostics builds; it
reads every copied byte twice) says how much of it changed (2026-11-30, the
same scene, 85 ms a frame):

| Memory | Copied a frame | In 4 KiB pages that held the same | In dwords that changed |
|---|---|---|---|
| Views (guarded, 64 KiB blocks) | 64-70 MB | 37-42 MB | 15-18 MB |
| Write-watched (4 KiB pages) | 26-31 MB | 24-29 MB, 20-25 MB of it pages shaders' writes were just put into | 0.8 MB |

The write-watched pages that held the same are our own landings, which the
kernel cannot tell from the title's writes; they are compared and not sent up
(`VICTORY_LAND_ECHO`, 30 MB a frame). Tried to copy less, and not shipped:

| Change, in-run A/B | on minus off, ms a frame |
|---|---|
| A fault opens only the 4 KiB page it hit; a second page in the same block opens it whole, and from then on (`VICTORY_GUARD_PARTS`, diff in `~/.cache/victory/experiments/2026-11-30-copy-volume/guard-parts.diff`) | -0.8 ± 1.3, +0.6 ± 1.8: of some 410 blocks a frame opened in one page, 280 are written in a second before they are taken. Without remembering those, faults go from 350 to 670 a frame and the frame to 94.5 ms |
| `VICTORY_SEND_CHANGED=1`: copies in the card's memory send up only the dwords that changed | +7.1 ± 2.2 and +9.3 ± 2.2: 190,000 runs a frame sent up |
| The same by 4 KiB pages (`VICTORY_SEND_PAGES`, diff in `~/.cache/victory/experiments/2026-12-01-sends/send-pages.diff`) | -1.4 ± 1.1 over 4 runs (128 pairs; one run before: -3.9 ± 1.9). Sends up 10.5 of 40 MB a frame, but the bus is not what the frame waits for. The up-copy check (`VICTORY_UPCOPY_CHECK=1`) found no undeclared shader writes at rest in the prologue, so the tile1-0 hazard was not seen here; still, an unchanged page over such a write would be lost |
| Copies 128 bytes at a time through AVX2 instead of `rep movsb` (Zen 3's `rep movsb` copies at 3.7 GB/s instead of 9 where source and destination are not 32-byte aligned to each other) | +0.4 ± 1.6: the copies here are aligned |

The copies are not what the frame waits for, though. Once a frame one
submission refreshes most of them at once (`submit: refreshes ahead of
writes`, 27-30 ms, run tl1 of 2026-11-30), and inside that burst the six
`victory-wide` threads and the submitting one spend 23 of their 26 ms
waiting for the guards' lock (`crate::watch::GUARDS`), held alone by
`guard` while it makes blocks read-only: some 1,200 `VirtualProtect` a frame
with the faults', one at a time behind Wine's memory lock and the kernel's
mmap lock (`perf trace`: 2,000-3,000 `mprotect` per 10 s on the submitting
thread alone). Copying runs at about 3 GB/s in all, far under the memory's
bandwidth. So the next gain is fewer protection changes, not fewer bytes.

| Change, in-run A/B or measured | Result |
|---|---|
| The guards taken shared for looks and for `publish` (only bits are set; without port #6 every writer holds them alone) | -1.2 ± 1.4 ms a frame: the waits move to `guard`'s own hold |
| Free RAM asked once a quarter second instead of before every submission (Wine reads `/proc/meminfo` each time) | about 1.5 reads a frame fewer; the rest of the 70 reads a second are RADV's budget questions, about 0.3 ms a frame: not kept |
| The release build (thin LTO, no diagnostics) against `diag` | not scripted (with the scripted keys let through, release stays at the title screen); played by hand: about 10 fps in the prison, 13-20 on the boat, **use `--build release` to play** |

Where the protection changes come from, per frame (diagnostics line
"protection changes per frame", 2026-11-30): blocks opened by write faults
250-450, made read-only again by refreshes 200-470 calls (300-800 blocks),
other views of their pages made read-only 30-480, the rest (our own writes,
views mapped anew) 10-170. A written block costs a fault and two changes. Of
the faults that open a block again, most come 2 or 3 presents after the one
before: the title writes each of three per-frame buffers once every third
frame.

| Change, in-run A/B | on minus off, ms a frame |
|---|---|
| A block opened again within 3 presents, 3 times in a row, rests 500 ms: told written at every asking and copied, not guarded (diff in `~/.cache/victory/experiments/2026-11-30-copy-volume/guard-frames.diff`) | +27.3 ± 2.7: fault opens 250 to 130 a frame, but every refresh over a resting block copies it, sends it up and hashes it again |
| `VICTORY_GUARD_REST=0` (no 3 ms rest after a fault), as the switch's off phase | the rest is worth -2.3 ± 2.0: it stays |

| Each protection change of a refresh's made 10 us slower (diff `protect-delay.diff` beside the one above) | +3.0 ± 1.8 over 2 runs: 475 such changes a frame, 218 of runs and 257 of other views |
| A refresh's protection changes made with one Wine call: a private class of `NtSetInformationVirtualMemory` that changes many ranges under one hold of Wine's lock (`ntdll-protect-ranges.patch` and `protect-batch.diff` beside the one above) | +1.2 ± 1.6 over 2 runs: a change still costs 23-26 us inside one call, so the cost is Wine's per-range work and `mprotect`, not the lock or the call; the faults wait longer for the lock held over a batch (52 against 41 ms a frame) |

So guarding is cheaper than copying what might have changed, and each
protection change costs what Wine and the kernel make it cost.

The kernel's own write watch for view memory (userfaultfd write protection
read back with `PAGEMAP_SCAN`) was measured too, 2026-11-30, before building
it. A scan walks every mapping and page entry in its range, written or not:
about 0.45 us per mapping and 0.32 ms per GiB on kernel 7.3 (a C benchmark,
`~/.cache/victory/experiments/2026-11-30-pagemap-scan/scanbench.c`). The
title's views are about 32,000 mappings over 22 GB (7 GB of pages shown at
up to 10 addresses each):

| Scan | ms a frame |
|---|---|
| All view memory, once per submission (16 a frame) | about 21 a scan, 340 a frame |
| The view ranges a frame's refreshes check (about 1,450) and every other view of their pages, from fault books and `/proc/<pid>/maps` of one run (`walk.py`) | 17-20 with a scan per range, 6.6-7.0 with one scan of them all a frame (too late for every submission but the first) |
| What the guards cost the refreshing threads now | 11-14 (8 changing protections, 3-5 waiting for the guards) |

A guarded block nobody wrote costs nothing to check; a scanned one costs its
walk. Not built.

### What it needs, and why

| | Why |
|---|---|
| GE-Proton 11-13 or newer | older dxil-spirv emits invalid SPIR-V for the first mesh pipeline |
| A wineserver that keeps mapped views in a tree (`scripts/linux/make-proton.sh`) | the title maps single 64 KiB views by the thousand, ~22,000 at once; stock wineserver walks all of them on every map and unmap, and the world runs at seconds per frame |
| Microsoft's `d3dcompiler_47` (installed by `play.sh` with winetricks) | Wine's own compiler refuses the runtime's HLSL: indirect draws are dropped and the world is black |
| `VKD3D_CONFIG=descriptor_heap` (set by `play.sh`) | without it vkd3d-proton caps the view heap at 1,000,000; the title asks for 1,245,184 and the GPU faults about 45 s in |
| Wine's `ntdll.so` with `ntdll-placeholder-regions.patch` (`make-proton.sh`) | Wine does not say which memory is a placeholder: about 15-30 ms a frame of questions about holes, and three `watch` tests fail |

### Setup, once

```sh
sudo pacman -S --needed base-devel git clang lld llvm flex bison autoconf python winetricks rustup
cargo install --locked cargo-xwin
git clone --branch belobug-linux https://github.com/4G0NYY/VIctory-Belobug-AMD-Linux
cd VIctory-Belobug-AMD-Linux
cp victory.example.toml victory.toml        # paths as Wine sees them: / is Z:\
scripts/linux/make-proton.sh                # a minute or two plus downloads; makes GE-Proton11-14-victory
```

`victory.toml` for a dump in `~/Games/title`:

```toml
[paths]
game_dir = 'Z:\home\you\Games\title'
cache_dir = 'Z:\home\you\.local\share\victory\cache'
data_dir = 'Z:\home\you\.local\share\victory\data'
```

`make-proton.sh` downloads GE-Proton if it is missing, applies GE's own Wine
patches to its source, builds only the wineserver and `ntdll.so` with
`scripts/linux/wineserver-views-tree.patch` and
`scripts/linux/ntdll-placeholder-regions.patch`, and puts a hard-linked copy of
GE-Proton with those two beside it. Steam lists the copy as
"GE-Proton11-14 (VIctory)". Pass another tag to build for it.

### Build and play

```sh
cargo xwin build --locked --profile diag -p victory --features diagnostics --target x86_64-pc-windows-msvc
scripts/linux/play.sh ~/Games/title/<the title's exe>
```

The first `cargo xwin` downloads Microsoft's C runtime and Windows SDK
libraries, under Microsoft's license. The first `play.sh` makes the Wine prefix
in `~/.local/share/victory/prefix` and installs `d3dcompiler_47`.

`play.sh` takes the settings `scripts/play.ps1` does: `--safe`,
`--ray-tracing`, `--build release`, and `--set NAME=VALUE` for anything else
(`--set VICTORY_D3D12_ADAPTER=7800`). `VICTORY_PROTON` and `VICTORY_PREFIX`
choose another Proton or prefix. To translate every shader ahead of time:

```sh
cd ~/.local/share/victory   # anywhere outside the repository
WINEPREFIX=$PWD/prefix ~/.local/share/Steam/compatibilitytools.d/GE-Proton11-14-victory/files/bin/wine \
    <repo>/target/x86_64-pc-windows-msvc/diag/victory.exe shaders 'Z:\home\you\Games\title\shaders.rpf'
```

### Differences under Wine

| | Effect |
|---|---|
| vkd3d-proton accepts what Windows refuses | `pipeline::host::tests::the_runtime_refuses_flags_it_does_not_know` and `root::tests::host_refusals_reach_the_title` fail |
| vkd3d-proton recurses without end on 6 of the title's compute shaders | the guard leaves those pipelines out (above); their dispatches are missing from the picture |
| A section opened in place (`OpenExistingHeapFromFileMapping`, or a view of one) | **`VICTORY_PORT_CONSTANTS=1` turns the picture black.** Wine's sections are memfd files; libdrm imports a host pointer with `AMDGPU_GEM_USERPTR_ANONONLY`, so the kernel refuses file-backed pages, and vkd3d-proton then gives the heap new memory of its own with only a warning ("Failed to import host memory"). Private memory imports fine (`VICTORY_INPLACE_PROBE=1`) |
| The same with a libdrm built without that flag (tried, not shipped) | the import works and the picture is right, but the frame is slower: 131 ms against 94. amdgpu walks the page tables of an imported region at every submission, 185 MB of 4 KiB pages about 60 times a frame (70 % of vkd3d-proton's submitting thread), and the card reads the constants from the PC's memory |
| The other renderer patches (`VICTORY_PORT_DESCRIPTORS`, `_CBV`, `_GUARD`, `_JOURNAL`) | the picture is right, the frame no faster here |
| `--console series-s` | no faster here (the card is not what limits the frame) |
| Write watches are page faults, and memory calls take one lock | more CPU per frame than on Windows |
| The relay (on by default, which makes `VICTORY_LATE_WAIT` 3) and `VICTORY_WIDE_BACK=1` | lost the device as loading ended in 3 of 4 runs on an RX 7900 XT, on an older fork ([#184](https://github.com/fxceless/victory-fork/issues/184)); not yet seen here. If it happens, try `--set VICTORY_RELAY=0 --set VICTORY_WIDE_BACK=0` |
| PC FSR 4 | AMD's SDK offers it to RDNA 4 only; leave `fidelityfx_dir` unset on other cards |

To run the tests under Wine, set
`CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_RUNNER` to the Proton copy's `wine`, with
`WINEPREFIX`, `WINEDLLOVERRIDES='d3d12,d3d12core,dxgi=n'` and
`VKD3D_CONFIG=descriptor_heap` as `play.sh` sets them, then
`cargo xwin test --target x86_64-pc-windows-msvc -p victory-gpu`.

## Where it stands on Windows (2026-11-26)

The measurements below come from one Windows 11 PC with an Intel i9-12900K,
64 GB of system RAM and a Radeon RX 7900 XTX (24 GB of dedicated video memory).
Ray tracing was off for these runs.

| | |
|---|---|
| City street, Series S profile, renderer patches 1, 2, 5, 6 and 7 on | about 45 ms a frame (about 22 fps, 44.9 ms in run merge-5) |
| Same, patches 1, 2, 5 and 6 | 45.6 ms, p95 47 ms |
| Same, patches 1, 2 and 5 | 47.3 ms (about 21 fps), p95 49 ms |
| Series X profile, patches 1+2 | about 53 ms (about 19 fps) |
| Same scene before the patches | 57-75 ms (13-17 fps) |
| Shaders the title uses that translate | all of them (25,790 of 25,985; the rest are unused geometry shaders) |
| Memory | about 30 GB of private memory, 10.5 GB of VRAM: **64 GB of RAM recommended** for now |

It started at 280 ms a frame in the same scenes three days earlier. What sets
the frame now is the one thread that submits the title's work to the card
(about 40 ms); the card itself needs about 36 ms and now waits about 7 ms a frame with nothing queued.

### Reports from other GPUs

| GPU and build | What the contributor observed |
|---|---|
| Radeon RX 9060 XT (16 GB), `cd8dfc0` with local changes | In the same Series X interior at 1080p, the game averaged 19.8 fps with ray tracing off and 15.6 fps with it on. Indirect lighting showed white patches and dark smears. [Run settings and results](https://github.com/Belobug/VIctory-Belobug-AMD/issues/313) |
| GeForce RTX 3090 (24 GB), `a-publier@cd8dfc0` | The prison rendered. Two warm Series S runs averaged 545 and 532 ms per frame. The contributor reported 10.0 and 10.2 GB of VRAM in those runs. [Run settings and results](https://github.com/Belobug/VIctory-Belobug-AMD/issues/333) |
| Intel Arc B580 (12 GB), revision unreported | Startup and initial menu navigation worked. Further menu interaction slowed to about 0.7 fps before D3D12 device removal. [Crash report](https://github.com/Belobug/VIctory-Belobug-AMD/issues/98) |

The 10.5 GB of VRAM in the RX 7900 XTX table is the usage reported for that run.
Memory use and frame time depend on the scene and settings. The [ray-tracing notes](docs/fork-ray-tracing.md)
describe which lighting paths run and the remaining rendering issues.

### Renderer patches (off by default while they are tested)

| Switch | What it does |
|---|---|
| `VICTORY_PORT_CONSTANTS=1` | The title's 174 MB constants heap is read by the card where the title writes it: no uploads, no fills |
| `VICTORY_PORT_DESCRIPTORS=1` | The title's descriptor-table stores are patched (byte-checked) to report the slots they write, instead of a scan of ~600,000 slots a frame |
| `VICTORY_PORT_CBV=1` | Translated shaders read constant buffers in place as raw bytes (~22,000 fills a frame to none; -4.7 ms) |
| `VICTORY_PORT_GUARD=1` | The write guards' lock is shared by faults and refreshes, with a claim per 64 KiB block; the submission's planning runs beside it (title threads' waits 29 ms to ~2 ms a frame; -2 ms) |
| `VICTORY_PORT_JOURNAL=1` | The heaps' records are asked for at the title's submit, and the journal's notes are split into 64 parts with locks of their own (the submit thread's waits ~5 ms + 1 ms to ~0.3 ms; -1 to -3 ms) |

### Other switches

| Switch | What it does |
|---|---|
| `--console series-s` | The Series S profile: 1080p output, about 5 ms faster, a softer picture |
| `VICTORY_OUTPUT=1920x1080` | The title renders to that output size itself (Series X profile; about 16 ms less card time) |
| `VICTORY_FRAME_INTERVAL_MS=16.667` | Lets the title go above 30 fps (menus and videos reach 60; the game's clock stays right) |
| `VICTORY_AMBIENT_SETTLE` | How fast light settles after walking indoors (on by default, `250,3`; `0` turns it off) |
| `VICTORY_TEXTURE_STORE=1` | Converted textures kept between runs (about 8 ms a frame for now: off) |
| `VICTORY_KBM_GTA=1` | Optional GTA V PC-style keyboard and mouse mapping on the stand-in pad: `F2` or `` ` `` (`~`) toggles mouse-look and auto-hides the cursor while locked (`Esc`/`P`/focus loss unlocks and restores it), LMB/RMB = RT/LT, MMB/`C` = R3, `Shift` = A, `Space` = X, `R` = B, `F` = Y, `Tab` = LB, `Q` = RB, `Ctrl` = L3, `E` = D-pad Right, `V` = View. Tune with `VICTORY_MOUSE_SENS` (default `1.0`) and `VICTORY_MOUSE_INVERT_Y=1` (or pass via `scripts\play.ps1 -More @{VICTORY_KBM_GTA='1'}`) |

What is known to be wrong:

- Trees, signs and far objects flicker in the distance in some places.
- Lighting is too bright or too dark after walking indoors, until the title has
  run for a while; rooms with little direct light are too dark without `-RayTracing`.
- Textures of what just came into view appear late while the title streams.
- The first run of a new build stutters while the driver makes pipelines
  (`victory warm` makes them ahead).
- Recording a frame in the world makes the title's own watchdog end it.

## Running it on Windows

You need Windows 10/11 x64, a CPU with AVX2, a Direct3D 12 GPU with shader
model 6.6 and mesh shaders, Rust (the toolchain is pinned), the MSVC build
tools, and your own dump of the title.

```powershell
git clone https://github.com/avatarmanz/VIctory-7900XTX
cd VIctory-7900XTX
copy victory.example.toml victory.toml      # then set your paths, outside this folder
cargo build --locked --profile diag -p victory --features diagnostics
scripts\play.ps1 -Exe <path of your copy's executable>
```

The launcher requests light device removal diagnostics (DRED) by default with
`-Build diag`. DRED requires `--features diagnostics`. For a release binary
built with that feature, request DRED with
`-Build release -More @{VICTORY_D3D12_DRED='light'}`.

`scripts\play.ps1 -Safe` leaves out the newest, faster ways; try it first when
something is wrong. `-RayTracing` turns the title's ray-traced indirect light on.

For PC FSR 4.1.2, set `[paths].fidelityfx_dir` in `victory.toml` or
`VICTORY_FIDELITYFX_DIR` to the folder containing AMD's signed
`amd_fidelityfx_upscaler_dx12.dll`. Use the DirectX 12 upscaler in
`Kits/FidelityFX/signedbin`. [AMD FSR SDK 2.4.0](https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/tree/v2.4.0/Kits/FidelityFX/signedbin)

`scripts\play.ps1 -Exe <path> -Fsr4K quality` selects 2560×1440 input for
the retail 1.0.2.1 Series X 4K SDR profile. `balanced` selects 2258×1270
and `performance` selects 1920×1080. All three output 3840×2160. With
`victory run` directly, set `VICTORY_FSR_4K` to the preset name.
AMD's SDK offers FSR 4.1.2 for some cards only. Where it does not, the
newest FSR 3.1 it offers is used in its place and the log says so; its
picture differs from FSR 4's. Where it offers neither, the run stops
before the title starts and names the versions that were offered.
The log reports the provider at context creation and the actual input and
output sizes at the first successful temporal dispatch. The title profile
and PC FidelityFX bridge were ported from [DexNom/VIctory](https://github.com/DexNom/VIctory/commit/ab34a8b21477c94da2a6cf07249138e8bc84602e).

On a hybrid-graphics PC, the runtime and offline pipeline checks prefer a
high-performance adapter with Shader Model 6.6. The runtime logs its adapter
name, PCI vendor and device IDs, and dedicated VRAM. Set
`VICTORY_D3D12_ADAPTER` to a zero-based DXGI index or part of the adapter's
name to select it explicitly. With the launcher, pass
`-More @{VICTORY_D3D12_ADAPTER='NVIDIA'}`.

Before the first run, ahead of time (both can be stopped and go on later):

```powershell
target\diag\victory.exe shaders <the shader archives>   # every shader translated, minutes
target\diag\victory.exe warm --used                     # pipelines earlier runs drew with, for a new driver or build
```

Commands, debugging switches and upstream's own description:
[docs/README-fxceless.md](docs/README-fxceless.md). Every `VICTORY_...` switch is
described in a comment where it is read.

## What is different here

In short; the reasons and the measurements are in [docs/findings.md](docs/findings.md).

- **List calls are written down, not carried out, on the title's threads**
  (`VICTORY_THIN`): eight threads of ours translate them.
- **Submissions are prepared by a thread of ours and joined**
  (`VICTORY_ASYNC_SUBMIT`, `VICTORY_JOIN_PARTS`), with what can be spread over
  threads spread: refreshes, compares (AVX2), descriptor records, landings.
- **What shaders wrote comes back beside the write guards**, by the dwords that
  changed, on a thread of its own (`VICTORY_RELAY`, `VICTORY_LAND`).
- **Buffer fills that need bytes still on the card are done on the card**
  (`VICTORY_CARD_STEPS`) instead of waiting for it.
- **The title's writes are caught more cheaply**: one view opened at a fault,
  blocks that rest, places in the title's code that look before they write.
- **Textures go up on a copy queue of their own** and a slot shows one only after
  its upload ran, which also ended a device loss that came every 15 minutes or so.
- **Boats float**: textures that shaders write and the title's CPU reads go back
  to title memory (from fxceless and Geckomacabre, on by default here).
- **Frame record and replay** with per-pass times and shader variants compared
  turn by turn ([docs/replay.md](docs/replay.md)).

## Credits

This is a tree of other people's work with more on top. The history is kept, and
commits taken from elsewhere name the commit and its author.

- **[VIctory](https://github.com/Marvisak/VIctory)** by Marvisak and its
  contributors: the loader, the runtime services, the Direct3D 12 back end and
  the shader recompiler.
- **[fxceless/victory-fork](https://github.com/fxceless/victory-fork)**: the fork
  this one started from, and the people whose pull requests it carries.
- **[DexNom/VIctory](https://github.com/DexNom/VIctory)**: ray tracing fixes,
  cube gradients, sparse textures.
- **[Belobug/VIctory-Belobug-AMD](https://github.com/Belobug/VIctory-Belobug-AMD)**:
  the ambient light idea, pipeline workers, and work by romainhedouin.
- **[FQY55kai/ZJOU-VICTORY](https://github.com/FQY55kai/ZJOU-VICTORY)**.
- **[myokex/victory-amd](https://github.com/myokex/victory-amd)**: the guard over
  every view of a page (with Spexivus, joroyt and tightfall), and Joshua Odom's
  reads into title memory.
- **Geckomacabre** and **cxy0072019-sketch**: the texture read-back.
- **[XCL](https://github.com/ivall/xcl)** (GPL-2.0-only) was read for how the same
  title behaves under another layer; no code of it is here.
- This fork's changes were made with [Claude Code](https://claude.com/claude-code).

## License

GPL-3.0-or-later, as VIctory. See [LICENSE](LICENSE); the one file that is not
covered is named in [docs/asset-policy.md](docs/asset-policy.md).
