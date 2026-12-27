from std.testing import (
    assert_equal,
    assert_true,
    assert_false,
    assert_raises,
    TestSuite,
)
from regex import match_first
from regex.ast import (
    NodeKind,
    ASTNode,
)
from regex.parser import parse


def test_simple_regex() raises:
    var ast = parse("a")
    assert_equal(ast.type, NodeKind.root)
    assert_equal(ast.get_children_len(), 1)
    ref child = ast.get_child(0)
    assert_equal(child.type, NodeKind.group)
    assert_equal(child.get_children_len(), 1)
    ref element = child.get_child(0)
    assert_equal(element.type, NodeKind.element)
    assert_equal(element.get_value().value(), "a")


def test_grouping() raises:
    var ast = parse("a(b)c")

    # Top level group
    ref top_group = ast.get_child(0)
    assert_equal(top_group.get_children_len(), 3)
    assert_equal(top_group.get_child(0).type, NodeKind.element)
    assert_equal(top_group.get_child(1).type, NodeKind.group)
    assert_equal(top_group.get_child(2).type, NodeKind.element)

    # Nested group
    ref nested_group = top_group.get_child(1)
    assert_equal(nested_group.get_children_len(), 1)
    assert_equal(nested_group.get_child(0).type, NodeKind.element)
    # Group content parsing should contain "b"
    assert_equal(nested_group.get_child(0).get_value().value(), "b")


def test_quantifiers() raises:
    var ast = parse("a*")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.type, NodeKind.element)
    assert_equal(element.min, 0)
    assert_equal(element.max, -1)  # -1 represents infinity


def test_match_start_end() raises:
    var ast = parse("^a$")
    ref top_group = ast.get_child(0)
    assert_equal(top_group.get_children_len(), 3)
    assert_equal(top_group.get_child(0).type, NodeKind.start)
    assert_equal(top_group.get_child(1).type, NodeKind.element)
    assert_equal(top_group.get_child(2).type, NodeKind.end)


def test_wildcard() raises:
    var ast = parse(".")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.type, NodeKind.wildcard)


def test_space_element() raises:
    var ast = parse("\\s")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.type, NodeKind.space)


def test_range_positive() raises:
    var ast = parse("[abc]")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.type, NodeKind.range)
    assert_equal(element.min, 1)  # Positive logic
    assert_true(element.positive_logic)  # Check positive logic flag
    assert_true(match_first("[abc]", "a"))
    assert_false(match_first("[abc]", "x"))


def test_range_negative() raises:
    var ast = parse("[^abc]")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.type, NodeKind.range)
    assert_equal(
        element.min, 1
    )  # Both positive and negative logic should match 1 character
    assert_false(element.positive_logic)  # Check negative logic flag
    assert_false(match_first("[^abc]", "a"))
    assert_true(match_first("[^abc]", "x"))


def test_empty_alternation_branches() raises:
    """Empty branches take two nodes each without adding pattern text."""
    for pattern in ["|", "||", "a||b", "(|)", "(||)|"]:
        ref top = parse(pattern).get_child(0)
        assert_true(top.type == .alternation or top.type == .group)


def test_empty_pattern() raises:
    var ast = parse("")
    assert_equal(ast.get_child(0).type, NodeKind.group)
    assert_false(ast.get_child(0).has_children())


def test_long_sequence_keeps_every_child() raises:
    """A sequence is not limited to 256 elements."""
    var pattern = String("ab") * 200
    var ast = parse(pattern)
    ref group = ast.get_child(0)
    assert_equal(group.get_children_len(), 400)
    assert_equal(group.get_child(0).value, "a")
    assert_equal(group.get_child(399).value, "b")


def test_tab_escape_is_a_tab() raises:
    var ast = parse("\\t")
    assert_equal(ast.get_child(0).get_child(0).value, "\t")


def test_or_operation() raises:
    var ast = parse("a|b")
    ref top_node = ast.get_child(0)
    assert_equal(top_node.type, NodeKind.alternation)
    assert_equal(top_node.get_children_len(), 2)


def test_curly_exact() raises:
    var ast = parse("a{3}")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.min, 3)
    assert_equal(element.max, 3)


def test_curly_range() raises:
    var ast = parse("a{2,5}")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.min, 2)
    assert_equal(element.max, 5)


def test_curly_braces_1() raises:
    var ast = parse("a{5}b")
    ref top_group = ast.get_child(0)
    assert_equal(top_group.get_children_len(), 2)


def test_parse_curly_2() raises:
    var ast = parse("a{,2}")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.type, NodeKind.element)
    assert_equal(element.min, 0)
    assert_equal(element.max, 2)


def test_parse_curly_3() raises:
    var ast = parse("a{2,}")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.type, NodeKind.element)
    assert_equal(element.min, 2)
    assert_equal(element.max, -1)  # -1 represents infinity


def test_parse_curly_4() raises:
    var ast = parse("a{,}")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.type, NodeKind.element)
    assert_equal(element.min, 0)
    assert_equal(element.max, -1)  # -1 represents infinity


def test_parse_match_start_end() raises:
    var ast = parse("^aaaa.*a$")
    ref top_group = ast.get_child(0)
    assert_equal(top_group.get_children_len(), 8)


def test_complex_regex() raises:
    var ast = parse("^[a-zA-Z]{1,20}@[a-zA-Z]\\.[a-z]{1,3}$")
    ref top_group = ast.get_child(0)
    # Our parser correctly produces 7 elements:
    # ^, [a-zA-Z]{1,20}, @, [a-zA-Z], \., [a-z]{1,3}, $
    assert_equal(top_group.get_children_len(), 7)

    # Verify structure: START, RANGE, ELEMENT, RANGE, ELEMENT, RANGE, END
    assert_equal(top_group.get_child(0).type, NodeKind.start)
    assert_equal(top_group.get_child(1).type, NodeKind.range)
    assert_equal(top_group.get_child(2).type, NodeKind.element)
    assert_equal(top_group.get_child(3).type, NodeKind.range)
    assert_equal(top_group.get_child(4).type, NodeKind.element)
    assert_equal(top_group.get_child(5).type, NodeKind.range)
    assert_equal(top_group.get_child(6).type, NodeKind.end)

    # Verify quantifiers on ranges
    assert_equal(top_group.get_child(1).min, 1)  # [a-zA-Z]{1,20}
    assert_equal(top_group.get_child(1).max, 20)
    assert_equal(top_group.get_child(5).min, 1)  # [a-z]{1,3}
    assert_equal(top_group.get_child(5).max, 3)


def test_range_1() raises:
    var ast = parse("[^a-z]")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.type, NodeKind.range)
    assert_equal(
        element.min, 1
    )  # Both positive and negative logic should match 1 character
    assert_false(match_first("[^a-z]", "a"))


def test_range_2() raises:
    var ast = parse("[^a-z-\\s-]")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.type, NodeKind.range)
    assert_false(match_first("[^a-z-\\s-]", "a"))
    assert_false(match_first("[^a-z-\\s-]", "-"))
    # Note: Space matching would need to be tested differently due to escaping


def test_range_3() raises:
    var ast = parse("[a-z-\\s-]")
    ref top_group = ast.get_child(0)
    ref element = top_group.get_child(0)
    assert_equal(element.type, NodeKind.range)
    assert_true(match_first("[a-z-\\s-]", "a"))
    assert_true(match_first("[a-z-\\s-]", "-"))
    # Note: Space matching would need to be tested differently due to escaping


def test_parse_fail_missing_closing_bracket() raises:
    with assert_raises():
        _ = parse("a[abc")


def test_parse_fail_unescaped_closing_bracket() raises:
    # Parser validation should raise error for unescaped closing bracket
    with assert_raises():
        _ = parse("abc]")


def test_parse_fail_unescaped_closing_parenthesis() raises:
    # Parser validation should raise error for unescaped closing parenthesis
    with assert_raises():
        _ = parse("a)")


def test_fail_no_closing_par() raises:
    with assert_raises():
        _ = parse("a[d]((vfw)")


def test_parse_fail_non_closed_range() raises:
    with assert_raises():
        _ = parse("[a")

    with assert_raises():
        _ = parse("[")


# import math
# import pytest
# from ..pyregexp.re_ast import (
#     RE,
#     EndElement,
#     GroupNode,
#     Element,
#     OrNode,
#     RangeElement,
#     SpaceElement,
#     StartElement,
# )
# from ..pyregexp.pyrser import Pyrser
#
#
# @pytest.fixture
# def parser():
#     return Pyrser()
#
#
# def test_simple_regex(parser: Pyrser) raises:
#     ast = parser.parse("a")
#     print(ast)
#     assert type(ast) is RE
#     assert type(ast.child) is GroupNode
#     assert type(ast.child.children[0]) is Element
#
#
# def test_grouping(parser: Pyrser) raises:
#     ast = parser.parse("a(b)c")
#
#     # top level group
#     assert len(ast.child.children) == 3
#     assert type(ast.child.children[0]) is Element
#     assert type(ast.child.children[1]) is GroupNode
#     assert type(ast.child.children[2]) is Element
#
#     # ast.child.children[1] group '(a)'
#     assert len(ast.child.children[1].children) == 1
#     assert type(ast.child.children[1].children[0]) is Element
#
#
# def test_curly_braces_1(parser: Pyrser) raises:
#     ast = parser.parse(r"a{5}b")
#     assert len(ast.child.children) == 2
#
#
# def test_fail_curly(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         parser.parse("a{3,3}}")
#
#
# def test_fail_no_closing_par(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         parser.parse("a[d]((vfw)")
#
#
# def test_parse_match_start_end(parser: Pyrser) raises:
#     ast = parser.parse("^aaaa.*a$")
#     assert len(ast.child.children) == 8
#
#
# def test_complex_regex(parser: Pyrser) raises:
#     ast = parser.parse(r"^[a-zA-Z]{1,20}@[a-zA-Z]\.[a-z]{1,3}$")
#     assert len(ast.child.children) == 7
#
#     assert type(ast.child.children[0]) is StartElement
#
#     assert type(ast.child.children[1]) is RangeElement
#     assert ast.child.children[1].min == 1
#     assert ast.child.children[1].max == 20
#
#     assert type(ast.child.children[2]) is Element
#
#     assert type(ast.child.children[3]) is RangeElement
#
#     assert type(ast.child.children[4]) is Element
#
#     assert type(ast.child.children[5]) is RangeElement
#     assert ast.child.children[5].min == 1
#     assert ast.child.children[5].max == 3
#
#     assert type(ast.child.children[6]) is EndElement
#
#
# def test_space_element(parser: Pyrser) raises:
#     ast = parser.parse(r"\s")
#     assert len(ast.child.children) == 1
#     assert type(ast.child.children[0]) is SpaceElement
#
#
# def test_range_1(parser: Pyrser) raises:
#     ast = parser.parse("[^a-z]")
#     assert len(ast.child.children) == 1
#     assert type(ast.child.children[0]) is RangeElement
#     assert ast.child.children[0].is_match("a") == False
#
#
# def test_range_2(parser: Pyrser) raises:
#     ast = parser.parse(r"[^a-z-\s-]")
#     assert len(ast.child.children) == 1
#     assert type(ast.child.children[0]) is RangeElement
#     assert ast.child.children[0].is_match("a") == False
#     assert ast.child.children[0].is_match("-") == False
#     ast.child.children[0].is_match(" ") == False
#
#
# def test_range_3(parser: Pyrser) raises:
#     ast = parser.parse(r"[a-z-\s-]")
#     assert len(ast.child.children) == 1
#     assert type(ast.child.children[0]) is RangeElement
#     assert ast.child.children[0].is_match("a") == True
#     assert ast.child.children[0].is_match("-") == True
#     ast.child.children[0].is_match(" ") == True
#
#
# def test_range_2(parser: Pyrser) raises:
#     ast = parser.parse(r"[\]]")
#     assert len(ast.child.children) == 1
#     assert type(ast.child.children[0]) is RangeElement
#     assert ast.child.children[0].is_match("]") == True
#
#
# def test_parse_curly_1(parser: Pyrser) raises:
#     ast = parser.parse(r"a{2}")
#     assert len(ast.child.children) == 1
#     assert type(ast.child.children[0]) is Element
#     assert ast.child.children[0].is_match("a") == True
#     assert ast.child.children[0].min == 2
#     ast.child.children[0].max == 2
#
#
# def test_parse_curly_2(parser: Pyrser) raises:
#     ast = parser.parse(r"a{,2}")
#     assert len(ast.child.children) == 1
#     assert type(ast.child.children[0]) is Element
#     assert ast.child.children[0].is_match("a") == True
#     assert ast.child.children[0].min == 0
#     ast.child.children[0].max == 2
#
#
# def test_parse_curly_3(parser: Pyrser) raises:
#     ast = parser.parse(r"a{2,}")
#     assert len(ast.child.children) == 1
#     assert type(ast.child.children[0]) is Element
#     assert ast.child.children[0].is_match("a") == True
#     assert ast.child.children[0].min == 2
#     ast.child.children[0].max == math.inf
#
#
# def test_parse_curly_4(parser: Pyrser) raises:
#     ast = parser.parse(r"a{,}")
#     assert len(ast.child.children) == 1
#     assert type(ast.child.children[0]) is Element
#     assert ast.child.children[0].is_match("a") == True
#     assert ast.child.children[0].min == 0
#     ast.child.children[0].max == math.inf
#
#
# def test_parse_fail_empty_curly(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         ast = parser.parse(r"a{}")
#
#
# def test_fail_quatifier_unescaped(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         ast = parser.parse(r"?")
#
#
# def test_parse_fail_missing_clising_bracket(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         ast = parser.parse(r"a[abc")
#
#
# def test_parse_fail_unescaped_closing_bracket(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         ast = parser.parse(r"abc]")
#
#
# def test_parse_fail_unescaped_closing_parenthesis(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         ast = parser.parse(r"a)")
#
#
# def test_parse_fail_unescaped_start(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         ast = parser.parse(r"^^")
#
#
# def test_parse_fail_unescaped_end(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         ast = parser.parse(r"$$")
#
#
# def test_parse_fail_swapped_range(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         ast = parser.parse(r"[z-a]")
#
#
# def test_parse_fail_non_capturing_group(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         parser.parse(r"(?")
#
#     with pytest.raises(Exception):
#         parser.parse(r"(?aa")
#
#
# def test_parse_fail_non_closed_range(parser: Pyrser) raises:
#     with pytest.raises(Exception):
#         parser.parse(r"[a")
#
#     with pytest.raises(Exception):
#         parser.parse(r"[")
#
#
# def test_parse_onrnode_groups_names(parser: Pyrser) raises:
#     regex = r"a|b"
#     ast = parser.parse(regex)
#     assert len(ast.children) == 1
#     assert isinstance(ast.child, OrNode)
#     assert isinstance(ast.child.left, GroupNode)
#     assert isinstance(ast.child.right, GroupNode)
#     assert ast.child.left.group_name == ast.child.right.group_name
#     assert ast.child.left.group_id == ast.child.right.group_id
#
#
# def test_groups_names_double_ornode(parser: Pyrser) raises:
#     regex = r"a|b|c"
#     ast = parser.parse(regex)
#     assert len(ast.children) == 1
#     assert isinstance(ast.child, OrNode)
#     assert isinstance(ast.child.left, GroupNode)
#     leftmost_gid = ast.child.left.group_id
#     leftmost_gname = ast.child.left.group_name
#
#     assert isinstance(ast.child.right, OrNode)
#     assert isinstance(ast.child.right.left, GroupNode)
#     central_gid = ast.child.right.left.group_id
#     central_gname = ast.child.right.left.group_name
#
#     assert isinstance(ast.child.right.right, GroupNode)
#     rightmost_gid = ast.child.right.right.group_id
#     rightmost_gname = ast.child.right.right.group_name
#
#     assert leftmost_gid == central_gid
#     assert central_gid == rightmost_gid
#     assert leftmost_gname == central_gname
#     assert central_gname == rightmost_gname


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
