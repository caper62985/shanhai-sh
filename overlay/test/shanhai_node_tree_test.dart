import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/common/shanhai_node_tree.dart';

void main() {
  const groups = {
    'GLOBAL': ['USA A', 'USA B', 'Other C', 'Japan', 'Singapore', 'Hong Kong', 'Auto'],
    'Japan': ['Japan A', 'Japan B'],
    'Singapore': ['Singapore A', 'Singapore B'],
    'Hong Kong': ['Hong Kong A'],
    'Auto': ['Japan A', 'Singapore A'],
  };
  const selectors = {'GLOBAL', 'Japan', 'Singapore', 'Hong Kong'};

  test('keeps all eight nodes, including five nodes sharing one endpoint', () {
    expect(
      collectSelectableNodeNames(
        root: 'GLOBAL',
        groupMembers: groups,
        selectorGroups: selectors,
      ),
      containsAll([
        'USA A',
        'USA B',
        'Other C',
        'Japan A',
        'Japan B',
        'Singapore A',
        'Singapore B',
        'Hong Kong A',
      ]),
    );
  });

  test('returns the full selector path for nested node switching', () {
    expect(
      selectorPathForNode(
        root: 'GLOBAL',
        node: 'Singapore B',
        groupMembers: groups,
        selectorGroups: selectors,
      ),
      ['GLOBAL', 'Singapore'],
    );
  });

  test('does not expand URL-test groups as manually selectable nodes', () {
    expect(
      collectSelectableNodeNames(
        root: 'GLOBAL',
        groupMembers: groups,
        selectorGroups: selectors,
      ),
      isNot(contains('Auto')),
    );
  });

  test('guards against selector cycles', () {
    expect(
      collectSelectableNodeNames(
        root: 'A',
        groupMembers: const {'A': ['B'], 'B': ['A', 'Node']},
        selectorGroups: const {'A', 'B'},
      ),
      ['Node'],
    );
  });
}
