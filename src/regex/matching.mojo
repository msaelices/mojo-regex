from std.memory import Pointer, unsafe_memcpy
from std.memory.alloc import unsafe_alloc


struct Match[origin: ImmOrigin](Copyable, Movable, TrivialRegisterPassable):
    """Contains the information of a match in a regular expression.

    Parameterized on the origin of the backing text, so the borrow into
    that text is compiler-tracked: a `Match` cannot outlive the string it
    points into. No AnyOrigin escape hatch."""

    # Trivially copyable in lists
    comptime __unsafe_is_trivially_copyable = True

    var group_id: Int
    """The ID of the capturing group (0 for the whole match)."""
    var start_idx: Int
    """Starting position of the match in the text."""
    var end_idx: Int
    """Ending position of the match in the text (exclusive)."""
    var text_ptr: Pointer[Byte, Self.origin]
    """Origin-tracked pointer to the start of the backing text bytes. Does
    not own memory; the `origin` parameter ties its lifetime to the source
    text. We store the base pointer (not a full slice) to keep Match at a
    32-byte footprint."""

    def __init__(
        out self,
        group_id: Int,
        start_idx: Int,
        end_idx: Int,
        text: StringSpan[Self.origin],
    ):
        self.group_id = group_id
        self.start_idx = start_idx
        self.end_idx = end_idx
        self.text_ptr = text.unsafe_ptr()

    def get_match_text(self) -> StringSpan[Self.origin]:
        """Returns the text that was matched."""
        return StringSpan[Self.origin](
            unsafe_from_utf8=Span[Byte, Self.origin](
                unsafe_ptr=self.text_ptr.unsafe_offset(self.start_idx),
                length=self.end_idx - self.start_idx,
            )
        )


struct MatchList[origin: ImmOrigin](Copyable, Movable, Sized):
    """Smart container for regex matches with lazy allocation and optimal reservation.

    This struct provides zero allocation until the first match is added, then
    reserves a small amount of capacity to avoid malloc churn for common cases.
    Provides List-compatible interface for easy integration with existing code.

    Parameterized on the backing-text origin it shares with the `Match`
    elements it stores.
    """

    comptime DEFAULT_RESERVE_SIZE = 8
    """Default number of matches to reserve on first allocation."""

    var _data: Pointer[Match[Self.origin], MutUntrackedOrigin]
    """Internal list storing the matches. Dangling (and never read
    from) until the first allocation runs through `_realloc`; tracked
    via `_capacity > 0` since 1.0.0b1 forbids null Pointer
    sentinels."""
    var _len: Int
    var _capacity: Int

    def __init__(
        out self,
        capacity: Int = 0,
    ):
        """Initialize empty Matches container."""
        self._data = Pointer[
            Match[Self.origin], MutUntrackedOrigin
        ].unsafe_dangling()
        self._capacity = 0
        self._len = 0
        if capacity > 0:
            self._realloc(capacity)

    @always_inline
    def __init__(
        out self,
        *,
        copy: Self,
    ):
        """Copy constructor."""
        self._data = Pointer[
            Match[Self.origin], MutUntrackedOrigin
        ].unsafe_dangling()
        self._len = 0
        self._capacity = 0
        if copy._len > 0:
            self._realloc(copy._capacity)
            unsafe_memcpy(dest=self._data, src=copy._data, count=copy._len)
            self._len = copy._len
        # # Comment when debug is done
        # var call_location = __call_location()
        # print("Copying MatchList", call_location)

    def __deinit__(deinit self):
        """Destructor to free allocated memory."""
        if self._capacity > 0:
            self._data.unsafe_free()

    @always_inline
    def __len__(self) -> Int:
        """Return the number of matches."""
        return self._len

    def __getitem__[
        I: Indexer
    ](ref self, idx: I) -> ref[self] Match[Self.origin]:
        """Gets the list element at the given index.

        Args:
            idx: The index of the element.

        Parameters:
            I: A type that can be used as an index.

        Returns:
            A reference to the match at the given index.
        """
        return self._data[unsafe_offset=idx]

    @no_inline
    def _realloc(mut self, new_capacity: Int):
        var new_data = unsafe_alloc[Match[Self.origin]](new_capacity)

        if self._capacity > 0:
            unsafe_memcpy(dest=new_data, src=self._data, count=len(self))
            self._data.unsafe_free()
        self._data = new_data
        self._capacity = new_capacity

    def append(
        mut self,
        m: Match[Self.origin],
    ):
        """Add a match to the container, reserving capacity on first use."""
        if self._len >= self._capacity:
            var new_capacity = max(
                self._capacity * 2, self.DEFAULT_RESERVE_SIZE
            )
            self._realloc(new_capacity)
        self._data[unsafe_offset=self._len] = m
        self._len += 1

    def clear(
        mut self,
    ):
        """Remove all matches but keep allocated capacity."""
        self._len = 0
