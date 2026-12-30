"""
SIMD-optimized operations for high-performance regex matching.

This module leverages Mojo's SIMD capabilities to vectorize character operations,
providing significant speedups for character class matching and string scanning.

Hardware Requirements for Optimal Performance:
- SSE3/SSSE3: Required for 16-byte _dynamic_shuffle operations (pshufb instruction)
- AVX2: Required for 32-byte _dynamic_shuffle operations (vpshufb instruction)
- AVX-512: Future support possible for 64-byte operations

The module automatically adapts to the available SIMD width:
- SIMD_WIDTH == 16: Uses SSE shuffle operations (most x86-64 CPUs)
- SIMD_WIDTH == 32: Uses AVX2 shuffle operations (modern x86-64 CPUs since ~2013)
- Other widths: Falls back to scalar or sub-optimal vectorized operations
"""

from std.os import abort
from std.sys.info import simd_width_of
from std.ffi import _Global

from regex.aliases import char, SimdMatcherKind, DIGITS, WORD_CHARS

# SIMD width for character operations (uint8)
comptime SIMD_WIDTH = simd_width_of[DType.uint8]()


@always_inline
def build_nibble_tables(
    filter: SIMD[DType.uint8, 256],
) -> Tuple[SIMD[DType.uint8, 16], SIMD[DType.uint8, 16], Bool]:
    """Build 16-byte nibble lookup tables from a 256-byte filter.

    The high nibbles that go with the same low nibbles share one of the 8 bits,
    so the AND of both tables is exact for ASCII. With more than 8 groups some
    share a bit by chance, and bytes that are not in the filter can pass.

    Returns:
        Tuple of (lo_nibble_table, hi_nibble_table, whether they are exact).
    """
    var lo_tbl = SIMD[DType.uint8, 16](0)
    var hi_tbl = SIMD[DType.uint8, 16](0)
    # For each high nibble, the low ones that go with it, as a bit mask
    var rows = Array[Int, 16](fill=0)
    for c in range(256):
        if filter[c] != 0:
            rows[c >> 4] |= 1 << (c & 0xF)
    var bucket = 0
    for hi in range(16):
        if rows[hi] == 0 or hi_tbl[hi] != 0:
            continue
        var bit = UInt8(1 << (bucket & 7))
        bucket += 1
        for other in range(hi, 16):
            if rows[other] == rows[hi]:
                hi_tbl[other] = bit
        for lo in range(16):
            if (rows[hi] >> lo) & 1:
                lo_tbl[lo] = lo_tbl[lo] | bit
    return (lo_tbl, hi_tbl, bucket <= 8)


@always_inline
def find_first_in_nibble_tables(
    lo_nibble: SIMD[DType.uint8, 16],
    hi_nibble: SIMD[DType.uint8, 16],
    filter: SIMD[DType.uint8, 256],
    text_ptr: Pointer[Byte, _],
    start: Int,
    text_len: Int,
) -> Int:
    """Find first matching byte using nibble-based SIMD scan.

    Scans SIMD_WIDTH bytes per iteration using _dynamic_shuffle on
    the nibble tables. Falls back to scalar filter lookup for tail bytes.

    Args:
        lo_nibble: Low-nibble lookup table.
        hi_nibble: High-nibble lookup table.
        filter: 256-byte filter for scalar tail.
        text_ptr: Pointer to text bytes.
        start: Starting position.
        text_len: Total length of text.

    Returns:
        Position of first matching byte, or -1 if not found.
    """
    var pos = start
    var mask_0f = SIMD[DType.uint8, SIMD_WIDTH](0x0F)

    while pos + SIMD_WIDTH <= text_len:
        var chunk = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
        var lo_res = lo_nibble._dynamic_shuffle(chunk & mask_0f)
        var hi_res = hi_nibble._dynamic_shuffle((chunk >> 4) & mask_0f)
        var matches = (lo_res & hi_res).ne(0)
        if matches.reduce_or():
            return pos + _first_true(matches)
        pos += SIMD_WIDTH

    # Scalar tail
    while pos < text_len:
        if filter[Int(text_ptr[unsafe_offset=pos])] != 0:
            return pos
        pos += 1

    return -1


@always_inline
def _in_range_1(
    c: SIMD[DType.uint8, SIMD_WIDTH],
    lo: SIMD[DType.uint8, SIMD_WIDTH],
    span: SIMD[DType.uint8, SIMD_WIDTH],
) -> SIMD[DType.bool, SIMD_WIDTH]:
    """Per-lane: True iff `c[i]` is in the contiguous byte range
    `[lo[i], lo[i] + span[i]]`.

    `c - lo` wraps for values below `lo`; in-range values produce
    `[0, span]`, out-of-range produce values greater than `span`. `min`
    clamps to `span` so `eq` detects the in-range lanes in one compare."""
    var s = c - lo
    return s.eq(min(s, span))


@always_inline
def _in_range_2(
    c: SIMD[DType.uint8, SIMD_WIDTH],
    lo1: SIMD[DType.uint8, SIMD_WIDTH],
    span1: SIMD[DType.uint8, SIMD_WIDTH],
    lo2: SIMD[DType.uint8, SIMD_WIDTH],
    span2: SIMD[DType.uint8, SIMD_WIDTH],
) -> SIMD[DType.bool, SIMD_WIDTH]:
    """Per-lane: True iff `c[i]` is in either of the two contiguous
    byte ranges. Used by `[a-zA-Z]`-style char classes."""
    return _in_range_1(c, lo1, span1) | _in_range_1(c, lo2, span2)


@always_inline
def _in_range_3(
    c: SIMD[DType.uint8, SIMD_WIDTH],
    lo1: SIMD[DType.uint8, SIMD_WIDTH],
    span1: SIMD[DType.uint8, SIMD_WIDTH],
    lo2: SIMD[DType.uint8, SIMD_WIDTH],
    span2: SIMD[DType.uint8, SIMD_WIDTH],
    lo3: SIMD[DType.uint8, SIMD_WIDTH],
    span3: SIMD[DType.uint8, SIMD_WIDTH],
) -> SIMD[DType.bool, SIMD_WIDTH]:
    """Per-lane: True iff `c[i]` is in any of the three contiguous byte
    ranges. Used by `[a-zA-Z0-9]`-style char classes."""
    return (
        _in_range_1(c, lo1, span1)
        | _in_range_1(c, lo2, span2)
        | _in_range_1(c, lo3, span3)
    )


@always_inline
def _first_false(r: SIMD[DType.bool, SIMD_WIDTH]) -> Int:
    """Return the lane index of the first False in `r`.

    Precondition: `not r.reduce_and()`. Used after a SIMD-wide compare
    to locate the first mismatch."""
    for i in range(SIMD_WIDTH):
        if not r[i]:
            return i
    return SIMD_WIDTH  # unreachable given the precondition


@always_inline
def _first_true(r: SIMD[DType.bool, SIMD_WIDTH]) -> Int:
    """Return the lane index of the first True in `r`.

    Precondition: `r.reduce_or()`. Used to locate the first hit after
    a SIMD-wide equality scan."""
    for i in range(SIMD_WIDTH):
        if r[i]:
            return i
    return SIMD_WIDTH  # unreachable given the precondition


@always_inline
def simd_find_byte(
    text_ptr: Pointer[Byte, _],
    start: Int,
    text_len: Int,
    needle: UInt8,
) -> Int:
    """Return the first position of `needle` in `text_ptr[unsafe_offset=start:text_len]`,
    or -1 if not found.

    memchr-style SIMD scan. Used as a prefilter when a rare required byte
    (e.g. `@` in an email pattern) can short-circuit the main regex
    engine by restricting candidate positions."""
    var pos = start
    var splat = SIMD[DType.uint8, SIMD_WIDTH](needle)
    while pos + SIMD_WIDTH <= text_len:
        var chunk = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
        var matches = chunk.eq(splat)
        if matches.reduce_or():
            return pos + _first_true(matches)
        pos += SIMD_WIDTH
    while pos < text_len:
        if text_ptr[unsafe_offset=pos] == needle:
            return pos
        pos += 1
    return -1


@no_inline
def has_non_ascii_byte(text: StringSpan) -> Bool:
    """Check if some character of the text is not ASCII."""
    var text_ptr = text.unsafe_ptr()
    var text_len = text.byte_length()
    var pos = 0
    while pos + 4 * SIMD_WIDTH <= text_len:
        var bytes = SIMD[DType.uint8, SIMD_WIDTH](0)
        comptime for i in range(4):
            bytes |= text_ptr.unsafe_load[width=SIMD_WIDTH](
                pos + i * SIMD_WIDTH
            )
        if bytes.reduce_or() >= 128:
            return True
        pos += 4 * SIMD_WIDTH
    while pos < text_len:
        if text_ptr[unsafe_offset=pos] >= 128:
            return True
        pos += 1
    return False


@no_inline
def simd_find_rare_byte(
    text_ptr: Pointer[Byte, _], start: Int, text_len: Int, needle: UInt8
) -> Int:
    """Do the same as `simd_find_byte`, faster if the byte is far."""
    var pos = start
    var splat = SIMD[DType.uint8, SIMD_WIDTH](needle)
    while pos + 4 * SIMD_WIDTH <= text_len:
        var found = SIMD[DType.bool, SIMD_WIDTH](fill=False)
        comptime for i in range(4):
            found |= text_ptr.unsafe_load[width=SIMD_WIDTH](
                pos + i * SIMD_WIDTH
            ).eq(splat)
        if found.reduce_or():
            break
        pos += 4 * SIMD_WIDTH
    return simd_find_byte(text_ptr, pos, text_len, needle)


@always_inline
def _first_false_in_two(
    r1: SIMD[DType.bool, SIMD_WIDTH],
    r2: SIMD[DType.bool, SIMD_WIDTH],
) -> Int:
    """Return the lane index (0 to 2*SIMD_WIDTH-1) of the first False in
    the concatenation of `r1` (lanes 0..SIMD_WIDTH-1) and `r2`
    (lanes SIMD_WIDTH..2*SIMD_WIDTH-1).

    Precondition: `not (r1 & r2).reduce_and()`. Used by the 2-way
    unrolled SIMD loops to locate the first mismatch across both chunks
    without scanning lanes that are known to match."""
    if not r1.reduce_and():
        return _first_false(r1)
    return SIMD_WIDTH + _first_false(r2)


struct CharacterClassSIMD(TrivialRegisterPassable):
    """SIMD-optimized character class matcher."""

    var lookup_table: SIMD[DType.uint8, 256]
    """Bit vector for each ASCII character, 1 if in class, 0 otherwise."""
    var lo_nibble_table: SIMD[DType.uint8, 16]
    """Nibble lookup: lo_nibble_table[lo] = bitmask of valid hi nibbles."""
    var hi_nibble_table: SIMD[DType.uint8, 16]
    """Nibble lookup: hi_nibble_table[hi] = bitmask of valid lo nibbles."""
    var _has_exact_nibbles: Bool
    """Whether the nibble tables find no other bytes, as in all ASCII classes."""
    var range_start: Int
    """Start of contiguous byte range (-1 if not a contiguous range)."""
    var range_end: Int
    """End of contiguous byte range (-1 if not a contiguous range)."""
    var num_ranges: Int
    """Number of contiguous sub-ranges detected (0-3). When > 1, the
    multi-range SIMD path in count_consecutive_matches uses OR of
    range checks instead of scalar lookup."""
    var range2_start: Int
    """Start of second sub-range (-1 if none)."""
    var range2_end: Int
    """End of second sub-range (-1 if none)."""
    var range3_start: Int
    """Start of third sub-range (-1 if none)."""
    var range3_end: Int
    """End of third sub-range (-1 if none)."""

    def __init__(out self, char_class: StringSpan):
        """Initialize SIMD character class matcher.

        Args:
            char_class: StringSpan containing all characters in the class (e.g., "abcdefg...").
        """
        var table = SIMD[DType.uint8, 256](0)
        for b in char_class.bytes():
            table[Int(b)] = 1
        self = Self(lookup_table=table)

    def __init__(out self, *, lookup_table: SIMD[DType.uint8, 256]):
        """Initialize it from a table with a 1 for every byte in the class."""
        self.lookup_table = lookup_table
        self.range_start = -1
        self.range_end = -1
        self.num_ranges = 0
        self.range2_start = -1
        self.range2_end = -1
        self.range3_start = -1
        self.range3_end = -1

        self.lo_nibble_table = SIMD[DType.uint8, 16](0)
        self.hi_nibble_table = SIMD[DType.uint8, 16](0)
        self._has_exact_nibbles = True

        # Detect contiguous ranges from the lookup table
        self._detect_ranges()

        # Build nibble tables for fast SIMD scanning
        self._build_nibble_tables()

    def __init__(out self, start_code: Int, end_code: Int):
        """Initialize with a character code range like ord('a')-ord('z').

        Args:
            start_code: First character code in range.
            end_code: Last character code in range.
        """
        self.lookup_table = SIMD[DType.uint8, 256](0)

        var clamped_start = max(start_code, 0)
        var clamped_end = min(end_code, 255)

        self.range_start = clamped_start
        self.range_end = clamped_end
        self.num_ranges = 1
        self.range2_start = -1
        self.range2_end = -1
        self.range3_start = -1
        self.range3_end = -1

        for char_code in range(clamped_start, clamped_end + 1):
            self.lookup_table[char_code] = 1

        # Build nibble tables for fast SIMD scanning
        self.lo_nibble_table = SIMD[DType.uint8, 16](0)
        self.hi_nibble_table = SIMD[DType.uint8, 16](0)
        self._has_exact_nibbles = True
        self._build_nibble_tables()

    def _detect_ranges(mut self):
        """Detect up to 3 contiguous sub-ranges in the lookup table.
        For patterns like [a-zA-Z0-9], this finds ranges a-z, A-Z, 0-9
        enabling multi-range SIMD scan. Uses stack-local variables only."""
        var starts = Array[Int, 4](fill=-1)
        var ends = Array[Int, 4](fill=-1)
        var count = 0
        var in_range = False
        for c in range(256):
            if self.lookup_table[c] != 0:
                if not in_range:
                    if count < 4:
                        starts[count] = c
                    in_range = True
            else:
                if in_range:
                    if count < 4:
                        ends[count] = c - 1
                    count += 1
                    in_range = False
        if in_range:
            if count < 4:
                ends[count] = 255
            count += 1

        if count > 3:
            count = 0  # Too many ranges, fall back to scalar

        self.num_ranges = count
        if count >= 1:
            self.range_start = starts[0]
            self.range_end = ends[0]
        if count >= 2:
            self.range2_start = starts[1]
            self.range2_end = ends[1]
        if count >= 3:
            self.range3_start = starts[2]
            self.range3_end = ends[2]

    def _build_nibble_tables(mut self):
        """Build nibble lookup tables from the 256-byte lookup table."""
        var tables = build_nibble_tables(self.lookup_table)
        self.lo_nibble_table = tables[0]
        self.hi_nibble_table = tables[1]
        self._has_exact_nibbles = tables[2]

    def contains(self, char_code: Int) -> Bool:
        """Check if character is in this character class.

        Args:
            char_code: Character code to check (0-255).

        Returns:
            True if character is in the class.
        """
        if char_code >= 0 and char_code < 256:
            return self.lookup_table[char_code] == 1
        return False

    @always_inline
    def find_first_nibble_match(
        self, text_ptr: Pointer[Byte, _], start: Int, text_len: Int
    ) -> Int:
        """Find first matching character using a SIMD scan.

        For 1/2/3 contiguous-range classes (`[0-9]`, `[a-z]`, `[a-zA-Z]`,
        `[a-zA-Z0-9]`, `\\d`, `\\w`, ...), uses unsigned-subtract +
        range-compare — cheaper per iter than the nibble-table shuffle
        path used for non-contiguous classes.

        Args:
            text_ptr: Pointer to text bytes.
            start: Starting position.
            text_len: Total length of text.

        Returns:
            Position of first matching byte, or -1 if not found.
        """
        var pos = start
        if self.num_ranges == 1:
            var lo = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range_start))
            var span = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range_end - self.range_start)
            )
            while pos + SIMD_WIDTH <= text_len:
                var chunk = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
                var in_range = _in_range_1(chunk, lo, span)
                if in_range.reduce_or():
                    return pos + _first_true(in_range)
                pos += SIMD_WIDTH
        elif self.num_ranges == 2:
            var lo1 = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range_start))
            var span1 = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range_end - self.range_start)
            )
            var lo2 = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range2_start))
            var span2 = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range2_end - self.range2_start)
            )
            while pos + SIMD_WIDTH <= text_len:
                var chunk = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
                var in_range = _in_range_2(chunk, lo1, span1, lo2, span2)
                if in_range.reduce_or():
                    return pos + _first_true(in_range)
                pos += SIMD_WIDTH
        elif self.num_ranges == 3:
            var lo1 = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range_start))
            var span1 = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range_end - self.range_start)
            )
            var lo2 = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range2_start))
            var span2 = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range2_end - self.range2_start)
            )
            var lo3 = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range3_start))
            var span3 = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range3_end - self.range3_start)
            )
            while pos + SIMD_WIDTH <= text_len:
                var chunk = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
                var in_range = _in_range_3(
                    chunk, lo1, span1, lo2, span2, lo3, span3
                )
                if in_range.reduce_or():
                    return pos + _first_true(in_range)
                pos += SIMD_WIDTH
        elif not self._has_exact_nibbles:
            return self._find_first_checked(text_ptr, start, text_len)
        else:
            return find_first_in_nibble_tables(
                self.lo_nibble_table,
                self.hi_nibble_table,
                self.lookup_table,
                text_ptr,
                start,
                text_len,
            )

        # Scalar tail (reached for range paths only; the nibble fallback
        # handles its own tail internally).
        while pos < text_len:
            if self.lookup_table[Int(text_ptr[unsafe_offset=pos])] != 0:
                return pos
            pos += 1
        return -1

    @no_inline
    def _find_first_checked(
        self, text_ptr: Pointer[Byte, _], start: Int, text_len: Int
    ) -> Int:
        """Do it when the nibble tables also find other bytes."""
        var pos = start
        while True:
            pos = find_first_in_nibble_tables(
                self.lo_nibble_table,
                self.hi_nibble_table,
                self.lookup_table,
                text_ptr,
                pos,
                text_len,
            )
            if (
                pos == -1
                or self.lookup_table[Int(text_ptr[unsafe_offset=pos])] != 0
            ):
                return pos
            pos += 1

    @always_inline
    def count_consecutive_matches(
        self, text_ptr: Pointer[Byte, _], start: Int, text_len: Int
    ) -> Int:
        """Count consecutive matching characters from start position.

        For contiguous byte ranges (e.g. [a-z], [0-9]), uses SIMD range
        comparison to process SIMD_WIDTH bytes per iteration. Falls back
        to 4-way unrolled scalar loop for non-contiguous character classes.

        Args:
            text_ptr: Pointer to text bytes.
            start: Starting position.
            text_len: Total length of text.

        Returns:
            Number of consecutive matching characters from start.
        """
        var pos = start

        # SIMD fast path for contiguous byte ranges (e.g. [a-z], [0-9]).
        # The main loop is 2-way unrolled so LLVM can pipeline the two
        # chunks' dependent op chains in parallel, doubling throughput on
        # long all-matching runs (e.g. `[a-z]+` on 10KB lowercase text).
        # The 1/2/3-range variants share the unroll skeleton and only
        # differ in the per-chunk predicate, expressed via _in_range_*
        # @always_inline helpers that collapse away at the call site.
        if self.num_ranges == 1:
            var lo = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range_start))
            var span = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range_end - self.range_start)
            )
            while pos + 2 * SIMD_WIDTH <= text_len:
                var c1 = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
                var c2 = text_ptr.unsafe_load[width=SIMD_WIDTH](
                    pos + SIMD_WIDTH
                )
                var r1 = _in_range_1(c1, lo, span)
                var r2 = _in_range_1(c2, lo, span)
                if (r1 & r2).reduce_and():
                    pos += 2 * SIMD_WIDTH
                    continue
                return pos + _first_false_in_two(r1, r2) - start
            while pos + SIMD_WIDTH <= text_len:
                var chunk = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
                var in_range = _in_range_1(chunk, lo, span)
                if in_range.reduce_and():
                    pos += SIMD_WIDTH
                else:
                    return pos + _first_false(in_range) - start
        elif self.num_ranges == 2:
            # Multi-range SIMD: 2 contiguous ranges combined with OR.
            # E.g., [a-zA-Z] = (a <= ch <= z) | (A <= ch <= Z).
            var lo1 = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range_start))
            var span1 = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range_end - self.range_start)
            )
            var lo2 = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range2_start))
            var span2 = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range2_end - self.range2_start)
            )
            while pos + 2 * SIMD_WIDTH <= text_len:
                var c1 = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
                var c2 = text_ptr.unsafe_load[width=SIMD_WIDTH](
                    pos + SIMD_WIDTH
                )
                var r1 = _in_range_2(c1, lo1, span1, lo2, span2)
                var r2 = _in_range_2(c2, lo1, span1, lo2, span2)
                if (r1 & r2).reduce_and():
                    pos += 2 * SIMD_WIDTH
                    continue
                return pos + _first_false_in_two(r1, r2) - start
            while pos + SIMD_WIDTH <= text_len:
                var chunk = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
                var in_range = _in_range_2(chunk, lo1, span1, lo2, span2)
                if in_range.reduce_and():
                    pos += SIMD_WIDTH
                else:
                    return pos + _first_false(in_range) - start
        elif self.num_ranges == 3:
            # Multi-range SIMD: 3 contiguous ranges combined with OR.
            # E.g., [a-zA-Z0-9] = (a <= ch <= z) | (A <= ch <= Z) | (0 <= ch <= 9).
            var lo1 = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range_start))
            var span1 = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range_end - self.range_start)
            )
            var lo2 = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range2_start))
            var span2 = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range2_end - self.range2_start)
            )
            var lo3 = SIMD[DType.uint8, SIMD_WIDTH](UInt8(self.range3_start))
            var span3 = SIMD[DType.uint8, SIMD_WIDTH](
                UInt8(self.range3_end - self.range3_start)
            )
            while pos + 2 * SIMD_WIDTH <= text_len:
                var c1 = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
                var c2 = text_ptr.unsafe_load[width=SIMD_WIDTH](
                    pos + SIMD_WIDTH
                )
                var r1 = _in_range_3(c1, lo1, span1, lo2, span2, lo3, span3)
                var r2 = _in_range_3(c2, lo1, span1, lo2, span2, lo3, span3)
                if (r1 & r2).reduce_and():
                    pos += 2 * SIMD_WIDTH
                    continue
                return pos + _first_false_in_two(r1, r2) - start
            while pos + SIMD_WIDTH <= text_len:
                var chunk = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
                var in_range = _in_range_3(
                    chunk, lo1, span1, lo2, span2, lo3, span3
                )
                if in_range.reduce_and():
                    pos += SIMD_WIDTH
                else:
                    return pos + _first_false(in_range) - start
        else:
            # Scalar 4-way unroll for non-contiguous character classes
            while pos + 4 <= text_len:
                if self.lookup_table[Int(text_ptr[unsafe_offset=pos])] == 0:
                    break
                if self.lookup_table[Int(text_ptr[unsafe_offset=pos + 1])] == 0:
                    pos += 1
                    break
                if self.lookup_table[Int(text_ptr[unsafe_offset=pos + 2])] == 0:
                    pos += 2
                    break
                if self.lookup_table[Int(text_ptr[unsafe_offset=pos + 3])] == 0:
                    pos += 3
                    break
                pos += 4

        # Scalar tail
        while pos < text_len:
            if self.lookup_table[Int(text_ptr[unsafe_offset=pos])] == 0:
                break
            pos += 1

        return pos - start


@always_inline
def _create_ascii_lowercase() -> CharacterClassSIMD:
    """Create SIMD matcher for ASCII lowercase letters [a-z]."""
    return CharacterClassSIMD(char["a"], char["z"])


@always_inline
def _create_ascii_uppercase() -> CharacterClassSIMD:
    """Create SIMD matcher for ASCII uppercase letters [A-Z]."""
    return CharacterClassSIMD(char["A"], char["Z"])


@always_inline
def _create_ascii_digits() -> CharacterClassSIMD:
    """Create SIMD matcher for ASCII digits [0-9]."""
    return CharacterClassSIMD(char["0"], char["9"])


@always_inline
def _create_ascii_alphanumeric() -> CharacterClassSIMD:
    """Create SIMD matcher for ASCII alphanumeric [a-zA-Z0-9]."""
    var result = CharacterClassSIMD("")

    for i in range(char["a"], char["z"] + 1):
        result.lookup_table[i] = 1
    for i in range(char["A"], char["Z"] + 1):
        result.lookup_table[i] = 1
    for i in range(char["0"], char["9"] + 1):
        result.lookup_table[i] = 1

    result._detect_ranges()
    result._build_nibble_tables()
    return result


@always_inline
def _create_whitespace() -> CharacterClassSIMD:
    """Create SIMD matcher for whitespace characters [ \\t\\n\\r\\f\\v]."""
    var whitespace_chars = " \t\n\r\f\v"
    return CharacterClassSIMD(whitespace_chars)


@always_inline
def _create_ascii_alpha() -> CharacterClassSIMD:
    """Create SIMD matcher for ASCII letters [a-zA-Z]."""
    var result = CharacterClassSIMD("")

    for i in range(char["a"], char["z"] + 1):
        result.lookup_table[i] = 1
    for i in range(char["A"], char["Z"] + 1):
        result.lookup_table[i] = 1

    result._detect_ranges()
    result._build_nibble_tables()
    return result


@always_inline
def _create_word_chars() -> CharacterClassSIMD:
    """Create SIMD matcher for word characters [a-zA-Z0-9_]."""
    return CharacterClassSIMD(WORD_CHARS)


def verify_match[
    O: ImmOrigin
](pattern: Span[Byte, _], text: StringSpan[O], pos: Int) -> Bool:
    """Verify that pattern matches at given position.

    Args:
        pattern: Pattern to verify.
        text: Text to check.
        pos: Position to check.

    Returns:
        True if pattern matches at this position.
    """
    var pattern_len = len(pattern)
    if pos + pattern_len > text.byte_length():
        return False

    var text_ptr = text.unsafe_ptr()
    var pattern_ptr = pattern.unsafe_ptr()
    for i in range(pattern_len):
        if text_ptr[unsafe_offset=pos + i] != pattern_ptr[unsafe_offset=i]:
            return False

    return True


def simd_search[
    O: ImmOrigin
](pattern: Span[Byte, _], text: StringSpan[O], start: Int = 0,) -> Int:
    """Search for pattern in text using SIMD acceleration.

    Two-byte memchr-style scan: compares text[pos] to pattern[0] AND
    text[pos+last] to pattern[last] in parallel via SIMD. Positions where
    BOTH match advance to verify_match; positions where only the first
    byte matches (the common false-positive case for the old single-byte
    scan) are filtered out without a verify call. For "hello" the
    discrimination factor is roughly the alphabet size (~26x fewer
    verifies on alphabet text).

    Args:
        pattern: Pattern slice of bytes.
        text: Text to search in.
        start: Starting position.

    Returns:
        Position of first match, or -1 if not found.
    """
    var pattern_len = len(pattern)
    if pattern_len == 0:
        return start  # Empty pattern matches at any position

    var text_len = text.byte_length()
    var text_ptr = text.unsafe_ptr()
    var pattern_ptr = pattern.unsafe_ptr()

    # Single-byte literal: pure memchr-style SIMD scan.
    if pattern_len == 1:
        return simd_find_byte(
            text_ptr, start, text_len, pattern_ptr[unsafe_offset=0]
        )

    # Two-byte anchored SIMD scan for pattern_len >= 2.
    var first_byte = pattern_ptr[unsafe_offset=0]
    var last_offset = pattern_len - 1
    var last_byte = pattern_ptr[unsafe_offset=last_offset]
    var first_splat = SIMD[DType.uint8, SIMD_WIDTH](first_byte)
    var last_splat = SIMD[DType.uint8, SIMD_WIDTH](last_byte)
    var pos = start

    while pos + SIMD_WIDTH + last_offset <= text_len:
        var chunk_a = text_ptr.unsafe_load[width=SIMD_WIDTH](pos)
        var chunk_b = text_ptr.unsafe_load[width=SIMD_WIDTH](pos + last_offset)
        var both = chunk_a.eq(first_splat) & chunk_b.eq(last_splat)
        if both.reduce_or():
            for i in range(SIMD_WIDTH):
                if both[i]:
                    var candidate_pos = pos + i
                    if verify_match(pattern, text, candidate_pos):
                        return candidate_pos
        pos += SIMD_WIDTH

    # Scalar tail: handles up to SIMD_WIDTH + pattern_len - 1 bytes.
    while pos + pattern_len <= text_len:
        if verify_match(pattern, text, pos):
            return pos
        pos += 1

    return -1


# Global SIMD matchers dictionary type
comptime SIMDMatchers = Dict[SimdMatcherKind, CharacterClassSIMD]

# Global SIMD matchers cache
comptime _SIMD_MATCHERS_GLOBAL = _Global["SIMDMatchers", _init_simd_matchers]


def _init_simd_matchers() -> SIMDMatchers:
    """Initialize the global SIMD matchers dictionary."""
    var matchers = SIMDMatchers()
    return matchers^


def _get_simd_matchers() -> Pointer[SIMDMatchers, MutUntrackedOrigin]:
    """Returns a pointer to the global SIMD matchers dictionary."""
    try:
        return _SIMD_MATCHERS_GLOBAL.get_or_create_ptr()
    except e:
        abort[prefix="ERROR:"](String(e))


@always_inline
def get_simd_matcher(matcher_type: SimdMatcherKind) -> CharacterClassSIMD:
    """Get a SIMD matcher by type from the global cache.
    Args:
        matcher_type: The predefined class.
    Returns:
        The corresponding CharacterClassSIMD matcher.
    """
    var matchers_ptr = _get_simd_matchers()

    # Try to get from cache
    try:
        return matchers_ptr[][matcher_type]
    except:
        var matcher: CharacterClassSIMD
        match matcher_type:
            case .whitespace:
                matcher = _create_whitespace()
            case .digits:
                matcher = _create_ascii_digits()
            case .alpha_lower:
                matcher = _create_ascii_lowercase()
            case .alpha_upper:
                matcher = _create_ascii_uppercase()
            case .alpha:
                matcher = _create_ascii_alpha()
            case .alnum:
                matcher = _create_ascii_alphanumeric()
            case .word_chars:
                matcher = _create_word_chars()
        matchers_ptr[][matcher_type] = matcher
        return matcher


@always_inline
def get_character_class_matcher(char_class: StringSpan) -> CharacterClassSIMD:
    """Get optimal cached matcher for character class string.

    This function detects common character class patterns and returns
    cached matchers to avoid repeated allocations.

    Args:
        char_class: Character class string (e.g., "0123456789", "[a-z]").

    Returns:
        Cached CharacterClassSIMD matcher if pattern is recognized,
        otherwise creates new matcher instance.
    """
    # Most common patterns - use cached SIMD matchers
    if char_class == DIGITS:
        return get_simd_matcher(SimdMatcherKind.digits)
    elif char_class == WORD_CHARS:
        return get_simd_matcher(SimdMatcherKind.word_chars)
    elif char_class == " \t\n\r\f":  # Common whitespace pattern
        return get_simd_matcher(SimdMatcherKind.whitespace)
    elif char_class == " \t\n\r\f\v":  # Extended whitespace with vertical tab
        return get_simd_matcher(SimdMatcherKind.whitespace)
    elif char_class == "abcdefghijklmnopqrstuvwxyz":  # [a-z]
        return get_simd_matcher(SimdMatcherKind.alpha_lower)
    elif char_class == "ABCDEFGHIJKLMNOPQRSTUVWXYZ":  # [A-Z]
        return get_simd_matcher(SimdMatcherKind.alpha_upper)
    elif (
        char_class == "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
    ):  # [a-zA-Z]
        return get_simd_matcher(SimdMatcherKind.alpha)
    elif (
        char_class
        == "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
    ):  # [a-zA-Z0-9]
        return get_simd_matcher(SimdMatcherKind.alnum)
    else:
        # Custom character class - create new matcher instance
        # These are not cached as they can be arbitrary patterns
        return CharacterClassSIMD(char_class)


@always_inline
def create_character_class_matcher(
    char_class: StringSpan,
) -> CharacterClassSIMD:
    """Construct a matcher for a character class string, bypassing the
    `_Global` cache.

    Same string-to-matcher mapping as `get_character_class_matcher`, but
    every matcher is built directly. This exists for the comptime DFA
    build path (`compile_dfa_pattern[use_matcher_cache=False]`): the
    `_Global` storage bottoms out in an external runtime call
    (`KGEN_CompilerRT_GetOrCreateGlobal`) that the comptime interpreter
    cannot execute, and the failure is a hard interpreter error rather
    than a catchable exception. Runtime callers should keep using the
    cached getter.

    Args:
        char_class: Character class string (e.g., "0123456789", "[a-z]").

    Returns:
        A freshly constructed CharacterClassSIMD matcher.
    """
    if char_class == DIGITS:
        return _create_ascii_digits()
    elif char_class == WORD_CHARS:
        return _create_word_chars()
    elif char_class == " \t\n\r\f":  # Common whitespace pattern
        return _create_whitespace()
    elif char_class == " \t\n\r\f\v":  # Extended whitespace with vertical tab
        return _create_whitespace()
    elif char_class == "abcdefghijklmnopqrstuvwxyz":  # [a-z]
        return _create_ascii_lowercase()
    elif char_class == "ABCDEFGHIJKLMNOPQRSTUVWXYZ":  # [A-Z]
        return _create_ascii_uppercase()
    elif (
        char_class == "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
    ):  # [a-zA-Z]
        return _create_ascii_alpha()
    elif (
        char_class
        == "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
    ):  # [a-zA-Z0-9]
        return _create_ascii_alphanumeric()
    else:
        return CharacterClassSIMD(char_class)
