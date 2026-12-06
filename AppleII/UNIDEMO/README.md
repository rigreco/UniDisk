# UNIDEMO — UniDisk 3.5 as a co-processor for the Apple II

UNIDEMO is a bootable ProDOS disk (`UNIDEMO1.po`, volume `/UNIDEMO/`) that shows
how to use an Apple **UniDisk 3.5** drive as a small **co-processor** for an
Apple IIc, or for any Apple II fitted with a **LIRON** disk controller card.
The drive contains its own 65C02 running at 2 MHz with 2 KB of RAM.
Through the SmartPort protocol the Apple II can download a routine into the
drive's RAM, run it there, and read the results back — integer and
floating-point arithmetic, memory dumps, graphics calculations and more.

When the disk boots, the menu shows:

```
        ** UNIDEMO V1.1 **
     UNIDISK 3.5 CO-PROCESSOR
          UNIT: 1
```

## Requirements

- A **UniDisk 3.5** drive connected to either:
  - an **Apple IIc** (3.5 ROM) through its SmartPort, or
  - an **Apple II / II Plus / IIe** with a **LIRON** 3.5 controller card.

  The disk is developed and tested on a real Apple IIc.
- The demos run **inside the UniDisk 3.5** (its own 65C02, 2 KB of RAM and
  8 KB of ROM), so they need the real hardware. Standard Apple II emulators do
  not emulate the drive's internal CPU: with them the menu loads, but the
  calculations do not work.
- To build from source: see [Building](#building).

## Warning: possible data loss

The RW menu and the Mac disk tool **write to the 3.5" floppy inserted in the
UniDisk** and can **format** it: whatever is on that floppy can be lost. Use a
blank or expendable floppy, and check the unit number when more than one drive
is connected. The software is provided **as is, without warranty** (GPL v3):
the author is not responsible for lost data, damaged floppies or damaged
drives.

## The main menu

| Key | Entry | What it does |
|-----|-------|--------------|
| `M` | Memory dump | Dumps a range of pages (0–255) of the drive's address space — its 2 KB RAM, I/O chips and 8 KB ROM — and optionally saves it with `BSAVE`. |
| `1` | Integer 1-byte | Adds two 8-bit numbers on the drive and checks the result against the Apple's own. |
| `2` | Integer 2-byte | Same, with 16-bit numbers. |
| `N` | N-integer sum | Computes 1+2+…+N on the drive. |
| `F` | FP operations | Floating-point submenu: add, multiply, square root, using Wozniak's floating-point routines running on the drive. |
| `P` | Parabola HGR | Plots y = x² on the hi-res screen, with every point computed by the drive. |
| `R` | RW menu | The 512-byte channel menu (see below). |
| `L` | Lissajous demo | Compares an Apple-only computation (1 MHz) with the drive helping (2 MHz). |
| `U` | Change unit | Selects which SmartPort device is used as co-processor. |
| `Q` | Exit | Back to BASIC. |

At start-up the disk loads the shared SmartPort kernel (`SPKERN`), scans the
SmartPort chain and lists every device found, then lets you pick the unit.

### The "classic" method

The routines in `INT/`, `FP/`, `DUMP/` and `LISSA/` use the original 2015
technique: SmartPort `Control` calls (SetDWLoad / DWLoad / Run) download a
payload into the drive's RAM and execute it; the results are read back with a
`Status` call. The payload stays in the drive's RAM until power-off, so
repeated calls only need to send the new operands.

### RW menu — the 512-byte channel

`RWMENU` (in `/UNIDEMO/RW/`) uses a bidirectional 512-byte channel, so it
works with a disk inserted and the drive acting through ordinary
`ReadBlock`/`WriteBlock` calls.

| Key | Entry |
|-----|-------|
| `1` / `2` / `N` | 1-byte add, 2-byte add, sum 1..N |
| `D` | Memory dump |
| `F` | FP calculator (add, subtract, multiply, divide) |
| `P` / `G` | Parabola on HGR, single unit / multi-unit |
| `C` | **CPE demo** — copy protection engineering (see below) |
| `I` | Device info: the SmartPort Device Information Block (DIB) |
| `W` | Write-protect check |
| `M` | Mac disk tool |
| `U` | Change unit |

**CPE (`UCPE.BAS`)** demonstrates copy protection engineering through a
firmware hook and the drive's mark table: activate/deactivate write
protection, test a write, activate custom marks or restore the default ones,
format a "sign block", and verify the signature.

### Mac disk tool (`UMACDK`)

Lets the Apple II work with **Macintosh 400K/800K floppy disks** through the
UniDisk 3.5: volume info, catalog, read/write/hex-dump blocks, format 400K or
800K (and ProDOS), **create MFS files**, restore the drive's own firmware, and
receive a disk image over the serial port. `MACWRITE` and `MACCHECK` write and
checksum-verify a disk image sent from a Mac.
The Mac side of that transfer is the
[Mac Image Writer](mac-image-writer-macos/README.md) script, with a step-by-step
guide.

## Disk layout

```
/UNIDEMO/
  PRODOS, BASIC.SYSTEM   ProDOS 2.4.3 (bootable)
  STARTUP                main menu (Applesoft)
  SPKERN                 shared SmartPort kernel, loads at $6000
  BINLOADER              serial binary loader
  DUMP/   UDUMP                           memory dump
  INT/    UCALC1 UCALC2 UCALCN            integer demos
  FP/     CONV3P CONV4P CONV5P            Applesoft <-> drive FP converters
          UCALCFP UCALCFM UCALCFP2
          UCALCFM2 USQRT                  FP add / multiply / square root
  RW/     RWMENU UCPE.BAS                 512-byte channel menus
          UNIIO UADD UADD2 UNADDN UFPMATH
          UCPE UDUMPRW                    channel modules
  TEST/   UDIB UWPCHK                     device info, write-protect check
  LISSA/  ULISSA ULISSAH                  Lissajous demo
  MAC/    UMACDK UMACDK.BAS               Mac disk tool
          MACWRITE MACCHECK
```

## Source tree

The sources in this folder mirror the disk:

```
SPKERN.s smartport.s spkern_api.s display.s input.s   kernel and shared constants
includes/rwchannel.s                                  512-byte channel definitions
utils/BINLOADER.s                                     serial receiver (Mac tools)
memory-dump/UDUMP.s
integer/       UCALC1 UCALC2 UCALCN payload_1byte
fp-converter/  Conv3p Conv4p Conv5p
fp/            UCALCFP UCALCFM UCALCFP2 UCALCFM2 USQRT USQRTP
lissajous/     ULISSA ULISSAH
rw-test/       UNIIO UADD UADD2 UNADDN UFPMATH UCPE UDIB UWPCHK UDUMPRW
mac/           UMACDK.s
bas/           STARTUP RWMENU UCPE UMACDK MACWRITE MACCHECK (Applesoft)
build.sh       assembles everything and builds build/UNIDEMO1.po
```

## Building

Requirements: [Merlin32](https://github.com/digarok/merlin32),
[Cadius](https://github.com/digarok/cadius), ProDOS 2.4.x (the `PRODOS` and
`BASIC.SYSTEM` files), Python 3 and
[bastoken](https://github.com/KrisKennaway/bastoken) to tokenize the
Applesoft programs.

```
PRODOS_DIR=/path/to/PRODOS.2.4.3 BASTOKEN="python3 /path/to/bastoken.py" ./build.sh
```

`build.sh` honours `MERLIN`, `CADIUS`, `PRODOS_DIR` (default
`../../PRODOS.2.4.3`), `BASTOKEN` and `OUT` (default `build`). The result is
`build/UNIDEMO1.po`, a 140 KB ProDOS volume named `UNIDEMO`.

ProDOS file types used: Applesoft programs are `FC` / `$0801`; binary modules
are `06` with their load address as aux type (`$8000` for most, `$9000` for the
FP modules, `$6000` for SPKERN, `$0300` for BINLOADER, `$0505` for ULISSA).

### Continuous integration and releases

The `CI - UNIDEMO` workflow (`Build-UNIDEMO.yml`) runs the same build on every
change to this folder and uploads `UNIDEMO1.po` as an artifact, so anyone who
forks the repository can rebuild the disk. The ready-made disk image is
available from the repository's **Releases**.

## Running it

1. Write `UNIDEMO1.po` to a disk with your disk-transfer tool of choice (it is
   a 140 KB ProDOS-order image).
2. Boot the Apple II from it. `STARTUP` loads automatically.
3. Pick the UniDisk unit when asked (the choice is automatic if there is only
   one device), then use the menu.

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
