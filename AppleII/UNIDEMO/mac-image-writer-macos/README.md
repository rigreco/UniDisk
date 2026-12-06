# Mac Image Writer

Writes a Macintosh 400K or 800K disk image onto a real 3.5" floppy inside a
**UniDisk 3.5**, sending the image from a Mac over a serial cable to an
**Apple IIc**. The IIc runs the `MAC DISK TOOL` of the UNIDEMO disk, which
receives each block and writes it to the floppy through the UniDisk.

It is the way to get a bootable Mac system disk (for example System Tools)
onto a real 3.5" floppy using only an Apple IIc, a UniDisk 3.5 and a Mac.

> **No disk image is included.** Mac OS disk images are copyrighted and
> cannot be redistributed. Use an image of a disk you own (for example one
> you dumped from a floppy you possess).

## Warning: data loss

This tool **overwrites the whole content** of the 3.5" floppy in the UniDisk,
and with `FORMAT FIRST? F` it **formats it** first. Everything that is on
that floppy is lost.

- Use a blank floppy or one whose content you do not need. **Check the unit
  number** (`UNIT`): if you have more than one UniDisk, a wrong number writes
  on the wrong floppy.
- The software is provided **as is, without warranty** (GPL v3). The author
  is not responsible for lost data, damaged floppies or damaged drives.
- An interrupted transfer leaves a half-written floppy that does not work:
  repeat the whole transfer.
- Keep a copy of the image you are writing, and do not use disks you cannot
  replace.

## Tested configuration

The setup described here is designed for, and **tested on, an Apple IIc**
with a UniDisk 3.5. With suitable changes it can be adapted to other
Apple II models (for example an Apple II, II+ or IIe with a LIRON 3.5
controller card and a serial port), but this has **not** been tested: the
IIc serial port 2, the `MACWRITE` receiver and the SmartPort calls are the
parts that would need adapting.

## What you need

- An **Apple IIc** with a **UniDisk 3.5** connected.
- The **UNIDEMO** disk (see the Releases page of this repository), booted from the
  IIc's internal 5.25" drive.
- A blank or rewritable **3.5" floppy** (400K or 800K) in the UniDisk.
- A **serial cable** from the IIc **modem port (port 2)** to the Mac: the
  same cable and USB-serial adapter normally used to run **ADTPro**.
- A Mac with **Python 3.8+**. `pyserial` is recommended
  (`pip3 install pyserial`); without it the script uses a built-in fallback.
- A Mac disk image: raw `.dsk` / `.img` (409600 or 819200 bytes) or
  DiskCopy 4.2 (`.image` / `.dc42`). The size and format are detected
  automatically.

## Quick start

1. Prepare the Apple IIc (see [On the Apple IIc](#on-the-apple-iic)) until it
   shows `AFTER STARTING PRESS A KEY HERE`.
2. On the Mac, in this folder, either double-click `run.command` (drag the
   image into the window when asked), or run:

   ```
   python3 mac-image-writer.py IMAGE.dsk --write --port /dev/cu.usbserial-XXXX --baud 115200
   ```

3. When the Mac says it is waiting, press a key **on the IIc**. The transfer
   starts.
4. An 800K image takes about **9 minutes** at 115200 baud (measured on a real IIc: 1600 blocks in 513 s, about 1.6 KB/s, formatting not included).
5. At the end the script prints a checksum (`CHK= XXXX`). On the IIc answer
   `Y` to `VERIFY CHECKSUM?` and compare the two values.

## On the Apple IIc

1. Insert the floppy to write in the UniDisk.
2. Boot the UNIDEMO disk from the internal 5.25" drive.
3. In the main menu press **R** (RW menu), then **M** (Mac disk tool), then
   **V** (receive via serial).
4. Answer the questions in order:

   | Question | Answer |
   |----------|--------|
   | `UNIT (1-7)` | the number of the UniDisk drive |
   | `FORMAT` | `4` = 400K, `8` = 800K (must match the image) |
   | `FORMAT FIRST?` | `F` for a new floppy, `N` to keep the formatting. For an 800K image the floppy must be **formatted double-sided 800K** (`8` + `F`): a single-sided floppy fails with a persistent NAK on the second side |
   | `BAUD` | `B` = 115200 (recommended) |

5. The IIc sets the serial port to 115200 and shows
   `AFTER STARTING PRESS A KEY HERE`. Start the Mac script now, then press a
   key on the IIc.

## On the Mac

Useful options:

| Option | Meaning |
|--------|---------|
| `IMAGE` | the disk image (first argument), or `--image FILE` |
| `--write` | send the image to the IIc |
| `--port DEV` | serial port; default is the first `/dev/cu.usbserial*` found |
| `--baud N` | baud rate; must match the IIc (default 115200) |
| `--list-ports` | list the compatible serial ports |
| `--list-images` | list the disk images found near the script |
| `--analyze` | print the volume name and file system, do not write |
| `--dump N` | hex dump of block N (12 tag + 512 data bytes) |

Without `--write` the script only analyzes the image, so it is safe to try.
Use `/dev/cu.*` ports on macOS, not `/dev/tty.*`.

## How it works

For each block the IIc sends a READY byte (`$15`), the Mac answers with a
packet of 4 header bytes plus 524 bytes (12 Macintosh tag bytes + 512 data
bytes), the IIc writes the block to the UniDisk and replies ACK (`$06`) or
NAK (`$15`). On NAK or a timeout the Mac retries the block up to 3 times.
The receiver on the IIc is `BINLOADER`, and the write is done by the
`UMACDK` module with the SmartPort Character WRITE command.

## Troubleshooting

| Problem | What to try |
|---------|-------------|
| `No port found` | run `--list-ports` and pass `--port` explicitly |
| Timeout on block 0 | start the script **before** pressing the key on the IIc; check the cable is on the **modem port** |
| Transfer hangs or many retries | check that the baud rate is the same on both sides; try 9600 as a test |
| `DISK WRITE-PROTECTED!` on the IIc | slide the write-protect tab of the floppy |
| `ERR PATCH` | check the UniDisk is on and connected, and the UNIT number |
| `Size not recognised` | the image must be 409600 or 819200 bytes, or DiskCopy 4.2 |
| Checksum differs | repeat the transfer |

## License

GPL v3. See the license file in the repository.
