#!/usr/bin/env python3
# Write src/runtime/unicode_names.zig: the Unicode name of every named
# code point, with spaces written as underscores, from the Unicode
# database Python ships with.
#
# Names spelled as a prefix and the code in hex are kept as ranges.
# Hangul syllable names are built from their jamo at run time. A name
# CLHS gives to another character is left out, so that character goes by
# its U+ name. The rest are sequences of words, each a one-byte
# reference when it is one of the 128 most frequent and a two-byte
# reference otherwise. WORDS separates the words by a space or a newline.

import collections
import os
import re
import subprocess
import sys
import unicodedata

HANGUL_FIRST = 0xAC00
HANGUL_LAST = 0xD7A3
BLOCK = 32
BYTES_PER_LINE = 24
NUMBERS_PER_LINE = 12
WORDS_PER_LINE_WIDTH = 96

# Python's database leaves the Tangut ideographs unnamed, but Unicode
# names them by prefix and code like the CJK ideographs.
TANGUT_FIRST = 0x17000
TANGUT_LAST = 0x18D08
TANGUT_PREFIX = "TANGUT IDEOGRAPH"

UNNAMED_CATEGORIES = {"Cn", "Cc", "Co", "Cs"}
CLHS_NAMES = {"NULL", "BACKSPACE", "TAB", "NEWLINE", "PAGE", "RETURN", "RUBOUT", "LINEFEED"}


def classify():
    prefixed = []
    listed = []
    for code in range(0x110000):
        char = chr(code)
        name = unicodedata.name(char, None)
        if name is None:
            if unicodedata.category(char) in UNNAMED_CATEGORIES:
                continue
            if not TANGUT_FIRST <= code <= TANGUT_LAST:
                raise SystemExit(f"U+{code:04X} has no name")
            name = f"{TANGUT_PREFIX}-{code:X}"
        if HANGUL_FIRST <= code <= HANGUL_LAST:
            continue
        if name.replace(" ", "_") in CLHS_NAMES:
            continue
        match = re.fullmatch(r"(.*)-([0-9A-F]{4,6})", name)
        if match and int(match.group(2), 16) == code:
            prefix = match.group(1)
            if prefixed and prefixed[-1][0] == prefix and prefixed[-1][2] == code - 1:
                prefixed[-1][2] = code
            else:
                prefixed.append([prefix, code, code])
            continue
        listed.append((code, name))
    return prefixed, listed


def word_table(listed):
    counts = collections.Counter(word for _, name in listed for word in name.split(" "))
    words = sorted(counts, key=lambda word: (-counts[word], word))
    if len(words) > 0x8000:
        raise SystemExit("too many distinct words for two-byte references")
    return words, {word: index for index, word in enumerate(words)}


def encode(name, word_index):
    out = bytearray()
    for word in name.split(" "):
        index = word_index[word]
        if index < 0x80:
            out.append(index)
        else:
            out.append(0x80 | (index >> 8))
            out.append(index & 0xFF)
    if len(out) > 0xFF:
        raise SystemExit(f"{name} encodes longer than a length byte holds")
    return bytes([len(out)]) + bytes(out)


def runs_of(listed):
    runs = []
    for index, (code, _) in enumerate(listed):
        if runs and runs[-1][0] + runs[-1][1] == code:
            runs[-1][1] += 1
        else:
            runs.append([code, 1, index])
    return runs


def wrap(items, per_line):
    return [", ".join(items[i:i + per_line]) + "," for i in range(0, len(items), per_line)]


def main():
    prefixed, listed = classify()
    words, word_index = word_table(listed)
    names = bytearray()
    block_starts = []
    for index, (_, name) in enumerate(listed):
        if index % BLOCK == 0:
            block_starts.append(len(names))
        names += encode(name, word_index)
    word_lines = [""]
    for word in words:
        if word_lines[-1] and len(word_lines[-1]) + 1 + len(word) > WORDS_PER_LINE_WIDTH:
            word_lines.append(word)
        else:
            word_lines[-1] += (" " if word_lines[-1] else "") + word
    word_text = "\n".join(word_lines)
    word_starts = []
    at = 0
    for word in words:
        at = word_text.index(word, at)
        word_starts.append(at)
        at += len(word)
    word_starts.append(len(word_text) + 1)
    by_name = sorted(range(len(listed)), key=lambda index: listed[index][1].replace(" ", "_"))
    longest = max(
        max(len(name) for _, name in listed),
        max(len(prefix) + len("-10FFFF") for prefix, _, _ in prefixed),
        len("HANGUL_SYLLABLE_GGWAEGG"),
    )
    index_type = "u16" if len(listed) <= 0x10000 else "u32"

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    target = os.path.join(root, "src", "runtime", "unicode_names.zig")
    lines = [
        f"//! Unicode {unicodedata.unidata_version} character names,",
        "//! written by scripts/unicode_names.py.",
        "",
        "pub const Prefixed = struct { prefix: []const u8, first: u21, last: u21 };",
        "pub const Run = struct { first: u21, count: u16, index: u32 };",
        "",
        "pub const HANGUL_FIRST: u21 = 0x%X;" % HANGUL_FIRST,
        "pub const HANGUL_LAST: u21 = 0x%X;" % HANGUL_LAST,
        f"pub const BLOCK = {BLOCK};",
        f"pub const LONGEST = {longest};",
        "",
        "pub const PREFIXED = [_]Prefixed{",
    ]
    for prefix, first, last in prefixed:
        lines.append(f'    .{{ .prefix = "{prefix.replace(" ", "_")}", .first = 0x{first:X}, .last = 0x{last:X} }},')
    lines.append("};")
    lines.append("")
    lines.append("pub const RUNS = [_]Run{")
    for first, count, index in runs_of(listed):
        lines.append(f"    .{{ .first = 0x{first:X}, .count = {count}, .index = {index} }},")
    lines.append("};")
    lines.append("")
    lines.append("pub const WORDS =")
    lines += ["    \\\\" + line for line in word_lines]
    lines.append(";")
    lines.append("")
    lines.append("pub const WORD_STARTS = [_]u32{")
    lines += ["    " + line for line in wrap([str(start) for start in word_starts], NUMBERS_PER_LINE)]
    lines.append("};")
    lines.append("")
    lines.append("pub const NAMES = [_]u8{")
    lines += ["    " + line for line in wrap([str(byte) for byte in names], BYTES_PER_LINE)]
    lines.append("};")
    lines.append("")
    lines.append("pub const BLOCK_STARTS = [_]u32{")
    lines += ["    " + line for line in wrap([str(start) for start in block_starts], NUMBERS_PER_LINE)]
    lines.append("};")
    lines.append("")
    lines.append(f"pub const BY_NAME = [_]{index_type}{{")
    lines += ["    " + line for line in wrap([str(index) for index in by_name], NUMBERS_PER_LINE)]
    lines.append("};")
    with open(target, "w") as out:
        out.write("\n".join(lines) + "\n")
    subprocess.run(["zig", "fmt", target], check=True, stdout=subprocess.DEVNULL)
    sys.stdout.write(f"{target}\n")


if __name__ == "__main__":
    main()
