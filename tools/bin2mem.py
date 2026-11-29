#!/usr/bin/env python3
"""
Convert a flat little-endian binary (.bin) file into a Verilog $readmemh (.mem) file
containing 32-bit hex words (one word per line).
"""

import argparse
from pathlib import Path


def bin_to_mem(bin_bytes: bytes, depth: int = 0, fill_word: int = 0x00000013) -> list[str]:
    pad_len = (-len(bin_bytes)) % 4
    if pad_len:
        bin_bytes = bin_bytes + (b"\x00" * pad_len)

    words = []
    for i in range(0, len(bin_bytes), 4):
        w = int.from_bytes(bin_bytes[i : i + 4], byteorder="little")
        words.append(f"{w:08X}")

    if depth > 0:
        if len(words) > depth:
            raise ValueError(
                f"Binary requires {len(words)} words, exceeding target depth of {depth} words"
            )
        while len(words) < depth:
            words.append(f"{fill_word:08X}")

    return words


def mem_to_bin(mem_text: str) -> bytes:
    out = bytearray()
    for line in mem_text.splitlines():
        line = line.split("//", 1)[0].strip()
        if not line or line.startswith("@"):
            continue
        w = int(line, 16)
        out.extend(w.to_bytes(4, byteorder="little"))
    return bytes(out)


def main() -> None:
    parser = argparse.ArgumentParser(description="Convert .bin firmware to Verilog .mem hex words")
    parser.add_argument("input", type=Path, help="Input .bin file")
    parser.add_argument("output", type=Path, help="Output .mem file")
    parser.add_argument(
        "--depth",
        type=int,
        default=0,
        help="Optional word depth to pad to (e.g., 16384 for 64KB BRAM, 1024 for 4KB BootROM)",
    )
    parser.add_argument(
        "--fill",
        type=lambda x: int(x, 0),
        default=0x00000013,
        help="32-bit fill word for padding (default: 0x00000013 RV32I NOP)",
    )
    args = parser.parse_args()

    raw = args.input.read_bytes()
    words = bin_to_mem(raw, depth=args.depth, fill_word=args.fill)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text("\n".join(words) + "\n", encoding="utf-8")
    print(f"Wrote {len(words)} words ({len(raw)} input bytes) -> {args.output}")


if __name__ == "__main__":
    main()
