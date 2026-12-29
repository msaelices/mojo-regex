from std.memory import ArcPointer, Pointer, unsafe_memcpy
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


struct Captures[origin: ImmOrigin](Copyable, Movable):
    """A match with its capture groups, by number or by name.

    Group 0 is the whole match. A group that took no part in it, such as the
    second one of `(a)|(b)` when it matches "a", is `None`. Asking for a group
    that the pattern does not have raises an error.
    """

    var _text: StringSpan[Self.origin]
    """The text that was searched."""
    var _slots: List[Int]
    """The start and the end of every group, or -1."""
    var _names: ArcPointer[List[String]]
    """The name of every group, as in `group_names()`."""

    def __init__(
        out self,
        text: StringSpan[Self.origin],
        var slots: List[Int],
        names: ArcPointer[List[String]],
    ):
        self._text = text
        self._slots = slots^
        self._names = names

    def get_match_text(self) -> StringSpan[Self.origin]:
        """Return the text of the whole match."""
        return self._slice(self._slots[0], self._slots[1])

    def _slice(self, start: Int, end: Int) -> StringSpan[Self.origin]:
        # Matching works on bytes, so it can split a character
        return StringSpan(unsafe_from_utf8=self._text.as_bytes()[start:end])

    def group(self, group: Int = 0) raises -> Optional[StringSpan[Self.origin]]:
        """Return the text of a group."""
        var span = self.span(group)
        if span[0] == -1:
            return None
        return self._slice(span[0], span[1])

    def group(
        self, name: StringSpan
    ) raises -> Optional[StringSpan[Self.origin]]:
        """Return the text of a group."""
        return self.group(find_group(self._names[], name))

    def groups(self) raises -> List[Optional[StringSpan[Self.origin]]]:
        """Return the text of every group, from group 1."""
        return [self.group(i) for i in range(1, len(self._names[]))]

    def group_dict(
        self,
    ) raises -> Dict[String, Optional[StringSpan[Self.origin]]]:
        """Return the text of the groups that have a name."""
        var result = Dict[String, Optional[StringSpan[Self.origin]]]()
        for i in range(1, len(self._names[])):
            ref name = self._names[][i]
            if name.byte_length() > 0:
                result[name] = self.group(i)
        return result^

    def span(self, group: Int = 0) raises -> Tuple[Int, Int]:
        """Return the start and the end of a group, or -1 and -1."""
        if not 0 <= group < len(self._names[]):
            raise Error("No such group: ", group)
        return (self._slots[2 * group], self._slots[2 * group + 1])

    def span(self, name: StringSpan) raises -> Tuple[Int, Int]:
        """Return the start and the end of a group, or -1 and -1."""
        return self.span(find_group(self._names[], name))

    def start(self, group: Int = 0) raises -> Int:
        """Return the position where a group starts, or -1."""
        return self.span(group)[0]

    def start(self, name: StringSpan) raises -> Int:
        """Return the position where a group starts, or -1."""
        return self.span(name)[0]

    def end(self, group: Int = 0) raises -> Int:
        """Return the position where a group ends, or -1."""
        return self.span(group)[1]

    def end(self, name: StringSpan) raises -> Int:
        """Return the position where a group ends, or -1."""
        return self.span(name)[1]


def find_group(names: List[String], name: StringSpan) raises -> Int:
    """Return the number of the group called `name`."""
    for i in range(1, len(names)):
        if names[i] == name and name.byte_length() > 0:
            return i
    raise Error("No such group: '", name, "'")


struct MatchListIterator[list_origin: ImmOrigin, origin: ImmOrigin](
    Copyable, Iterable, Iterator
):
    """The matches of a `MatchList`, one by one."""

    comptime Element = Match[Self.origin]
    comptime IteratorType[
        iterable_mut: Bool, //, iterable_origin: Origin[mut=iterable_mut]
    ]: Iterator = Self

    var _matches: Pointer[MatchList[Self.origin], Self.list_origin]
    var _next: Int

    def __init__(
        out self, matches: Pointer[MatchList[Self.origin], Self.list_origin]
    ):
        self._matches = matches
        self._next = 0

    def __iter__(ref self) -> Self.IteratorType[origin_of(self)]:
        return self.copy()

    @always_inline
    def __next__(mut self) raises StopIteration -> Self.Element:
        if self._next >= len(self._matches[]):
            raise StopIteration()
        self._next += 1
        return self._matches[][self._next - 1]


struct MatchList[origin: ImmOrigin](Copyable, Iterable, Movable, Sized):
    """Smart container for regex matches with lazy allocation and optimal reservation.

    This struct provides zero allocation until the first match is added, then
    reserves a small amount of capacity to avoid malloc churn for common cases.
    Provides List-compatible interface for easy integration with existing code.

    Parameterized on the backing-text origin it shares with the `Match`
    elements it stores.
    """

    comptime IteratorType[
        iterable_mut: Bool, //, iterable_origin: Origin[mut=iterable_mut]
    ]: Iterator = MatchListIterator[ImmOrigin(iterable_origin), Self.origin]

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

    def __iter__(ref self) -> Self.IteratorType[origin_of(self)]:
        """Iterate over the matches."""
        return MatchListIterator[ImmOrigin(origin_of(self)), Self.origin](
            Pointer(to=self)
        )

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
