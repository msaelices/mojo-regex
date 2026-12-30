"""The calls that `run.py` counts the allocations of."""

from std.benchmark import keep
from std.sys import argv
from std.ffi import external_call
from regex import (
    captures,
    captures_iter,
    escape,
    find_all,
    find_iter,
    full_match,
    match_first,
    search,
    split,
    sub,
)
from regex.matcher import CompiledRegex


def mark(on: Int32):
    external_call["alloc_mark", NoneType](on)


def run(which: String, n: Int) raises:
    var text = (
        "The quick brown fox jumps over 42 dogs, call 555-123-4567 or"
        " user_name@mail.com now. "
    )
    if which == "compile_simple":
        for _ in range(n):
            keep(Bool(CompiledRegex("[a-z]+\\d+").is_match("ab12")))
    elif which == "compile_words":
        for _ in range(n):
            keep(
                Bool(
                    CompiledRegex("\\b(\\w+)@(\\w+)\\.com").match_next(
                        "a@b.com"
                    )
                )
            )
    elif which == "search":
        for _ in range(n):
            keep(Bool(search("[a-z]+@[a-z]+", text)))
    elif which == "match_first":
        for _ in range(n):
            keep(Bool(match_first("[A-Za-z]+", text)))
    elif which == "find_all":
        for _ in range(n):
            keep(len(find_all("[a-z]+", text)))
    elif which == "find_iter":
        for _ in range(n):
            for m in find_iter("[a-z]+", text):
                keep(m.start_idx)
    elif which == "captures":
        for _ in range(n):
            keep(Bool(captures("(\\w+)@(\\w+)", text)))
    elif which == "captures_iter":
        for _ in range(n):
            for c in captures_iter("(\\w+) (\\w+)", text):
                keep(c.get_match_text().byte_length())
    elif which == "split":
        for _ in range(n):
            keep(len(split("[ ,]+", text)))
    elif which == "sub_literal":
        for _ in range(n):
            keep(sub("\\d+", "#", text).byte_length())
    elif which == "sub_group":
        for _ in range(n):
            keep(sub("(\\w+) (\\w+)", "\\2 \\1", text).byte_length())
    elif which == "sub_date":
        for _ in range(n):
            keep(
                sub(
                    "(\\d{3})-(\\d{3})-(\\d{4})", "(\\1) \\2-\\3", text
                ).byte_length()
            )
    elif which == "full_match":
        for _ in range(n):
            keep(Bool(full_match("[a-z]+", "abcdef")))
    elif which == "escape":
        for _ in range(n):
            keep(escape("a.b*c").byte_length())


def main() raises:
    var which = String(argv()[1])
    var n = Int(argv()[2])
    run(which, 3)  # Fill the caches
    mark(1)
    run(which, n)
    mark(0)
