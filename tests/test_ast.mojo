from std.testing import assert_equal, assert_true, assert_false, TestSuite

from regex.ast import (
    NodeKind,
    ASTNode,
    Element,
    WildcardElement,
    SpaceElement,
    RangeElement,
    StartElement,
    EndElement,
    OrNode,
    GroupNode,
)


def test_ASTNode() raises:
    var node = ASTNode(NodeKind.element)
    assert_equal(node.type, NodeKind.element)
    assert_false(node.has_children())
    assert_false(Bool(node.get_value()))


def test_Element() raises:
    var elem = Element("a")
    assert_equal(elem.type, NodeKind.element)
    assert_equal(elem.get_value().value(), "a")


def test_WildcardElement() raises:
    var we = WildcardElement()
    assert_equal(we.type, NodeKind.wildcard)


def test_SpaceElement() raises:
    var se = SpaceElement()
    assert_equal(se.type, NodeKind.space)


def test_RangeElement_positive_logic() raises:
    var re = RangeElement("[abc]", is_positive_logic=True)
    assert_equal(re.type, NodeKind.range)
    assert_equal(re.min, 1)
    assert_true(re.positive_logic)


def test_RangeElement_negative_logic() raises:
    var nre = RangeElement("[^abc]", is_positive_logic=False)
    assert_equal(nre.type, NodeKind.range)
    assert_equal(nre.min, 1)
    assert_false(nre.positive_logic)


def test_StartElement() raises:
    var start = StartElement()
    assert_equal(start.type, NodeKind.start)


def test_EndElement() raises:
    var end = EndElement()
    assert_equal(end.type, NodeKind.end)


def test_OrNode() raises:
    var or_node = OrNode(Element("a"), Element("b"))
    assert_equal(or_node.type, NodeKind.alternation)
    assert_equal(or_node.get_children_len(), 2)
    assert_equal(or_node.get_child(0).get_value().value(), "a")
    assert_equal(or_node.get_child(1).get_value().value(), "b")


def test_GroupNode() raises:
    var group = GroupNode([Element("a"), Element("b")], capturing_group=True)
    assert_equal(group.type, NodeKind.group)
    assert_true(group.is_capturing())
    assert_equal(group.get_children_len(), 2)
    assert_false(GroupNode([Element("a")]).is_capturing())


def test_copy_is_deep() raises:
    """A copied tree shares nothing with the original."""
    var original = GroupNode([Element("a"), GroupNode([Element("b")])])
    var copied = original.copy()
    assert_true(copied == original)
    original.children[1].children[0].min = 0
    original.children.append(Element("c"))
    assert_equal(copied.get_children_len(), 2)
    assert_equal(copied.get_child(1).get_child(0).min, 1)
    assert_false(copied == original)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
