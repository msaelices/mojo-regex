comptime MAX_INSTRUCTIONS = 1 << 21
"""A bigger program is an error, before it takes all the memory. It is enough
for a million repetitions of a character."""

comptime MAX_NESTED_GROUPS = 1000
"""More would overflow the call stack."""

comptime DIGITS: String = "0123456789"
comptime WORD_CHARS: String = (
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"
)

comptime char[text: StaticString]: Int = _char[text]()
"""The code of an ASCII character, as in `char["["]`."""


def _char[text: StaticString]() -> Int:
    comptime assert text.byte_length() == 1, "expected one ASCII character"
    return Int(text.as_bytes()[0])


@always_inline
def is_word_byte(c: Int) -> Bool:
    """Check if `\\w` matches a byte."""
    return (
        char["a"] <= c <= char["z"]
        or char["A"] <= c <= char["Z"]
        or char["0"] <= c <= char["9"]
        or c == char["_"]
    )


comptime OTHER_BYTE = 0
"""The kind of a byte that is not one of the next two."""
comptime WORD_BYTE = 1
"""The kind of a byte that `\\w` matches."""
comptime NEWLINE_BYTE = 2
"""The kind of a newline."""
comptime NON_ASCII_WORD = 3
"""The kind of a non-ASCII character that `\\w` matches. Only in programs with
`has_words`, like the next one."""
comptime INSIDE_CHARACTER = 4
"""The kind of what comes next inside a character. No boundary is there."""


@always_inline
def byte_kind(c: Int) -> Int:
    """Classify a byte by what `\\b` and the multiline `^` and `$` look at."""
    if is_word_byte(c):
        return WORD_BYTE
    return NEWLINE_BYTE if c == char["\n"] else OTHER_BYTE


@always_inline
def next_character(text: StringSpan, pos: Int) -> Int:
    """Return `pos`, or the start of the next UTF-8 character if it splits one.
    """
    var start = pos
    while start < text.byte_length() and is_inside_character(
        Int(text.unsafe_ptr()[unsafe_offset=start])
    ):
        start += 1
    return start


@always_inline
def is_inside_character(byte: Int) -> Bool:
    """Check if a byte is in a UTF-8 character, but is not its first one."""
    return byte & 0xC0 == 0x80


@always_inline
def slice_from_ptr[
    o: ImmOrigin, //
](ptr: Pointer[Byte, o], length: Int) -> StringSpan[o]:
    """View `[ptr, ptr+length)` as a string span with the pointer's origin."""
    return StringSpan(
        unsafe_from_utf8=Span[Byte, o](unsafe_ptr=ptr, length=length)
    )


enum SimdMatcherKind(Writable):
    """Predefined character classes with a cached SIMD matcher."""

    case whitespace
    """`\\s`"""
    case digits
    """`[0-9]`."""
    case alpha_lower
    """`[a-z]`."""
    case alpha_upper
    """`[A-Z]`."""
    case alpha
    """`[a-zA-Z]`."""
    case alnum
    """`[a-zA-Z0-9]`."""
    case word_chars
    """`\\w`"""
