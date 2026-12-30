"""The flags that change how a pattern matches."""


struct Flags(Equatable, TrivialRegisterPassable):
    """Flags for all the pattern, like those of `re`. Join them with `|`:

    search("^hello", text, flags=Flags.IGNORE_CASE | Flags.MULTILINE)
    """

    comptime NONE = Self(0)
    """No flags."""
    comptime IGNORE_CASE = Self(1)
    """Letters match in both cases, as with `(?i)`. An ASCII letter only matches
    ASCII, so `k` does not match the sign of kelvin."""
    comptime MULTILINE = Self(2)
    """`^` and `$` match at every line, as with `(?m)`."""
    comptime DOT_ALL = Self(4)
    """`.` matches a newline too, as with `(?s)`."""
    comptime ASCII = Self(8)
    """`\\w` and `\\b` only know about ASCII letters, as with `(?a)`."""

    var bits: UInt8
    """A bit for each flag."""

    @doc_hidden
    @always_inline
    def __init__(out self, bits: UInt8):
        self.bits = bits

    @always_inline
    def __or__(self, other: Self) -> Self:
        """Return the flags that are in any of both."""
        return Self(self.bits | other.bits)

    @always_inline
    def __contains__(self, other: Self) -> Bool:
        """Check if all the flags of `other` are on."""
        return self.bits & other.bits == other.bits

    @always_inline
    def __eq__(self, other: Self) -> Bool:
        """Check if they are the same flags."""
        return self.bits == other.bits
