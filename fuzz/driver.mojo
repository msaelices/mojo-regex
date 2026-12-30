"""Run `search` and `find_all` over a file of cases for `fuzz/run.py`.

Usage: driver CASES START. Each line is `hex(pattern) TAB hex(text) TAB groups`. Prints
`index TAB results` per case from START on, flushing every line so that the
caller can tell which case crashed or hung.
"""

from std.sys import argv

from regex import (
    Captures,
    captures,
    captures_iter,
    escape,
    find_all,
    find_iter,
    Flags,
    full_match,
    match_first,
    search,
    split,
    sub,
    subn,
)
from regex.aliases import char, next_character
from regex.matcher import CompiledRegex


def _unhex(text: StringSpan) -> String:
    var bytes = List[Byte](capacity=text.byte_length() // 2)
    var digits = text.as_bytes()
    for i in range(0, len(digits), 2):
        var value = 0
        for k in range(2):
            var c = Int(digits[i + k])
            value = value * 16 + (
                c - char["0"] if c <= char["9"] else c - char["a"] + 10
            )
        bytes.append(Byte(value))
    # SAFETY: run.py only encodes valid UTF-8.
    return String(StringSpan(unsafe_from_utf8=bytes))


def _first_group(m: Captures) raises -> String:
    if case .some(group) = m.group(1):
        return String("<", group, ">")
    return "<>"


def _check_iterators(pattern: String, text: String) raises -> Bool:
    """Check that the iterators find the same as `find_all`."""
    var matches = find_all(pattern, text)
    var count = 0
    for m in find_iter(pattern, text):
        if (
            count == len(matches)
            or m.start_idx != matches[count].start_idx
            or m.end_idx != matches[count].end_idx
        ):
            return False
        count += 1
    var with_groups = 0
    for m in captures_iter(pattern, text):
        if m.start() != matches[with_groups].start_idx:
            return False
        with_groups += 1
    return count == len(matches) and with_groups == count


def _check_linear(pattern: String, text: String) raises -> Bool:
    """Check that the search for slow cases finds the same as the usual one."""
    var regex = CompiledRegex(pattern)
    ref lazy_dfa = regex.matcher.lazy_dfa_matcher._lazy_dfa_ptr[]
    var is_same = True
    for start in range(min(text.byte_length(), 24) + 1):
        if next_character(text, start) != start:
            continue
        var wanted = lazy_dfa.match_next(text, start)
        var found = lazy_dfa.match_next_linear(text, start)
        if Bool(found) != Bool(wanted):
            is_same = False
        elif found:
            ref m = found.value()
            is_same = (
                is_same
                and m.start_idx == wanted.value().start_idx
                and m.end_idx == wanted.value().end_idx
            )
    _ = regex^  # `lazy_dfa` does not keep it alive
    return is_same


def _check_flags(pattern: String, text: String) raises -> Bool:
    """Check that `flags` does the same as `(?im)` at the start."""
    var bytes = pattern.as_bytes()
    if not pattern.startswith("(?"):
        return True
    var flags = Flags.NONE
    var i = 2
    while i < len(bytes) and Int(bytes[i]) != char[")"]:
        if Int(bytes[i]) == char["i"]:
            flags = flags | .IGNORE_CASE
        elif Int(bytes[i]) == char["m"]:
            flags = flags | .MULTILINE
        elif Int(bytes[i]) == char["s"]:
            flags = flags | .DOT_ALL
        elif Int(bytes[i]) == char["a"]:
            flags = flags | .ASCII
        else:
            return True  # Another kind of group
        i += 1
    var rest = String(StringSpan(unsafe_from_utf8=bytes[i + 1 :]))
    return sub(rest, "#", text, flags=flags) == sub(pattern, "#", text)


def _run(pattern: String, text: String, has_groups: Bool) -> String:
    try:
        var out = String("S")
        var found = search(pattern, text)
        if case .some(m) = found:
            out.write(m.start_idx, ",", m.end_idx)
        out += " F"
        var matches = find_all(pattern, text)
        for i in range(len(matches)):
            out.write(matches[i].start_idx, ",", matches[i].end_idx, ";")
        # `sub` walks the text on its own, so check it against `find_all`
        var wanted = String()
        var pos = 0
        for i in range(len(matches)):
            wanted += StringSpan(
                unsafe_from_utf8=text.as_bytes()[pos : matches[i].start_idx]
            )
            wanted += "#"
            pos = matches[i].end_idx
        wanted += StringSpan(unsafe_from_utf8=text.as_bytes()[pos:])
        if sub(pattern, "#", text) != wanted:
            out += " sub() disagrees with find_all()"
        if "#".join(split(pattern, text)) != wanted:
            out += " split() disagrees with find_all()"
        if subn(pattern, "#", text)[1] != len(matches):
            out += " subn() disagrees with find_all()"
        if not _check_iterators(pattern, text):
            out += " find_iter() disagrees with find_all()"
        if not _check_linear(pattern, text):
            out += " match_next_linear() disagrees with match_next()"
        if not _check_flags(pattern, text):
            out += " flags disagrees with the flags of the pattern"
        if not CompiledRegex(escape(text)).full_match(text):
            out += " escape() is wrong"
        if case .some(m) = full_match(pattern, text):
            out.write(" U", m.end_idx)
        var first = match_first(pattern, text)
        if case .some(m) = first:
            out.write(" M", m.end_idx)
        if has_groups:
            if case .some(groups) = captures(pattern, text):
                out += " C"
                for i in range(len(groups.groups()) + 1):
                    out.write(groups.start(i), ",", groups.end(i), ";")
                for entry in groups.group_dict().items():
                    var length = -1
                    if case .some(value) = entry.value:
                        length = value.byte_length()
                    out.write(entry.key, "=", length, ";")
            out += " G"
            var replaced = sub(pattern, "<\\1>", text)
            if sub(pattern, _first_group, text) != replaced:
                out += " sub() with a function is different"
            for b in replaced.as_bytes():
                out.write(Int(b), ".")
        return out
    except e:
        return String("E ", e)


def main() raises:
    var args = argv()
    var start = Int(String(args[2]))
    with open(String(args[1]), "r") as f:
        var content = f.read()
        var index = 0
        for line in content.split("\n"):
            if index >= start and line.byte_length() > 0:
                var fields = line.split("\t")
                print(
                    index,
                    _run(
                        _unhex(fields[0]), _unhex(fields[1]), fields[2] != "0"
                    ),
                    sep="\t",
                    flush=True,
                )
            index += 1
