# UNIDEMO 2 — asynchronous co-processing with the UniDisk 3.5

UNIDEMO 2 is a bootable ProDOS disk (`UNIDEMO2.po`, volume
`/UNIDEMO2/`) and the follow-up to [UNIDEMO](../UNIDEMO/README.md). It
shows the Apple **UniDisk 3.5** working as a real **co-processor** for an
Apple IIc, or for any Apple II fitted with a **LIRON** disk controller card:
the drive's own 65C02 (2 MHz, 2 KB of RAM) computes **in the background**
while the Apple II draws, and with two or three UniDisk drives on the chain
the work is split between them, so **more drives = faster**.

Where UNIDEMO used SmartPort `Control`/`Status` calls and the 512-byte
channel, UNIDEMO 2 uses a new technique: a small **command-level hook**
installed in the drive's RAM. It answers two custom commands (the unused
SmartPort command codes `$06` and `$07`) directly from the drive's memory,
without touching the floppy, and can leave the drive running its own compute
loop between one command and the next.

When the disk boots, the menu shows:

```
======= UNIDEMO2 =======
      BY RICCARDO GRECO
  >> 3 UNIDISK 3.5 READY <<
```

## Requirements

- One to three **UniDisk 3.5** drives connected to either:
  - an **Apple IIc** (3.5 ROM) through its SmartPort, or
  - an **Apple II / II Plus / IIe** with a **LIRON** 3.5 controller card.

  The demos work with a single drive; the 3D and Mandelbrot demos use up to
  three drives, and their last phase needs all three. A fourth drive on the
  chain is detected and used by `[1]` and `[H]`; the 3D and Mandelbrot demos
  use the first three.
- The demos run **inside the UniDisk 3.5** (its own 65C02, 2 KB of RAM and
  8 KB of ROM), so they need the real hardware. Standard Apple II emulators do
  not emulate the drive's internal CPU: with them the menu loads, but the
  demos do not work.
- No floppy is needed in the UniDisk drives: the demos never read or write
  the 3.5" disk.
- To build from source: see [Building](#building).

## Warning: use at your own risk

These demos load their own code into the UniDisk's RAM and **take control of
the drive**: they patch the firmware's command handling and, in the async
demos, keep the drive's processor busy in a loop of their own. The demos
never read or write the 3.5" floppy, but while they run the drive does not
behave like a normal disk drive.

- **Remove any floppy from the UniDisk drives** before starting the demos,
  so no disk can be touched if something goes wrong.
- Always leave a demo with its own keys (`Q` or any key, as shown on screen):
  every demo removes its hook from the drives on the way out.
- If a demo is interrupted (reset, crash, power loss of the Apple II) a drive
  can stay hooked and stop answering. **Switch the UniDisk off and on**: the
  hook lives only in the drive's RAM, and power-cycling always restores the
  factory state.
- Do not use these drives for normal disk work until the demo has returned to
  the menu, or until they have been power-cycled.

**The drives themselves.** The UniDisk 3.5 is a drive built in the 1980s, and
these demos use it in a way it was never designed for. Long or repeated runs
put extra stress on it:

- **Electrical and thermal**: in the async demos the drive's processor and
  logic run without pause for as long as the demo is on, and the drive's
  aging components (power supply, capacitors, chips) work harder and get
  warmer than in normal use.
- **Mechanical**: switching the drives off and on many times, and repeated
  setups and resets, wear the power switch, the connectors and the drive
  mechanism.

Do not leave the demos running for hours, let the drives rest between long
sessions, and stop at once if a drive gets unusually hot, makes strange
noises or behaves erratically. Drives in poor condition (old capacitors, dirty
contacts) are more at risk.

The software is provided **as is, without warranty** (GPL v3): the author is
not responsible for lost data, damaged floppies, or damage of any kind,
electrical or mechanical, to the UniDisk drives, the Apple II or any other
equipment, including damage caused by heavy or prolonged use of these
procedures.

## The main menu

```
-- BASICS --
[1] STAGE 1    COMMAND-HOOK BASICS
[I] IDENTIFY   WHAT IS CONNECTED?
-- 3D ASYNC (MORE DRIVES = FASTER) --
[P] LISSAJOUS 3D       KNOT CURVE
[B] CUBE ASYNC 8-BIT   CLOUD 127/RD
[D] CUBE ASYNC 16-BIT  CLOUD 256/RD
[F] CUBE FILLED 16-BIT FACES
[T] TORUS ASYNC 16-BIT DONUT 256/RD
[M] MANDELBROT ASYNC   FRACTAL 4.12
-- CONCEPT --
[H] ASYNC HEARTBEAT    DRIVE IN BG
[Q] QUIT TO BASIC
```

| Key | Entry | What it does |
|-----|-------|--------------|
| `1` | Stage 1 | The command hook, step by step: install it, check that the drive answers, get a batch of values back in one command (see below). |
| `I` | Identify | Lists every device on the SmartPort chain and says which ones can be used as co-processors. |
| `P` | Lissajous 3D | A rotating 3D Lissajous knot of 128 points. |
| `B` | Cube 8-bit | A rotating cube made of a cloud of 108 points, 8-bit coordinates. |
| `D` | Cube 16-bit | A denser cube, 252 points, 16-bit coordinates. |
| `F` | Filled cube | A cube with its six faces filled with points, 216 points. |
| `T` | Torus | A rotating torus ("donut") of 16 × 16 = 256 points. |
| `M` | Mandelbrot | The Mandelbrot set computed in 4.12 fixed point and drawn in dithered hi-res. |
| `H` | Async heartbeat | Shows the drive counting in the background while the Apple II does other work. |
| `Q` | Quit | Back to BASIC. |

At start-up the disk loads the shared SmartPort kernel (`SPKERN`, the same one
used by UNIDEMO), scans the SmartPort chain and shows how many UniDisk 3.5
drives are ready. If none is found, the menu says so and `[I]` explains why.

### Phases: watch the speed-up

The 3D demos (`P`, `B`, `D`, `F`, `T`) and the Mandelbrot (`M`) all work the
same way. First a short help screen; press **RETURN** to start. Then:

| Phase | Who computes |
|-------|--------------|
| 0 | The Apple II alone (the baseline, at 1 MHz). |
| 1 | One UniDisk, in the background. |
| 2 | Two UniDisks, each computing its own share of the points. |
| 3 | Three UniDisks. |
| 4 | Three UniDisks **and** the Apple II together, each with a share sized on its measured speed (`P`, `D`, `F`, `T`, `M` only). |

- **SPACE** moves to the next phase. Phases that need more drives than are
  connected are skipped, and after the last one the demo goes back to phase 0.
- **Any other key** stops all the drives and returns to the menu.
- In the 3D demos a frame counter shows the current phase and the number of
  frames drawn since the phase started (`Pn Fddddd` at the bottom left of the
  screen; in `[B]` it is on the text line at the bottom). More drives means
  more frames in the same time.

In `P`, `D`, `F` and `T` the drives never wait for the Apple II: as soon as a
frame has been read, each drive starts computing the next one on its own. The
Apple II only collects the points and draws them, using two hi-res pages (no
flicker) and erasing only the points of the old frame. `[B]` is the earlier,
simpler version of the same idea: the Apple II starts every frame on the
drives, and clears the screen while they compute.

### `[M]` Mandelbrot

The fractal is heavy: in phase 0 the Apple II alone is about half as fast
as one UniDisk and takes several minutes for the whole picture, so there is
no need to wait.

- Keys **`0`–`4`** jump straight to that phase, even while a picture is
  being drawn.
- **SPACE** goes to the next phase, **any other key** returns to the menu.

The image is 140 × 92 samples, drawn as 2 × 2 hi-res blocks with a dither
pattern (5 grey levels), up to 31 iterations per sample. It is split into 46
strips of two rows; each drive computes a strip, sends it back and starts the
next one by itself.

The strips do not all cost the same: those crossing the inside of the set
take more than four times longer than those near the edge. So the strips
are not shared out in equal numbers: in phase 3 the middle drive, which gets
the inside of the set, has fewer strips (18 + 10 + 18), and in phase 4 the
Apple II takes its strips more often. This makes phases 3 and 4 about 30%
faster than an even split.

### `[1]` Stage 1 — the command hook

| Key | Entry |
|-----|-------|
| `S` | **Setup**: downloads the code into the selected drive and installs the hook (running it again on the same drive is harmless) |
| `1` | **Signature**: sends command `$06`; the drive must answer `206 225 25 133` (`*** HOOK WORKS! ***`) |
| `2` | **Parabola**: sends command `$07`; the drive returns 200 values computed by finite differences, in one command. With the default coefficients they start `32 35 39 44 50 57 65 74 …` |
| `P` | **Params**: sets the parabola coefficients Y0, D0, DD (for example 0, 1, 2 gives the squares 0 1 4 9 16 …), then use `[2]` again |
| `M` | **Multi**: setup and signature check on every drive, with a verdict per unit |
| `U` | Change unit |
| `R` | **Restore**: removes the hook from the drives where it was installed |
| `Q` | Restore and back to the main menu |

Run `[S]` then `[1]` on one drive first; use `[M]` once that works.

### `[H]` Async heartbeat

The drive runs a loop of its own that increments a 24-bit counter, and goes
on counting between one SmartPort command and the next. The Apple II reads
the counter while it prints: the counter grows even though the Apple II is
busy doing something else, which proves the drive is really computing in the
background.

| Key | Entry |
|-----|-------|
| `1` | Single: one drive counts in the background; any key stops it |
| `M` | Multi: all drives count in parallel, one line per unit |
| `U` | Change unit |
| `Q` | Removes the hook from the drives it used and goes back to the main menu |

### `[I]` Identify

Lists every SmartPort device with its name and size:

- `UNIDISK 3.5 … OK` — usable as a co-processor;
- `APPLE 3.5 … NO CO-PROC` — an Apple 3.5 Drive, which cannot run code;
- `OTHER` — any other SmartPort device.

The internal 5.25" drive is not a SmartPort device, so it is not listed.

## How it works

1. **Download.** The Apple II copies a small program (the *payload*, at most
   763 bytes) into the drive's RAM at `$0505`, using the SmartPort download
   and execute calls.
2. **Hook.** The payload patches the drive firmware's command dispatch in RAM
   so that commands `$06` and `$07` reach it; every other command still goes
   to the normal firmware.
3. **Async loop.** On a `$07` the payload enters its own loop and computes its
   share of the points while the bus is idle. A `$06` returns the finished
   points in the reply packet (up to 512 bytes), and the payload immediately
   starts on the next frame. A final `$07` stop command returns control to
   the firmware.

Each demo has two binaries on the Apple II side: a module at `$8000` that
contains the payload and talks to the drives, and the demo program at `$8A00`
(`$8D00` for `[B]`) that splits the work, draws the frames and handles the
phases.

The hook lives in the drive's RAM, so **switching the UniDisk off and on
removes it** and restores the drive to its normal state. If a drive stops
answering after an interrupted demo, power-cycle it.

## Disk layout

```
/UNIDEMO2/
  PRODOS, BASIC.SYSTEM     ProDOS 2.4.3 (bootable)
  STARTUP                  main menu (Applesoft)
  SPKERN                   shared SmartPort kernel, loads at $6000
  STAGE1   UCMD            [1] command-hook basics
  AKDEMO   AKNOTC  AKPROG  [P] Lissajous 3D knot
  AKDEMOC  AKCUBC  AKPROGC [B] cube 8-bit
  AKDEMO2  AKCUB2C AKPROG2C [D] cube 16-bit
  AKDEMOF  AKFACEC AKPROGF [F] filled cube
  AKDEMOT  AKTORC  AKPROGT [T] torus
  AKDEMOM  UMANDC  UMANDH  [M] Mandelbrot
  AHEART   AHEARTC         [H] async heartbeat
```

For each demo the first file is the Applesoft launcher, the second the
drive module (`$8000`), the third the demo program.

## Source tree

```
../UNIDEMO/   SPKERN.s smartport.s spkern_api.s ...   shared kernel (same as UNIDEMO)
stage1/       UCMDPL.s  UCMD.s                        [1] command hook: payload, module
async/        AHEARTPL.s AHEARTC.s                    [H] heartbeat: payload, module
knot/         AKNOTPL.s gen_aknotc.py  AKPROG.s       [P] Lissajous 3D knot
cube8/        AKCUBPL.s gen_akcubc.py  AKPROGC.s      [B] cube 8-bit
cube16/       AKCUB2PL.s gen_akcub2c.py AKPROG2C.s    [D] cube 16-bit
faces/        AKFACEPL.s gen_akfacec.py AKPROGF.s     [F] filled cube
torus/        AKTORPL.s gen_aktorc.py  AKPROGT.s      [T] torus
mandelbrot/   MANDPL.s  gen_umandc.py  UMANDH.s       [M] Mandelbrot
tools/        gen_model.py   3D models and lookup tables used by the generators
              gen_inline.py  embeds the UCMDPL / AHEARTPL payloads in their modules
bas/          STARTUP STAGE1 AKDEMO AKDEMOC AKDEMO2 AKDEMOF AKDEMOT AKDEMOM AHEART
build.sh      assembles everything and builds build/UNIDEMO2.po
```

In each demo folder the first file is the **payload** (the code that runs in
the drive, at `$0505`), the second the generator of the **`$8000` module**
(the Apple II side that downloads the payload and talks to the drives), the
third the **demo program**. The `$8000` modules are not in the tree: the
generator writes them (`AKNOTC.s`, `AKCUBC.s`, `AKCUB2C.s`, `AKFACEC.s`,
`AKTORC.s`, `UMANDC.s`) from the assembled payload, so module and payload
can never drift apart. `UCMD.s` and `AHEARTC.s` are written by hand and
include their payload through two small files made by `gen_inline.py`.

## Building

Requirements: [Merlin32](https://github.com/digarok/merlin32),
[Cadius](https://github.com/digarok/cadius), ProDOS 2.4.x (the `PRODOS` and
`BASIC.SYSTEM` files), Python 3,
[bastoken](https://github.com/KrisKennaway/bastoken) to tokenize the
Applesoft programs, and the [UNIDEMO](../UNIDEMO/) folder next to this one
(the kernel sources are shared).

```
PRODOS_DIR=/path/to/PRODOS.2.4.3 BASTOKEN="python3 /path/to/bastoken.py" ./build.sh
```

`build.sh` honours `MERLIN`, `CADIUS`, `PYTHON`, `PRODOS_DIR` (default
`../../PRODOS.2.4.3`), `BASTOKEN` (required) and `OUT` (default `build`). It
works on a copy of the sources under `build/src/`, so the source tree never
gets generated or assembled files. The result is `build/UNIDEMO2.po`, a
140 KB ProDOS volume named `UNIDEMO2`.

The order for each demo is: assemble the payload, run its generator,
assemble the `$8000` module, assemble the demo program. `build.sh` stops if
a payload is larger than 763 bytes (the free RAM in the drive) or if a demo
program does not end below `$9600` (where ProDOS keeps its buffers), and
checks that every file is on the disk.

ProDOS file types used: Applesoft programs are `FC` / `$0801`; binary modules
are `06` with their load address as aux type (`$8000` for the drive modules,
`$8A00` for the demo programs, `$8D00` for `AKPROGC`, `$6000` for SPKERN).

The ready-made disk image is available from the repository's **Releases**
(tag `unidemo-v2.0`).

## Running it

1. Write `UNIDEMO2.po` to a disk with your disk-transfer tool of choice
   (it is a 140 KB ProDOS-order image).
2. Boot the Apple II from it. `STARTUP` loads automatically and finds the
   UniDisk drives by itself.
3. Pick a demo from the menu. In the 3D and Mandelbrot demos press SPACE to
   add one drive at a time and watch the speed change.

## Acknowledgements

Thanks to the authors of the tools this project is built with:

- **Antoine Vignau** and **Olivier Zardini** ([Brutal Deluxe Software](https://brutaldeluxe.fr/)), authors of [Merlin32](https://brutaldeluxe.fr/products/crossdevtools/merlin/) and [Cadius](https://brutaldeluxe.fr/products/crossdevtools/cadius), used to assemble the sources and to build the ProDOS disk image.
- **Kris Kennaway**, author of [bastoken](https://github.com/KrisKennaway/bastoken), the Applesoft tokenizer.
- **John Brooks**, maintainer of [ProDOS 2.4.x](https://prodos8.com/), the operating system on the disk.
- **Dagen Brock** ([digarok](https://github.com/digarok)), for his maintained [Merlin32](https://github.com/digarok/merlin32) and [Cadius](https://github.com/digarok/cadius) repositories and the GitHub Actions that install them in CI.
- **David Schmidt**, author of [ADTPro](https://sourceforge.net/projects/adtpro), used to transfer software to real hardware.

And thanks to the whole **Apple II community**, whose answers, documentation and projects have been a constant help and inspiration.

## License

GPL v3 — see the `LICENSE` file in the repository.

Apple, Apple II, Apple IIc, UniDisk 3.5 and ProDOS are trademarks of Apple Inc.
This project is not affiliated with or endorsed by Apple.
