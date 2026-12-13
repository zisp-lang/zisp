#!/usr/bin/env python3
# Write src/runtime/unicode_letters.zig: the ranges of code points whose
# general category is a letter (Lu, Ll, Lt, Lm, Lo), from the Unicode
# database Python ships with.

import os
import sys
import unicodedata

LETTER_CATEGORIES = {"Lu", "Ll", "Lt", "Lm", "Lo"}


def letter_ranges():
    ranges = []
    for code in range(0x110000):
        if unicodedata.category(chr(code)) not in LETTER_CATEGORIES:
            continue
        if ranges and ranges[-1][1] == code - 1:
            ranges[-1][1] = code
        else:
            ranges.append([code, code])
    return ranges


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    target = os.path.join(root, "src", "runtime", "unicode_letters.zig")
    lines = [
        "//! The code points whose Unicode general category is a letter, as",
        f"//! sorted inclusive ranges. Unicode {unicodedata.unidata_version},",
        "//! written by scripts/unicode_letters.py.",
        "",
        "pub const Range = struct { first: u21, last: u21 };",
        "",
        "pub const LETTERS = [_]Range{",
    ]
    for first, last in letter_ranges():
        lines.append(f"    .{{ .first = 0x{first:X}, .last = 0x{last:X} }},")
    lines.append("};")
    with open(target, "w") as out:
        out.write("\n".join(lines) + "\n")
    sys.stdout.write(f"{target}\n")


if __name__ == "__main__":
    main()
