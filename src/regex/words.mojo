"""Which characters `\\w` and `\\b` take for a part of a word."""

from std.builtin.globals import global_constant

from regex.aliases import char, is_inside_character
from regex.word_table import WORD_BLOCKS, WORD_INDEX


def _decode_hex[length: Int](text: StringSpan) -> Array[UInt8, length]:
    var bytes = text.as_bytes()
    var decoded = Array[UInt8, length](fill=0)
    for i in range(length):
        for digit in [Int(bytes[2 * i]), Int(bytes[2 * i + 1])]:
            var value = digit - char["0"]
            if digit >= char["a"]:
                value = digit - char["a"] + 10
            decoded[i] = decoded[i] * 16 + UInt8(value)
    return decoded^


comptime _INDEX_LENGTH = WORD_INDEX.byte_length() // 2
comptime _INDEX = _decode_hex[_INDEX_LENGTH](WORD_INDEX)
comptime _BLOCKS = _decode_hex[WORD_BLOCKS.byte_length() // 2](WORD_BLOCKS)


@always_inline
def is_word_codepoint(c: Int) -> Bool:
    """Check if `\\w` matches a character."""
    if c >> 8 >= _INDEX_LENGTH:
        return False
    ref index = global_constant[_INDEX]()
    ref blocks = global_constant[_BLOCKS]()
    var block = Int(index.unsafe_ptr()[unsafe_offset=c >> 8])
    var bits = blocks.unsafe_ptr()[unsafe_offset=block * 32 + ((c >> 3) & 31)]
    return (Int(bits) >> (c & 7)) & 1 == 1


@always_inline
def is_word_character(text: StringSpan, pos: Int) -> Bool:
    """Check if `\\w` matches the non-ASCII character that starts at `pos`."""
    var bytes = text.unsafe_ptr().unsafe_offset(pos)
    var first = Int(bytes[])
    # The first byte of a character has a leading 1 for each of its bytes
    var length = 2 + Int(first >= 0xE0) + Int(first >= 0xF0)
    if pos + length > text.byte_length():
        return False  # It is not valid UTF-8
    var codepoint = first & (0xFF >> (length + 1))
    for i in range(1, length):
        codepoint = codepoint << 6 | Int(bytes[unsafe_offset=i]) & 0x3F
    return is_word_codepoint(codepoint)


@always_inline
def character_start(text: StringSpan, pos: Int) -> Int:
    """Return where the character with the byte at `pos` starts."""
    var bytes = text.unsafe_ptr()
    var start = pos
    while start > 0 and is_inside_character(Int(bytes[unsafe_offset=start])):
        start -= 1
    return start
