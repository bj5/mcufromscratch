#!/usr/bin/env python3
"""
UART Bootloader Host Uploader for RV32I MCU SoC.
Protocol (115200 8N1):
  1. Wait/flush optional "BOOT" banner (or send directly once board is in boot_mode=1)
  2. Send 4-byte sync magic: 0x55 0xAA 0x52 0x56 ("U\\xAARV")
  3. Send 4-byte little-endian firmware byte length (1..61440)
  4. Send firmware raw bytes
  5. Send 4-byte little-endian 32-bit byte sum checksum
  6. Expect 'K' (0x4B) on success, 'E' (0x45) on error
"""

import argparse
import struct
import sys
import time
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser(description="Flash .bin firmware via RV32I UART Bootloader")
    parser.add_argument("port", help="Serial port (e.g. COM4 or /dev/ttyUSB1)")
    parser.add_argument("bin_file", type=Path, help="Flat binary (.bin) firmware image")
    parser.add_argument("--baud", type=int, default=115200, help="Baud rate (default: 115200)")
    parser.add_argument("--terminal", action="store_true", help="Open simple serial monitor after flashing")
    args = parser.parse_args()

    try:
        import serial  # type: ignore
    except ImportError:
        print("ERROR: pyserial is required. Install with: pip install pyserial", file=sys.stderr)
        sys.exit(1)

    fw = args.bin_file.read_bytes()
    if len(fw) == 0 or len(fw) > 60 * 1024:
        print(f"ERROR: Firmware size {len(fw)} bytes must be in 1..61440 bytes.", file=sys.stderr)
        sys.exit(1)

    checksum = sum(fw) & 0xFFFFFFFF
    magic = b"\x55\xAA\x52\x56"
    header = magic + struct.pack("<I", len(fw))
    trailer = struct.pack("<I", checksum)

    print(f"Opening {args.port} @ {args.baud} bps...")
    with serial.Serial(args.port, args.baud, timeout=3.0) as ser:
        ser.reset_input_buffer()
        print(f"Uploading {args.bin_file} ({len(fw)} bytes, checksum=0x{checksum:08X})...")
        ser.write(header)
        # Chunked write to keep USB-UART buffer smooth
        chunk = 256
        for off in range(0, len(fw), chunk):
            ser.write(fw[off : off + chunk])
            ser.flush()
            time.sleep(0.005)
        ser.write(trailer)
        ser.flush()

        resp = ser.read(1)
        if resp == b"K":
            print("SUCCESS: Bootloader acknowledged ('K') and jumped to 0x0000_0000.")
        elif resp == b"E":
            print("ERROR: Bootloader reported checksum/length error ('E').", file=sys.stderr)
            sys.exit(1)
        else:
            print(f"ERROR: Unexpected or timeout response from bootloader: {resp!r}", file=sys.stderr)
            sys.exit(1)

        if args.terminal:
            print("--- Serial Monitor (Ctrl+C to exit) ---")
            ser.timeout = 0.1
            try:
                while True:
                    data = ser.read(256)
                    if data:
                        sys.stdout.write(data.decode("utf-8", errors="replace"))
                        sys.stdout.flush()
            except KeyboardInterrupt:
                print("\nMonitor closed.")


if __name__ == "__main__":
    main()
