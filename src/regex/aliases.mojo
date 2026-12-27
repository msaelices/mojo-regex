def _all_except_newline() -> String:
    """Return a string containing all characters except newline."""
    return String("").join([chr(i) for i in range(32, 127) if i != ord("\n")])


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


@always_inline
def is_word_boundary(text: StringSpan, pos: Int) -> Bool:
    """Check if `\\b` matches at a position of the text."""
    var bytes = text.unsafe_ptr()
    var after_word = pos > 0 and is_word_byte(Int(bytes[unsafe_offset=pos - 1]))
    var before_word = pos < text.byte_length() and is_word_byte(
        Int(bytes[unsafe_offset=pos])
    )
    return after_word != before_word


comptime ALL_EXCEPT_NEWLINE = _all_except_newline()


@always_inline
def byte_in_string(ch_code: Int, s: StringSpan) -> Bool:
    """Check if a byte value exists in a string slice without allocating."""
    var ptr = s.unsafe_ptr()
    var target = UInt8(ch_code)
    for i in range(s.byte_length()):
        if ptr[unsafe_offset=i] == target:
            return True
    return False


comptime EMPTY_STRING = String("")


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

    case none
    """No matcher."""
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
    case alnum_lower
    """`[a-z0-9]`."""
    case alnum_upper
    """`[A-Z0-9]`."""
    case custom
    """Any other class."""
    case hex_digits
    """`[0-9A-Fa-f]`."""
    case word_chars
    """`\\w`"""
    case non_word_chars
    """`\\W`"""
    case punct
    """Punctuation."""
    case control
    """Control characters."""
