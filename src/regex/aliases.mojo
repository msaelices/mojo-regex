def _all_except_newline() -> String:
    """Return a string containing all characters except newline."""
    return String("").join([chr(i) for i in range(32, 127) if i != ord("\n")])


comptime DIGITS: String = "0123456789"
comptime WORD_CHARS: String = (
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"
)
comptime CHAR_LIT_SPACE = ord("s")
comptime CHAR_LIT_TAB = ord("t")
comptime CHAR_TAB = ord("\t")
comptime CHAR_DIGIT = ord("d")
comptime CHAR_WORD = ord("w")
comptime CHAR_COLON = ord(":")
comptime CHAR_DOT = ord(".")
comptime CHAR_SLASH = ord("\\")
comptime CHAR_LEFT_PAREN = ord("(")
comptime CHAR_RIGHT_PAREN = ord(")")
comptime CHAR_LEFT_BRACKET = ord("[")
comptime CHAR_RIGHT_BRACKET = ord("]")
comptime CHAR_LEFT_CURLY = ord("{")
comptime CHAR_RIGHT_CURLY = ord("}")
comptime CHAR_CIRCUMFLEX = ord("^")
comptime CHAR_VERTICAL_BAR = ord("|")
comptime CHAR_DASH = ord("-")
comptime CHAR_COMMA = ord(",")
comptime CHAR_ASTERISK = ord("*")
comptime CHAR_PLUS = ord("+")
comptime CHAR_QUESTION_MARK = ord("?")
comptime CHAR_END = ord("$")
comptime CHAR_ZERO = ord("0")
comptime CHAR_NINE = ord("9")
comptime CHAR_A = ord("a")
comptime CHAR_Z = ord("z")
comptime CHAR_A_UPPER = ord("A")
comptime CHAR_Z_UPPER = ord("Z")
comptime CHAR_NEWLINE = ord("\n")
comptime CHAR_SPACE = ord(" ")
comptime CHAR_TAB_CHAR = ord("\t")
comptime CHAR_CR = ord("\r")
comptime CHAR_FF = ord("\f")
comptime CHAR_VT = 0x0B
comptime CHAR_BEL = 0x07
comptime CHAR_BACKSPACE = 0x08
comptime CHAR_UNDERSCORE = ord("_")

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
