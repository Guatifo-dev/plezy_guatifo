/// Visible IPTV VOD groups. Continue Watching is a synthetic row and is
/// omitted entirely until at least one series qualifies for it.
List<String> buildIptvVodGroupOrder({
  required bool isSeriesTab,
  required bool hasContinueWatching,
  required bool showAllGroup,
  required List<String> categories,
}) => <String>[
  if (isSeriesTab && hasContinueWatching) '__continue_watching__',
  if (showAllGroup) '__all__',
  ...categories,
];

/// Keep selection attached to a stable group key. When a row disappears,
/// reuse its old visible position, clamped to the new order.
String? resolveIptvVodGroupSelection({
  required List<String> previousOrder,
  required String selectedGroup,
  required List<String> nextOrder,
  bool preferContinueWatching = false,
}) {
  if (nextOrder.isEmpty) return null;
  if (preferContinueWatching && nextOrder.contains('__continue_watching__')) {
    return '__continue_watching__';
  }
  if (nextOrder.contains(selectedGroup)) return selectedGroup;
  final oldIndex = previousOrder.indexOf(selectedGroup);
  final fallbackIndex = oldIndex < 0 ? 0 : oldIndex.clamp(0, nextOrder.length - 1).toInt();
  return nextOrder[fallbackIndex];
}
