"""Run `search` and `findall` over a file of cases for `fuzz/run.py`.

Usage: driver CASES START. Each line is `hex(pattern) TAB hex(text) TAB groups`. Prints
`index TAB results` per case from START on, flushing every line so that the
caller can tell which case crashed or hung.
"""

from std.sys import argv

from regex import captures, findall, match_first, search, sub
from regex.aliases import char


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


def _run(pattern: String, text: String, has_groups: Bool) -> String:
    try:
        var out = String("S")
        var found = search(pattern, text)
        if case .some(m) = found:
            out.write(m.start_idx, ",", m.end_idx)
        out += " F"
        var matches = findall(pattern, text)
        for i in range(len(matches)):
            out.write(matches[i].start_idx, ",", matches[i].end_idx, ";")
        # `sub` walks the text on its own, so check it against `findall`
        var wanted = String()
        var pos = 0
        for i in range(len(matches)):
            wanted += text[byte = pos : matches[i].start_idx]
            wanted += "#"
            pos = matches[i].end_idx
        wanted += text[byte=pos:]
        if sub(pattern, "#", text) != wanted:
            out += " sub() disagrees with findall()"
        var first = match_first(pattern, text)
        if case .some(m) = first:
            out.write(" M", m.end_idx)
        if has_groups:
            if case .some(groups) = captures(pattern, text):
                out += " C"
                for i in range(len(groups.groups()) + 1):
                    out.write(groups.start(i), ",", groups.end(i), ";")
                for entry in groups.groupdict().items():
                    var length = -1
                    if case .some(value) = entry.value:
                        length = value.byte_length()
                    out.write(entry.key, "=", length, ";")
            out += " G"
            for b in sub(pattern, "<\\1>", text).as_bytes():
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
