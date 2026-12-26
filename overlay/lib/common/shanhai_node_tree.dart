/// Traverses only selectable selector groups reachable from the main group.
///
/// Group membership is keyed by proxy/group name, never by server address or
/// TLS servername. Distinct node names therefore remain distinct even when
/// they share the same endpoint.
List<String> collectSelectableNodeNames({
  required String root,
  required Map<String, List<String>> groupMembers,
  required Set<String> selectorGroups,
  Set<String> excluded = const {'DIRECT', 'REJECT'},
}) {
  final result = <String>{};
  final visited = <String>{};

  void visit(String groupName) {
    if (!visited.add(groupName)) return;
    for (final member in groupMembers[groupName] ?? const <String>[]) {
      if (selectorGroups.contains(member)) {
        visit(member);
      } else if (!groupMembers.containsKey(member) && !excluded.contains(member)) {
        result.add(member);
      }
    }
  }

  visit(root);
  return result.toList();
}

/// Returns the selector chain from [root] to the selector containing [node].
/// The caller selects the leaf first, then walks this path outward.
List<String>? selectorPathForNode({
  required String root,
  required String node,
  required Map<String, List<String>> groupMembers,
  required Set<String> selectorGroups,
}) {
  final visiting = <String>{};

  List<String>? visit(String groupName) {
    if (!visiting.add(groupName)) return null;
    for (final member in groupMembers[groupName] ?? const <String>[]) {
      if (selectorGroups.contains(member)) {
        final nested = visit(member);
        if (nested != null) return [groupName, ...nested];
      } else if (member == node && !groupMembers.containsKey(member)) {
        return [groupName];
      }
    }
    visiting.remove(groupName);
    return null;
  }

  return visit(root);
}
