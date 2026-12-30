"""Write `src/regex/word_table.mojo` with the characters that `\\w` matches.

    pixi run python3 tools/generate_word_table.py && pixi run format
"""

import re
import unicodedata
from pathlib import Path


def hex_lines(data):
    text = bytes(data).hex()
    return [f'    "{text[i : i + 72]}"' for i in range(0, len(text), 72)]


def main():
    is_word = re.compile(r"\w").match
    words = [c for c in range(0x110000) if is_word(chr(c))]
    # A bit for each character, in blocks of 256 characters. Many are equal
    bits = bytearray((words[-1] // 256 + 1) * 32)
    for c in words:
        bits[c // 8] |= 1 << c % 8
    blocks = []
    index = []
    for i in range(0, len(bits), 32):
        block = bytes(bits[i : i + 32])
        if block not in blocks:
            blocks.append(block)
        index.append(blocks.index(block))
    lines = [
        '"""The characters that `\\\\w` matches, as a bit for each one.',
        "",
        "Written by `tools/generate_word_table.py`, from Unicode "
        f"{unicodedata.unidata_version}.",
        '"""',
        "",
        "",
        "comptime WORD_INDEX: StaticString = (",
        *hex_lines(index),
        ")",
        '"""For every 256 characters, the number of their block. In',
        'hexadecimal, like the blocks."""',
        "",
        "comptime WORD_BLOCKS: StaticString = (",
        *hex_lines(b"".join(blocks)),
        ")",
        '"""The blocks, of 256 bits each. The first bit is the lowest."""',
    ]
    path = Path(__file__).parent.parent / "src/regex/word_table.mojo"
    path.write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
