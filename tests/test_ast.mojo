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
    NotNode,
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
    assert_true(elem.is_match("a"))
    assert_false(elem.is_match("b"))


def test_WildcardElement() raises:
    var we = WildcardElement()
    assert_equal(we.type, NodeKind.wildcard)
    assert_true(we.is_match("a"))
    assert_true(we.is_match("z"))
    assert_false(we.is_match("\n"))


def test_SpaceElement() raises:
    var se = SpaceElement()
    assert_equal(se.type, NodeKind.space)
    assert_true(se.is_match(" "))
    assert_true(se.is_match("\t"))
    assert_true(se.is_match("\n"))
    assert_true(se.is_match("\f"))
    assert_true(se.is_match("\r"))
    assert_false(se.is_match("t"))


def test_RangeElement_positive_logic() raises:
    var re = RangeElement("[abc]", is_positive_logic=True)
    assert_equal(re.type, NodeKind.range)
    assert_equal(re.min, 1)
    assert_true(re.positive_logic)
    assert_true(re.is_match("a"))
    assert_true(re.is_match("b"))
    assert_true(re.is_match("c"))
    assert_false(re.is_match("x"))


def test_RangeElement_negative_logic() raises:
    var nre = RangeElement("[^abc]", is_positive_logic=False)
    assert_equal(nre.type, NodeKind.range)
    assert_equal(nre.min, 1)
    assert_false(nre.positive_logic)
    assert_false(nre.is_match("a"))
    assert_false(nre.is_match("b"))
    assert_false(nre.is_match("c"))
    assert_true(nre.is_match("x"))


def test_StartElement() raises:
    var start = StartElement()
    assert_equal(start.type, NodeKind.start)
    assert_true(start.is_match("", 0, 10))
    assert_false(start.is_match("", 1, 10))


def test_EndElement() raises:
    var end = EndElement()
    assert_equal(end.type, NodeKind.end)
    assert_true(end.is_match("", 10, 10))
    assert_false(end.is_match("", 5, 10))


def test_OrNode() raises:
    var or_node = OrNode(Element("a"), Element("b"))
    assert_equal(or_node.type, NodeKind.alternation)
    assert_equal(or_node.get_children_len(), 2)
    assert_equal(or_node.get_child(0).get_value().value(), "a")
    assert_equal(or_node.get_child(1).get_value().value(), "b")


def test_NotNode() raises:
    var not_node = NotNode(Element("e"))
    assert_equal(not_node.type, NodeKind.negation)
    assert_equal(not_node.get_children_len(), 1)
    assert_equal(not_node.get_child(0).get_value().value(), "e")


def test_GroupNode() raises:
    var group = GroupNode([Element("a"), Element("b")], capturing_group=True)
    assert_equal(group.type, NodeKind.group)
    assert_true(group.is_capturing())
    assert_equal(group.get_children_len(), 2)
    assert_false(GroupNode([Element("a")]).is_capturing())


def test_is_leaf() raises:
    assert_true(Element("a").is_leaf())
    assert_true(WildcardElement().is_leaf())
    assert_true(StartElement().is_leaf())
    assert_true(EndElement().is_leaf())
    assert_true(RangeElement("[abc]").is_leaf())
    assert_false(OrNode(Element("a"), WildcardElement()).is_leaf())
    assert_false(GroupNode(List[ASTNode]()).is_leaf())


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
