import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:flutter/material.dart';
import 'package:cached_network_image_ce/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../focus/focusable_button.dart';
import '../models/iptv_vod_item.dart';
import '../media/media_item.dart';
import '../media/media_kind.dart';
import 'media_detail_screen.dart';
import '../widgets/tv_spotlight_background.dart';
import '../services/iptv_vod_catalog_service.dart';
import 'livetv/vision_iptv_screen.dart' as vision_theme;

class IptvVodScreen extends StatefulWidget {
  final int initialTab;
  const IptvVodScreen({super.key, this.initialTab = 0});
  @override
  State<IptvVodScreen> createState() => _IptvVodScreenState();
}

class _IptvVodScreenState extends State<IptvVodScreen> {
  final _service = IptvVodCatalogService();
  final ScrollController _catalogScrollController = ScrollController();
  final ScrollController _groupsScrollController = ScrollController();
  final FocusNode _groupPanelFocusNode = FocusNode(debugLabel: 'VOD panel de grupos');
  final Map<String, FocusNode> _groupTileFocusNodes = <String, FocusNode>{};
  static const double _groupTileExtent = 58.0;
  List<IptvVodItem>? _derivedSource;
  int? _derivedTab;
  List<IptvVodItem> _derivedAllItems = const [];
  List<String> _derivedGroups = const [];
  final Map<String, List<IptvVodItem>> _sortedGroupItems = {};
  final Map<String, int> _groupCounts = {};
  final ValueNotifier<String> _selectedGroupNotifier = ValueNotifier<String>('__all__');
  String? _visibleCacheKey;
  List<IptvVodItem> _visibleCache = const [];
  double _gridRowStride = 1;
  int _visibleGridRow = 0;
  late Future<List<IptvVodItem>> _catalog = _service.load();
  late int _tab = widget.initialTab.clamp(0, 1).toInt();
  String _selectedGroup = '__all__';
  String _sortMode = 'original';
  static const String _showAllGroupPreferenceKey = 'iptv_vod_show_all_group';
  bool _showAllGroup = true;
  bool _showAllGroupPreferenceLoaded = false;
  String _searchQuery = '';
  IptvVodItem? _focusedItem;
  String? _focusedPosterKey;
  // IPTV-only artwork state: keep the last valid fanart mounted while the
  // newly focused Xtream item is still loading its backdrop.
  IptvVodItem? _lastValidBackdropItem;
  bool _showGroups = true;
  Timer? _detailsDebounce;
  Timer? _posterPrecacheDebounce;
  final Map<String, Future<void>> _posterPrecacheInFlight = <String, Future<void>>{};
  final Map<String, IptvVodItem> _detailsCache = {};
  final Set<String> _detailsRequested = {};
  final Map<String, FocusNode> _posterFocusNodes = {};
  final Map<String, IptvVodItem> _lastFocusedItemByGroup = {};
  int _lastFocusedPosterIndex = 0;
  int _gridRowBeforeGroups = 0;
  bool _hasGridPositionBeforeGroups = false;
  final FocusNode _searchFocusNode = FocusNode(debugLabel: 'VOD buscar');
  final FocusNode _sortFocusNode = FocusNode(debugLabel: 'VOD ajustes y orden');
  bool _groupPanelHasFocus = false;
  bool _sortHasFocus = false;
  bool _reorderingGroups = false;
  String? _movingGroup;
  final Set<String> _hiddenGroups = <String>{};
  List<String> _customGroupOrder = <String>[];
  static const String _groupOrderPreferenceKey = 'iptv_vod_group_order_v1';
  static const String _hiddenGroupsPreferenceKey = 'iptv_vod_hidden_groups_v1';
  final Map<String, File> _posterLocalFiles = <String, File>{};
  Future<Directory>? _posterCacheDirectoryFuture;

  void _prepareDerivedCatalog(List<IptvVodItem> source) {
    if (identical(_derivedSource, source) && _derivedTab == _tab) return;
    _derivedSource = source;
    _derivedTab = _tab;
    final kind = _tab == 0 ? IptvVodKind.movie : IptvVodKind.series;
    _derivedAllItems = source.where((item) => item.kind == kind).toList(growable: false);
    final discoveredGroups = <String>{
      for (final item in _derivedAllItems)
        (item.categoryName?.trim().isNotEmpty == true
            ? item.categoryName!.trim() : 'Sin categoría'),
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    _derivedGroups = <String>[
      ..._customGroupOrder.where(discoveredGroups.contains),
      ...discoveredGroups.where((key) => !_customGroupOrder.contains(key)),
    ].where((key) => !_hiddenGroups.contains(key)).toList();
    _sortedGroupItems.clear();
    _groupCounts.clear();
    for (final item in _derivedAllItems) {
      final key = item.categoryName?.trim().isNotEmpty == true
          ? item.categoryName!.trim() : 'Sin categoría';
      _groupCounts.update(key, (count) => count + 1, ifAbsent: () => 1);
    }
    _visibleCacheKey = null;
  }

  List<IptvVodItem> _itemsForGroup(String groupKey) {
    final cached = _sortedGroupItems[groupKey];
    if (cached != null) return cached;
    final values = groupKey == '__all__'
        ? _derivedAllItems
        : _derivedAllItems.where((item) =>
            (item.categoryName?.trim().isNotEmpty == true
                ? item.categoryName!.trim() : 'Sin categoría') == groupKey).toList();
    final sorted = List<IptvVodItem>.unmodifiable(_sortItems(values));
    _sortedGroupItems[groupKey] = sorted;
    return sorted;
  }

  List<IptvVodItem> _visibleItemsForSelection() {
    final key = '$_tab|$_sortMode|$_selectedGroup|$_searchQuery';
    if (_visibleCacheKey == key) return _visibleCache;
    final base = _itemsForGroup(_selectedGroup);
    _visibleCache = _searchQuery.isEmpty
        ? base
        : List<IptvVodItem>.unmodifiable(base.where((item) =>
            item.title.toLowerCase().contains(_searchQuery.toLowerCase())));
    _visibleCacheKey = key;
    return _visibleCache;
  }

  Timer? _groupHoldDelay;
  Timer? _groupRepeatTimer;
  LogicalKeyboardKey? _groupHeldKey;
  bool _groupScrollScheduled = false;

  void _scheduleGroupPanelScroll(List<String> order) {
    if (_groupScrollScheduled) return;
    _groupScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _groupScrollScheduled = false;
      if (!mounted || !_showGroups || !_groupsScrollController.hasClients) return;
      final index = order.indexOf(_selectedGroup);
      if (index < 0) return;
      final position = _groupsScrollController.position;
      // Match the Live TV group panel: keep the selected row near the
      // vertical centre so it remains visible and clearly highlighted.
      final leadingPadding = MediaQuery.paddingOf(context).top + kToolbarHeight + 8.0;
      final rowCenter = leadingPadding + index * _groupTileExtent + _groupTileExtent / 2;
      final offset = (rowCenter - position.viewportDimension / 2)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if ((position.pixels - offset).abs() > 0.5) {
        _groupsScrollController.jumpTo(offset);
      }
    });
  }

  void _focusGroupAt(List<String> order, int index) {
    if (order.isEmpty || !_showGroups) return;
    final targetIndex = ((index % order.length) + order.length) % order.length;
    final targetKey = order[targetIndex];
    if (_selectedGroup != targetKey) {
      final item = _itemsForGroup(targetKey).firstOrNull;
      // Keep the poster catalogue and spotlight synchronized with the
      // selected group while browsing. The group list itself remains lazy,
      // and its selected-row paint is driven by the notifier.
      setState(() {
        _selectedGroup = targetKey;
        _visibleCacheKey = null;
        _visibleGridRow = 0;
        _focusedItem = item == null ? null : (_detailsCache[item.stableKey] ?? item);
      });
      _selectedGroupNotifier.value = targetKey;
      if (item != null) _scheduleDetails(item);
      _scheduleGroupPosterPrecache(targetKey);
    }
    _scheduleGroupPanelScroll(order);
  }

  void _stopGroupRepeat() {
    _groupHoldDelay?.cancel();
    _groupHoldDelay = null;
    _groupRepeatTimer?.cancel();
    _groupRepeatTimer = null;
    _groupHeldKey = null;
  }

  void _repeatGroupKey(List<String> order, LogicalKeyboardKey key) {
    if (_groupHeldKey != key ||
        !HardwareKeyboard.instance.logicalKeysPressed.contains(key) ||
        !_showGroups) {
      _stopGroupRepeat();
      return;
    }
    final current = order.indexOf(_selectedGroup);
    _focusGroupAt(order, (current < 0 ? 0 : current) +
        (key == LogicalKeyboardKey.arrowDown ? 1 : -1));
  }

  KeyEventResult _handleGroupPanelKey(List<String> order, KeyEvent event) {
    final key = event.logicalKey;
    if (_reorderingGroups) {
      final isBack = key == LogicalKeyboardKey.escape ||
          key == LogicalKeyboardKey.goBack ||
          key == LogicalKeyboardKey.browserBack;
      if (isBack) {
        if (event is KeyDownEvent) {
          _stopGroupRepeat();
          setState(() { _reorderingGroups = false; _movingGroup = null; });
          unawaited(_saveGroupPanelPreferences());
          final focusKey = order.contains(_selectedGroup) ? _selectedGroup : (order.isNotEmpty ? order.first : null);
          if (focusKey != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _showGroups) _groupTileFocusNodes[focusKey]?.requestFocus();
            });
          }
        }
        return KeyEventResult.handled;
      }
      // Match the IPTV group manager: arrows reorder only after a long OK
      // press has explicitly entered move mode. Before that, normal focus
      // navigation remains available and short OK is handled by the tile.
      final movingKey = _movingGroup;
      if (movingKey == null) return KeyEventResult.ignored;
      final current = order.indexOf(movingKey);
      if (current < 0) return KeyEventResult.handled;
      if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
        if (event is KeyDownEvent || event is KeyRepeatEvent) {
          final target = (current + (key == LogicalKeyboardKey.arrowUp ? -1 : 1)).clamp(0, order.length - 1);
          if (target != current) {
            final updated = List<String>.from(order);
            final moving = updated.removeAt(current);
            updated.insert(target, moving);
            setState(() {
              _customGroupOrder = updated.where((entry) => entry != '__all__').toList();
              _derivedSource = null;
              _movingGroup = moving;
              _selectedGroup = moving;
              _selectedGroupNotifier.value = moving;
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _groupTileFocusNodes[moving]?.requestFocus();
            });
          }
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
        if ((event is KeyDownEvent || event is KeyRepeatEvent)) {
          final target = key == LogicalKeyboardKey.arrowLeft ? 0 : order.length - 1;
          if (target != current) {
            final updated = List<String>.from(order);
            final moving = updated.removeAt(current);
            updated.insert(target, moving);
            setState(() {
              _customGroupOrder = updated.where((entry) => entry != '__all__').toList();
              _derivedSource = null;
              _movingGroup = moving;
              _selectedGroup = moving;
              _selectedGroupNotifier.value = moving;
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _groupTileFocusNodes[moving]?.requestFocus();
            });
          }
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.handled;
    }
    // The first group is the top edge of this panel: Up returns to the
    // AppBar controls instead of wrapping around and trapping the user.
    if (key == LogicalKeyboardKey.arrowUp &&
        order.isNotEmpty && order.indexOf(_selectedGroup) <= 0) {
      if (event is KeyDownEvent) {
        _stopGroupRepeat();
        _sortFocusNode.requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      if (event is KeyDownEvent) {
        _stopGroupRepeat();
        _groupHeldKey = key;
        _repeatGroupKey(order, key);
        _groupHoldDelay = Timer(const Duration(milliseconds: 380), () {
          if (_groupHeldKey != key ||
              !HardwareKeyboard.instance.logicalKeysPressed.contains(key)) return;
          _groupRepeatTimer = Timer.periodic(const Duration(milliseconds: 150), (_) {
            _repeatGroupKey(order, key);
          });
        });
      } else if (event is KeyRepeatEvent) {
        // Fire TV can emit native repeats in addition to our single repeat
        // timer. Consume them to prevent double/irregular movement.
      } else if (event is KeyUpEvent && _groupHeldKey == key) {
        _stopGroupRepeat();
      }
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (key == LogicalKeyboardKey.arrowRight ||
          key == LogicalKeyboardKey.select ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter) {
        _stopGroupRepeat();
        _chooseSelectedGroup(order);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _chooseSelectedGroup(List<String> order) {
    final key = order.contains(_selectedGroup) ? _selectedGroup : order.firstOrNull;
    if (key == null) return;
    final items = _itemsForGroup(key);
    if (items.isEmpty) return;
    final remembered = _lastFocusedItemByGroup[key];
    final restoreItem = remembered == null
        ? items.first
        : items.where((entry) => entry.stableKey == remembered.stableKey).firstOrNull ?? items.first;
    _selectedGroup = key;
    _selectedGroupNotifier.value = key;
    setState(() {
      _visibleCacheKey = null;
      _visibleGridRow = 0;
      _focusedItem = _detailsCache[restoreItem.stableKey] ?? restoreItem;
      _showGroups = false;
    });
    _scheduleDetails(restoreItem);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_catalogScrollController.hasClients) _catalogScrollController.jumpTo(0);
      final index = items.indexWhere((entry) => entry.stableKey == restoreItem.stableKey);
      final safeIndex = index < 0 ? 0 : index;
      _lastFocusedPosterIndex = safeIndex;
      _posterNode(restoreItem, safeIndex).requestFocus();
      _hasGridPositionBeforeGroups = false;
    });
  }

  void _focusPosterInAdjacentGroup(List<String> groups, List<IptvVodItem> allItems,
      {required bool next, required int column}) {
    if (groups.isEmpty) return;
    final currentIndex = groups.indexOf(_selectedGroup);
    final safeCurrent = currentIndex < 0 ? 0 : currentIndex;
    final targetGroup = groups[(safeCurrent + (next ? 1 : groups.length - 1)) % groups.length];
    final targetItems = _itemsForGroup(targetGroup);
    if (targetItems.isEmpty) return;
    final targetRow = next ? 0 : (targetItems.length - 1) ~/ 7;
    final targetIndex = (next
        ? column.clamp(0, targetItems.length - 1)
        : (targetRow * 7 + column).clamp(targetRow * 7, targetItems.length - 1)).toInt();
    final item = targetItems[targetIndex];
    setState(() {
      _selectedGroup = targetGroup;
      _selectedGroupNotifier.value = targetGroup;
      _visibleGridRow = targetRow;
      _focusedItem = _detailsCache[item.stableKey] ?? item;
      _lastFocusedItemByGroup[targetGroup] = item;
      _lastFocusedPosterIndex = targetIndex;
      _visibleCacheKey = null;
    });
    _scheduleDetails(item);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_catalogScrollController.hasClients) {
        final position = _catalogScrollController.position;
        final target = (targetRow * _gridRowStride)
            .clamp(position.minScrollExtent, position.maxScrollExtent).toDouble();
        _catalogScrollController.jumpTo(target);
      }
      _posterNode(item, targetIndex).requestFocus();
    });
  }
  FocusNode _posterNode(IptvVodItem item, int index) => _posterFocusNodes.putIfAbsent(
    item.stableKey, () => index == 0 ? _firstPosterFocus : FocusNode(debugLabel: 'VOD poster ${item.stableKey}'));
  final FocusNode _firstPosterFocus = FocusNode(debugLabel: 'VOD primer cartel');
  vision_theme.VisionIptvMenuColors? _vodPalette;

  @override
  void initState() {
    super.initState();
    _sortFocusNode.addListener(_onSortFocusChanged);
    _searchFocusNode.onKeyEvent = (node, event) {
      if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.arrowDown) {
        final item = _lastFocusedItemByGroup[_selectedGroup];
        final index = item == null ? -1 : _visibleIndexForKey(item.stableKey);
        final targetIndex = index >= 0 ? index : _lastFocusedPosterIndex;
        _focusPosterAt(targetIndex);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
    _loadVodPalette();
    _loadShowAllGroupPreference();
    _loadGroupPanelPreferences();
    unawaited(_refreshCatalogInBackgroundIfDue());
  }


  Future<void> _refreshCatalogInBackgroundIfDue() async {
    try {
      // Let the cached catalogue paint first; the daily refresh must never
      // delay entry into the VOD screen.
      await _catalog;
      if (!mounted) return;
      final refreshed = await _service.refreshIfDue();
      if (!refreshed || !mounted) return;
      final updated = _service.load();
      setState(() => _catalog = updated);
    } catch (_) {
      // Keep the last valid cache. The manual refresh remains available.
    }
  }

  Future<void> _loadShowAllGroupPreference() async {
    final prefs = await SharedPreferences.getInstance();
    final showAll = prefs.getBool(_showAllGroupPreferenceKey) ?? true;
    if (!mounted) return;

    // Do not build the catalogue with the implicit __all__ selection while
    // the saved visibility preference is being restored. When "All" is hidden,
    // start from the first real category so Discover never opens an invisible
    // all-items catalogue.
    if (!showAll) {
      final loadedItems = await _catalog;
      if (!mounted) return;
      final kind = _tab == 0 ? IptvVodKind.movie : IptvVodKind.series;
      final items = loadedItems.where((item) => item.kind == kind).toList();
      final groups = <String>{
        for (final item in items)
          (item.categoryName?.trim().isNotEmpty == true
              ? item.categoryName!.trim()
              : 'Sin categoría'),
      }.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      if (groups.isNotEmpty) {
        final firstGroup = groups.first;
        final firstItem = items.firstWhere((item) =>
            (item.categoryName?.trim().isNotEmpty == true
                ? item.categoryName!.trim()
                : 'Sin categoría') == firstGroup);
        _selectedGroup = firstGroup;
        _selectedGroupNotifier.value = firstGroup;
        _focusedItem = firstItem;
        _lastFocusedItemByGroup[firstGroup] = firstItem;
      }
    }

    if (!mounted) return;
    setState(() {
      _showAllGroup = showAll;
      _showAllGroupPreferenceLoaded = true;
    });
    // Entering VOD from Discover must land on the first group, not leave
    // keyboard focus floating outside the panel.
    await _catalog;
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_showGroups) return;
      // Give SELECT ownership to a group tile, not the panel ancestor.
      // This lets the tile detect long press and the remote Menu key.
      final firstTile = _groupTileFocusNodes.values.firstOrNull;
      (firstTile ?? _groupPanelFocusNode).requestFocus();
    });
  }

  Future<void> _loadGroupPanelPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _customGroupOrder = prefs.getStringList(_groupOrderPreferenceKey) ?? <String>[];
      _hiddenGroups..clear()..addAll(prefs.getStringList(_hiddenGroupsPreferenceKey) ?? <String>[]);
      _derivedSource = null;
    });
  }

  Future<void> _saveGroupPanelPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_groupOrderPreferenceKey, _customGroupOrder);
    await prefs.setStringList(_hiddenGroupsPreferenceKey, _hiddenGroups.toList());
  }

  Future<void> _hideVodGroup(String key) async {
    if (key == '__all__') return;
    setState(() {
      _hiddenGroups.add(key);
      _derivedSource = null;
      if (_selectedGroup == key) {
        final next = _showAllGroup ? '__all__' : '';
        _selectedGroup = next;
        _selectedGroupNotifier.value = next;
        _visibleCacheKey = null;
        _focusedItem = next.isEmpty ? null : _itemsForGroup(next).firstOrNull;
      }
    });
    await _saveGroupPanelPreferences();
  }

  Future<void> _showVodGroupActions(String key, String title) async {
    final palette = _vodPalette ?? await vision_theme.loadVisionIptvMenuColors();
    if (!mounted) return;
    final action = await showDialog<String>(
      context: context,
      barrierColor: Colors.black54,
      builder: (dialogContext) => Dialog(
        backgroundColor: palette.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: SizedBox(width: 360, child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: TextStyle(color: palette.text, fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            FocusableButton(autofocus: true, useBackgroundFocus: true, focusColor: palette.focus,
              onPressed: () => Navigator.pop(dialogContext, 'reorder'),
              child: Padding(padding: const EdgeInsets.all(12), child: Text('Ordenar grupos', style: TextStyle(color: palette.text)))),
            FocusableButton(useBackgroundFocus: true, focusColor: palette.focus,
              onPressed: () => Navigator.pop(dialogContext, 'hide'),
              child: Padding(padding: const EdgeInsets.all(12), child: Text('Ocultar grupo', style: TextStyle(color: palette.text)))),
          ]),
        )),
      ),
    );
    if (!mounted) return;
    if (action == 'hide') {
      await _hideVodGroup(key);
      if (!mounted) return;
      final focusKey = _selectedGroup.isNotEmpty ? _selectedGroup : '__all__';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_showGroups) return;
        (_groupTileFocusNodes[focusKey]?.canRequestFocus == true
            ? _groupTileFocusNodes[focusKey]!
            : _groupTileFocusNodes['__all__'] ?? _groupPanelFocusNode).requestFocus();
      });
    } else if (action == 'reorder') {
      setState(() { _reorderingGroups = true; _movingGroup = null; _selectedGroup = key; _selectedGroupNotifier.value = key; _groupPanelHasFocus = true; });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showGroups) _groupTileFocusNodes[key]?.requestFocus();
      });
    } else {
      // Cancel/back closes only this dialog and restores focus to its origin tile.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showGroups) _groupTileFocusNodes[key]?.requestFocus();
      });
    }
  }

  Future<void> _toggleShowAllGroup() async {
    final next = !_showAllGroup;
    setState(() => _showAllGroup = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_showAllGroupPreferenceKey, next);
  }

  Future<void> _loadVodPalette() async {
    final palette = await vision_theme.loadVisionIptvMenuColors();
    if (mounted) setState(() => _vodPalette = palette);
  }

  @override
  void dispose() {
    _detailsDebounce?.cancel();
    _posterPrecacheDebounce?.cancel();
    _stopGroupRepeat();
    _catalogScrollController.dispose();
    _groupsScrollController.dispose();
    _searchFocusNode.dispose();
    _sortFocusNode.removeListener(_onSortFocusChanged);
    _sortFocusNode.dispose();
    _groupPanelFocusNode.dispose();
    for (final node in _groupTileFocusNodes.values) { node.dispose(); }
    _groupTileFocusNodes.clear();
    _selectedGroupNotifier.dispose();
    for (final node in _posterFocusNodes.values) { if (!identical(node, _firstPosterFocus)) node.dispose(); }
    _firstPosterFocus.dispose();
    super.dispose();
  }

  Future<Directory> _getPosterCacheDirectory() => _posterCacheDirectoryFuture ??=
      getApplicationSupportDirectory().then((root) {
        final directory = Directory(p.join(root.path, 'iptv_vod_posters'));
        return directory.create(recursive: true).then((_) => directory);
      });

  Future<void> _precacheGroupPoster(String url) async {
    if (_posterLocalFiles.containsKey(url)) return;
    final pending = _posterPrecacheInFlight[url];
    if (pending != null) {
      await pending;
      return;
    }
    final future = () async {
      final directory = await _getPosterCacheDirectory();
      final key = sha256.convert(utf8.encode(url)).toString();
      final file = File(p.join(directory.path, '$key.img'));
      if (!await file.exists() || await file.length() == 0) {
        final response = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
        if (response.statusCode < 200 || response.statusCode >= 300 || response.bodyBytes.isEmpty) {
          throw HttpException('HTTP ${response.statusCode} al descargar póster');
        }
        final temporary = File('${file.path}.part');
        await temporary.writeAsBytes(response.bodyBytes, flush: true);
        await temporary.rename(file.path);
      }
      if (!mounted) return;
      // Register the durable file without rebuilding the whole VOD screen
      // for every individual poster download. The group loader publishes
      // the completed set in one UI update.
      _posterLocalFiles[url] = file;
    }();
    _posterPrecacheInFlight[url] = future;
    try {
      await future;
    } catch (_) {
      // Failed downloads remain retryable; the image widget keeps its fallback.
    } finally {
      if (identical(_posterPrecacheInFlight[url], future)) {
        _posterPrecacheInFlight.remove(url);
      }
    }
  }

  void _onSortFocusChanged() {
    if (!mounted) return;
    setState(() => _sortHasFocus = _sortFocusNode.hasFocus);
  }

  /// Warm both visible poster rows together. Downloads share the per-URL
  /// in-flight map, so revisiting a group reuses its durable files and rapid
  /// group navigation cannot start duplicate requests for the same artwork.
  void _scheduleGroupPosterPrecache(String groupKey) {
    _posterPrecacheDebounce?.cancel();
    _posterPrecacheDebounce = Timer(const Duration(milliseconds: 90), () async {
      if (!mounted || !_showGroups || _selectedGroup != groupKey) return;
      final urls = _itemsForGroup(groupKey)
          .take(14)
          .map((item) => item.posterUrl?.trim() ?? '')
          .where((url) => url.isNotEmpty)
          .toSet()
          .toList(growable: false);
      await Future.wait(urls.map(_precacheGroupPoster));
      if (!mounted || !_showGroups || _selectedGroup != groupKey) return;
      // One rebuild after the complete first-two-row cache is ready, rather
      // than one expensive full-screen rebuild for every downloaded image.
      setState(() {});
    });
  }

  void _scheduleDetails(IptvVodItem item) {
    if (item.sourceType != IptvVodSourceType.xtream ||
        _detailsCache.containsKey(item.stableKey) ||
        _detailsRequested.contains(item.stableKey)) return;
    _detailsDebounce?.cancel();
    _detailsDebounce = Timer(const Duration(milliseconds: 320), () async {
      if (!mounted || _focusedItem?.stableKey != item.stableKey) return;
      _detailsRequested.add(item.stableKey);
      final enriched = await _service.loadDetails(item);
      if (!mounted) return;
      _detailsCache[item.stableKey] = enriched;
      if (_focusedItem?.stableKey == item.stableKey) {
        setState(() {
          _focusedItem = enriched;
          if (enriched.backdropUrl?.trim().isNotEmpty == true) {
            _lastValidBackdropItem = enriched;
          }
        });
      }
    });
  }

  void _enterCatalog() {
    setState(() => _showGroups = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _firstPosterFocus.requestFocus();
    });
  }

  int _visibleIndexForKey(String stableKey) {
    final items = _currentVisibleItems;
    return items.indexWhere((item) => item.stableKey == stableKey);
  }

  List<IptvVodItem> _currentVisibleItems = const [];

  void _focusPosterAt(int index) {
    final items = _currentVisibleItems;
    if (items.isEmpty) return;
    final safeIndex = index.clamp(0, items.length - 1);
    _posterNode(items[safeIndex], safeIndex).requestFocus();
  }

  void _focusFirstPosterOfGroup(String groupKey, List<IptvVodItem> allItems) {
    final groupItems = _sortItems(allItems.where((item) =>
      (item.categoryName?.trim().isNotEmpty == true
          ? item.categoryName!.trim()
          : 'Sin categoría') == groupKey).toList());
    if (groupItems.isEmpty) return;
    final firstItem = groupItems.first;
    setState(() {
      _selectedGroup = groupKey;
      _selectedGroupNotifier.value = groupKey;
      _showGroups = false;
      _visibleGridRow = 0;
      _focusedItem = _detailsCache[firstItem.stableKey] ?? firstItem;
      _lastFocusedItemByGroup[groupKey] = firstItem;
      _lastFocusedPosterIndex = 0;
    });
    _scheduleDetails(firstItem);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_catalogScrollController.hasClients) _catalogScrollController.jumpTo(0);
      _posterNode(firstItem, 0).requestFocus();
    });
  }

  void _revealGroups() {
    if (_catalogScrollController.hasClients) {
      _gridRowBeforeGroups = _visibleGridRow;
      _hasGridPositionBeforeGroups = true;
    }
    setState(() => _showGroups = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_catalogScrollController.hasClients && _hasGridPositionBeforeGroups) {
        final position = _catalogScrollController.position;
        final target = (_gridRowBeforeGroups * _gridRowStride)
            .clamp(position.minScrollExtent, position.maxScrollExtent).toDouble();
        _catalogScrollController.jumpTo(target);
        _visibleGridRow = _gridRowBeforeGroups;
      }
      _groupPanelFocusNode.requestFocus();
    });
  }

  // Keep the VOD viewport locked to row boundaries. Only a row change moves
  // the grid; horizontal focus movement never changes the scroll position.
  void _scrollGridToRow(int itemIndex) {
    final row = itemIndex ~/ 7;
    if (row == _visibleGridRow) return;
    _visibleGridRow = row;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_catalogScrollController.hasClients) return;
      final position = _catalogScrollController.position;
      final target = (row * _gridRowStride)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if ((position.pixels - target).abs() > 0.5) {
        _catalogScrollController.jumpTo(target);
      }
    });
  }

  MediaItem _mediaMetadataFor(IptvVodItem item) => MediaItem.plex(
    id: 'iptv:${item.stableKey}',
    kind: MediaKind.movie,
    title: _displayVodName(item.title),
    summary: item.plot,
    year: item.year,
    thumbPath: item.posterUrl,
    artPath: item.backdropUrl,
    backdropPaths: item.backdropUrl == null ? const [] : [item.backdropUrl!],
    durationMs: item.durationSeconds == null ? null : item.durationSeconds! * 1000,
    rating: item.rating,
  );

  Future<void> _openMovieDetails(IptvVodItem item, List<IptvVodItem> browseItems) async {
    final metadata = _mediaMetadataFor(_detailsCache[item.stableKey] ?? item);
    Future<MediaItem> loadIptvMetadata(MediaItem candidate) async {
      final sourceItem = browseItems.where((entry) => 'iptv:${entry.stableKey}' == candidate.id).firstOrNull;
      if (sourceItem == null) return candidate;
      final enriched = _detailsCache[sourceItem.stableKey] ?? await _service.loadDetails(sourceItem);
      _detailsCache[sourceItem.stableKey] = enriched;
      return _mediaMetadataFor(enriched);
    }
    final browseMetadata = browseItems
        .where((entry) => entry.kind == IptvVodKind.movie)
        .map(_mediaMetadataFor)
        .toList();
    await Navigator.of(context).push(
      mediaDetailRoute(
        metadata: metadata,
        isIptv: true,
        // Preserve the selected provider URL through the detail route.
        iptvStreamUrl: item.streamUrl,
        movieBrowseItems: browseMetadata,
        iptvMetadataLoader: loadIptvMetadata,
      ),
    );
    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final index = browseItems.indexWhere((entry) => entry.stableKey == item.stableKey);
        if (index >= 0) _posterNode(browseItems[index], index).requestFocus();
      });
    }
  }

  Future<void> _openSearch() async {
    final controller = TextEditingController(text: _searchQuery);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Buscar en todo el catálogo'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'Título de película o serie',
            prefixIcon: Icon(Icons.search),
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(dialogContext, controller.text), child: const Text('Buscar')),
        ],
      ),
    );
    controller.dispose();
    if (value != null && mounted) {
      setState(() {
        _searchQuery = value.trim();
        _selectedGroup = '__all__';
        _selectedGroupNotifier.value = '__all__';
        _showGroups = false;
      });
    }
  }

  String _displayVodName(String value) => value.replaceFirst(
    RegExp(r'^(?:4K-ES-HDR|4K-ES|ES)\s*-\s*', caseSensitive: false),
    '',
  ).trim();

  List<IptvVodItem> _sortItems(List<IptvVodItem> values) {
    final result = List<IptvVodItem>.of(values);
    switch (_sortMode) {
      case 'name':
        result.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        break;
      case 'rating':
        result.sort((a, b) => (b.rating ?? -1).compareTo(a.rating ?? -1));
        break;
      case 'date':
        result.sort((a, b) => (b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0)));
        break;
    }
    return result;
  }

  PopupMenuItem<String> _sortMenuItem(String value, String label) => PopupMenuItem(
    value: value,
    child: Row(children: [
      Expanded(child: Text(label)),
      if (_sortMode == value) const Icon(Icons.check, size: 18),
    ]),
  );

  Future<void> _refresh() async {
    final next = _service.load(refresh: true);
    setState(() => _catalog = next);
    await next;
  }

  Future<void> _configureGroups() async {
    final groups = await _service.loadGroups();
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    Map<String, Map<String, List<String>>> selected = {};
    try {
      final raw = jsonDecode(prefs.getString(IptvVodCatalogService.selectionKey) ?? '{}') as Map;
      selected = raw.map((key, value) {
        final map = value as Map;
        return MapEntry('$key', {
          'movie': (map['movie'] as List? ?? const []).whereType<String>().toList(),
          'series': (map['series'] as List? ?? const []).whereType<String>().toList(),
        });
      });
    } catch (_) {}

    final draft = <String, Map<String, List<String>>>{
      for (final entry in groups.entries)
        entry.key: {
          'movie': List<String>.from(selected[entry.key]?['movie'] ?? const []),
          'series': List<String>.from(selected[entry.key]?['series'] ?? const []),
        }
    };
    final sources = jsonDecode(prefs.getString('vision_iptv_lists') ?? '[]') as List? ?? [];
    final names = {
      for (final row in sources.whereType<Map>())
        '${row['id']}': '${row['name'] ?? 'Lista IPTV'}'
    };
    final palette = await vision_theme.loadVisionIptvMenuColors();
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _VodGroupSelectionDialog(
        groups: groups,
        sourceNames: names,
        initial: draft,
        palette: palette,
        initialKind: _tab == 0 ? IptvVodKind.movie : IptvVodKind.series,
      ),
    );
    if (saved == true) {
      await _service.saveSelections(draft);
      // The filter is the recovery point for groups hidden from the panel.
      _hiddenGroups.clear();
      await _saveGroupPanelPreferences();
      await _refresh();
    }
  }


  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: null,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const SizedBox.shrink(),
        actions: [
          IconButton(
            focusNode: _searchFocusNode,
            tooltip: 'Buscar en todo el catálogo',
            onPressed: _openSearch,
            icon: const Icon(Icons.search),
          ),
          Focus(
            focusNode: _sortFocusNode,
            child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            decoration: BoxDecoration(
              border: _sortHasFocus ? Border.all(color: Colors.white, width: 2) : null,
              borderRadius: BorderRadius.circular(10),
              boxShadow: _sortHasFocus ? [
                BoxShadow(color: Colors.white.withValues(alpha: 0.35), blurRadius: 12, spreadRadius: 2),
              ] : null,
            ),
            child: PopupMenuButton<String>(
            tooltip: 'Ajustes y orden del catálogo',
            icon: const Icon(Icons.sort),
            initialValue: _sortMode,
            onSelected: (value) {
              if (value == '__toggle_all_group__') {
                _toggleShowAllGroup();
              } else {
                setState(() {
                  _sortMode = value;
                  _sortedGroupItems.clear();
                  _visibleCacheKey = null;
                });
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: '__toggle_all_group__',
                child: Row(children: [
                  Icon(_showAllGroup ? Icons.check_box : Icons.check_box_outline_blank, size: 20),
                  const SizedBox(width: 10),
                  Text('Mostrar Todas las ${_tab == 0 ? 'películas' : 'series'}'),
                ]),
              ),
              const PopupMenuDivider(),
              _sortMenuItem('original', 'Orden de la lista'),
              _sortMenuItem('name', 'Por nombre'),
              _sortMenuItem('rating', 'Por calificación'),
              _sortMenuItem('date', 'Por fecha de incorporación'),
            ],
          )),
          ),
          IconButton(
            tooltip: 'Elegir grupos VOD',
            onPressed: _configureGroups,
            icon: const Icon(Icons.filter_list),
          ),
          IconButton(
            tooltip: 'Actualizar catálogo',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(children: [
        Expanded(child: FutureBuilder<List<IptvVodItem>>(
          future: _catalog,
          builder: (context, snapshot) {
            if (!_showAllGroupPreferenceLoaded ||
                snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('No se pudo cargar el catálogo. Comprueba la conexión y vuelve a intentarlo.\\n\\n${snapshot.error}', textAlign: TextAlign.center),
              ));
            }
            // Each tab is strictly isolated: movies never enter the series view,
            // and series never leak into the movies view.
            _prepareDerivedCatalog(snapshot.data ?? const <IptvVodItem>[]);
            final allItems = _derivedAllItems;
            final groups = _derivedGroups;
            final groupOrder = <String>[if (_showAllGroup) '__all__', ...groups];
            final visibleItems = _visibleItemsForSelection();
            _currentVisibleItems = visibleItems;
            final selectedBase = _focusedItem != null && visibleItems.any((item) => item.stableKey == _focusedItem!.stableKey)
                ? visibleItems.firstWhere((item) => item.stableKey == _focusedItem!.stableKey)
                : visibleItems.firstOrNull;
            final selected = selectedBase == null ? null :
                (_detailsCache[selectedBase.stableKey] ?? _focusedItem ?? selectedBase);
            final backdropSelection = selected == null
                ? null
                : (selected.backdropUrl?.trim().isNotEmpty == true
                    ? selected
                    : (_lastValidBackdropItem?.backdropUrl?.trim().isNotEmpty == true
                        ? _lastValidBackdropItem
                        : selected));
            if (allItems.isEmpty) {
              return Center(child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.filter_list, size: 42),
                  const SizedBox(height: 12),
                  const Text('No hay contenido de este tipo en los grupos seleccionados.'),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _configureGroups,
                    icon: const Icon(Icons.tune),
                    label: const Text('Elegir grupos VOD'),
                  ),
                ]),
              ));
            }
            return Stack(
              fit: StackFit.expand,
              children: [
                if (selected != null) Positioned(
                  left: 0, top: 0, right: 0, bottom: 0,
                  child: _vodSpotlight(
                    selected,
                    backdropItem: backdropSelection!,
                    contentLeft: _showGroups ? 258 : 48,
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  width: _showGroups ? 210 : 0,
                  clipBehavior: Clip.hardEdge,
                  decoration: const BoxDecoration(color: Colors.transparent),
                  child: _showGroups
                    ? Focus(
                        focusNode: _groupPanelFocusNode,
                        onFocusChange: (focused) {
                          if (mounted && _groupPanelHasFocus != focused) {
                            setState(() => _groupPanelHasFocus = focused);
                          }
                          if (focused) _scheduleGroupPosterPrecache(_selectedGroup);
                        },
                        onKeyEvent: (_, event) => _handleGroupPanelKey(groupOrder, event),
                        child: ListView.builder(
                          controller: _groupsScrollController,
                          itemExtent: _groupTileExtent,
                          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + kToolbarHeight + 8, bottom: 12),
                          itemCount: groupOrder.length,
                          itemBuilder: (context, groupIndex) {
                            final groupKey = groupOrder[groupIndex];
                            final groupTitle = groupKey == '__all__'
                                ? 'Todas las ${_tab == 0 ? 'películas' : 'series'}'
                                : _displayVodName(groupKey);
                            final count = groupKey == '__all__'
                                ? allItems.length : (_groupCounts[groupKey] ?? 0);
                            return GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () { _focusGroupAt(groupOrder, groupIndex); _chooseSelectedGroup(groupOrder); },
                              child: FocusableButton(
                                focusNode: _groupTileFocusNodes.putIfAbsent(
                                  groupKey, () => FocusNode(debugLabel: 'VOD grupo $groupKey')),
                                enableLongPress: true,
                                focusScale: 1.0,
                                onPressed: () {
                                  if (_reorderingGroups) {
                                    if (_movingGroup != null) {
                                      // Short OK releases the group at its new position.
                                      setState(() => _movingGroup = null);
                                      unawaited(_saveGroupPanelPreferences());
                                    } else if (groupKey != '__all__') {
                                      // As in the IPTV manager, short OK toggles visibility.
                                      setState(() {
                                        if (!_hiddenGroups.remove(groupKey)) _hiddenGroups.add(groupKey);
                                        _derivedSource = null;
                                      });
                                      unawaited(_saveGroupPanelPreferences());
                                    }
                                  } else {
                                    _focusGroupAt(groupOrder, groupIndex);
                                    _chooseSelectedGroup(groupOrder);
                                  }
                                },
                                onLongPress: groupKey == '__all__'
                                    ? null
                                    : () {
                                        if (_reorderingGroups) {
                                          setState(() {
                                            _selectedGroup = groupKey;
                                            _selectedGroupNotifier.value = groupKey;
                                            _movingGroup = groupKey;
                                          });
                                        } else {
                                          _showVodGroupActions(groupKey, groupTitle);
                                        }
                                      },
                                onFocusChange: (focused) {
                                  if (focused && _reorderingGroups && _movingGroup == null) {
                                    _focusGroupAt(groupOrder, groupIndex);
                                  }
                                },
                                child: ValueListenableBuilder<String>(
                                  valueListenable: _selectedGroupNotifier,
                                  builder: (context, selectedGroup, _) => _vodGroupTile(
                                    groupTitle, groupKey, count,
                                    selected: _reorderingGroups ? _movingGroup == groupKey : selectedGroup == groupKey && _groupPanelHasFocus,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      )
                    : const SizedBox.shrink(),
                ),
                Expanded(
                  child: LayoutBuilder(builder: (context, panelConstraints) {
                    // Reserve a stable hero area, then size the posters so the
                    // viewport always contains one complete row plus exactly
                    // one third of the next row's poster image.
                    final infoAreaHeight = (panelConstraints.maxHeight * 0.37).clamp(165.0, 280.0).toDouble();
                    const headingHeight = 30.0;
                    final availableGridHeight = panelConstraints.maxHeight - infoAreaHeight - headingHeight;
                    final widthByHeight = ((availableGridHeight - 57.0) / 2).clamp(72.0, 180.0).toDouble();
                    final widthByWidth = ((panelConstraints.maxWidth - 40 - 6 * 12) / 7).clamp(72.0, 180.0).toDouble();
                    final posterWidth = widthByWidth < widthByHeight ? widthByWidth : widthByHeight;
                    final posterHeight = posterWidth * 1.5;
                    final gridRowHeight = posterHeight + 45;
                    final gridRowStride = gridRowHeight + 12;
                    const focusClearance = 12.0;
                    final gridViewportHeight = gridRowHeight + 12 + posterHeight / 3 + focusClearance;
                    _gridRowStride = gridRowStride;

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(height: infoAreaHeight),
                        SizedBox(
                          height: headingHeight,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                            child: Row(children: [
                              Expanded(child: Text(
                                _displayVodName(_selectedGroup == '__all__' ? 'Todas las ${_tab == 0 ? 'películas' : 'series'}' : _selectedGroup),
                                maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                              )),
                              const SizedBox(width: 12),
                              Text(
                                selectedBase == null
                                    ? '0 / ${visibleItems.length}'
                                    : '${visibleItems.indexWhere((entry) => entry.stableKey == selectedBase.stableKey) + 1} / ${visibleItems.length}',
                                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ]),
                          ),
                        ),
                        SizedBox(
                          height: gridViewportHeight,
                          child: visibleItems.isEmpty
                            ? Center(child: Text(_searchQuery.isNotEmpty
                                ? 'No hay resultados para esta búsqueda.' : 'Este grupo no contiene títulos.'))
                            : GridView.builder(
                                controller: _catalogScrollController,
                                primary: false,
                                physics: const ClampingScrollPhysics(),
                                cacheExtent: gridRowStride * 2,
                                padding: EdgeInsets.fromLTRB(20, focusClearance, 20, gridViewportHeight),
                                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 7,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 12,
                                  mainAxisExtent: gridRowHeight,
                                ),
                                itemCount: visibleItems.length,
                                itemBuilder: (context, index) {
                                  final item = visibleItems[index];
                                  return Align(
                                    alignment: Alignment.topCenter,
                                    child: SizedBox(
                                      width: posterWidth,
                                      height: posterHeight + 27,
                                      child: Center(
                                        child: SizedBox(
                                          width: posterWidth,
                                          height: posterHeight + 27,
                                          child: FocusableButton(
                                      focusNode: _posterNode(item, index),
                                      autofocus: false,
                                      autoScroll: false,
                                      focusBorderRadius: 8,
                                      focusScale: 1.10,
                                      focusColor: Colors.white,
                                      useFocusGlow: true,
                                       showFocusBorder: false,
                                      enableFocusScale: true,
                                      keepUnfocusedOpacity: true,
                                      onNavigateLeft: index % 7 == 0
                                          ? _revealGroups
                                          : () => _posterNode(visibleItems[index - 1], index - 1).requestFocus(),
                                      onNavigateRight: index % 7 == 6 && index + 1 < visibleItems.length
                                          ? () => _posterNode(visibleItems[index + 1], index + 1).requestFocus()
                                          : null,
                                      // The remote's Back key returns to this poster's selected group.
                                      onBack: _revealGroups,
                                      onNavigateUp: index >= 7
                                          ? () => _posterNode(visibleItems[index - 7], index - 7).requestFocus()
                                          : (_selectedGroup == groupOrder.firstOrNull
                                              ? () => _sortFocusNode.requestFocus()
                                              : () => _focusPosterInAdjacentGroup(groups, allItems, next: false, column: index % 7)),
                                      onNavigateDown: index + 7 < visibleItems.length
                                          ? () => _posterNode(visibleItems[index + 7], index + 7).requestFocus()
                                          : (_selectedGroup != '__all__' && groups.length > 1
                                              ? () => _focusPosterInAdjacentGroup(groups, allItems, next: true, column: index % 7)
                                              : null),
                                      onFocusChange: (focused) {
                                        if (focused && mounted) {
                                          _focusedPosterKey = item.stableKey;
                                          if (_focusedItem?.stableKey != item.stableKey) {
                                            final focusedItem = _detailsCache[item.stableKey] ?? item;
                                            setState(() {
                                              _focusedItem = focusedItem;
                                              if (focusedItem.backdropUrl?.trim().isNotEmpty == true) {
                                                _lastValidBackdropItem = focusedItem;
                                              }
                                            });
                                          }
                                          _lastFocusedItemByGroup[_selectedGroup] = item;
                                          _lastFocusedPosterIndex = index;
                                          _scrollGridToRow(index);
                                          _scheduleDetails(item);
                                        } else if (!focused && _focusedPosterKey == item.stableKey && mounted) {
                                          setState(() => _focusedPosterKey = null);
                                        }
                                      },
                                      onPressed: () {
                                        if (item.kind == IptvVodKind.movie) {
                                          _openMovieDetails(_detailsCache[item.stableKey] ?? item, visibleItems);
                                        }
                                      },
                                      child: Container(
                                        width: posterWidth,
                                        height: posterHeight + 27,
                                        decoration: BoxDecoration(
                                          color: _focusedPosterKey == item.stableKey
                                              ? Colors.white
                                              : const Color(0xFF555555),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        clipBehavior: Clip.antiAlias,
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            SizedBox(
                                              width: posterWidth,
                                              height: posterHeight,
                                              child: ClipRRect(
                                                // Poster artwork always stays opaque and square along its bottom edge.
                                                borderRadius: const BorderRadius.vertical(top: Radius.circular(7)),
                                                child: item.posterUrl == null
                                                    ? Container(
                                                        color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                                        child: const Center(child: Icon(Icons.movie, size: 34)),
                                                      )
                                                    : (_posterLocalFiles[item.posterUrl!] != null
                                                        ? Image.file(
                                                            _posterLocalFiles[item.posterUrl!]!,
                                                            fit: BoxFit.cover,
                                                            width: double.infinity,
                                                            height: double.infinity,
                                                            errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image)),
                                                          )
                                                        : CachedNetworkImage(
                                                            imageUrl: item.posterUrl!,
                                                            fit: BoxFit.cover,
                                                            width: double.infinity,
                                                            height: double.infinity,
                                                            placeholder: (_, __) => Container(
                                                              color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                                              child: const Center(child: Icon(Icons.movie, size: 34)),
                                                            ),
                                                            errorWidget: (_, __, ___) => Container(
                                                              color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                                              child: const Center(child: Icon(Icons.broken_image)),
                                                            ),
                                                          )),
                                              ),
                                            ),
                                            SizedBox(
                                              width: posterWidth,
                                              height: 27,
                                              child: _VodPosterTitle(
                                                title: _displayVodName(item.title),
                                                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                                  fontSize: 11.5,
                                                  color: _focusedPosterKey == item.stableKey
                                                      ? Colors.black
                                                      : Colors.white,
                                                  fontWeight: _focusedPosterKey == item.stableKey
                                                      ? FontWeight.w600
                                                      : FontWeight.w500,
                                                ),
                                                focused: _focusedPosterKey == item.stableKey,
                                              ),
                                            ),
                                          ],
                                        ),
                                          ),
                                        ),
                                      ),
                                    ),
                                       ),
                                     );
                                },
                              ),
                        ),
                      ],
                    );
                  }),
                ),
                  ],
                ),
              ],
            );
          },
        )),
      ]),
    );
  }

  Widget _vodGroupTile(String title, String key, int count, {required bool selected}) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: selected ? (_vodPalette?.focus ?? Theme.of(context).colorScheme.secondaryContainer) : (_vodPalette?.button.withValues(alpha: .72) ?? Colors.black.withValues(alpha: .42)),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: selected
          ? (_vodPalette?.accent ?? Theme.of(context).colorScheme.primary).withValues(alpha: .8) : Colors.transparent),
      ),
      child: Row(children: [
        Expanded(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: selected ? (_vodPalette?.focusedText ?? Theme.of(context).colorScheme.onSecondaryContainer) : (_vodPalette?.text ?? Theme.of(context).colorScheme.onSurface),
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500))),
      ]),
    );
  }

  Widget _vodSpotlight(IptvVodItem item, {required IptvVodItem backdropItem, double contentLeft = 48}) {
    return LayoutBuilder(builder: (context, constraints) {
      final panelWidth = constraints.maxWidth - (contentLeft - 48);
      final textRightInset = panelWidth * 0.40;
    final metadata = MediaItem.plex(
      id: 'iptv-spotlight-backdrop:${backdropItem.stableKey}',
      kind: backdropItem.kind == IptvVodKind.series ? MediaKind.show : MediaKind.movie,
      title: _displayVodName(backdropItem.title),
      summary: backdropItem.plot,
      year: backdropItem.year,
      // Keep the previous valid fanart until the next IPTV backdrop exists.
      thumbPath: null,
      artPath: backdropItem.backdropUrl,
      backdropPaths: backdropItem.backdropUrl == null ? const [] : [backdropItem.backdropUrl!],
      durationMs: backdropItem.durationSeconds == null ? null : backdropItem.durationSeconds! * 1000,
      rating: backdropItem.rating,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        TvSpotlightBackground(
          item: metadata,
          client: null,
          contentBottom: 0,
          showInfo: false,
          allowNetwork: true,
          allowTrailerPreview: false,
          detailTrailerArtworkLayout: true,
        ),
        Positioned(
          left: contentLeft,
          top: 24,
          right: textRightInset,
          height: ((constraints.maxHeight * 0.37).clamp(165.0, 280.0).toDouble() - 24)
              .clamp(0.0, constraints.maxHeight).toDouble(),
          child: ClipRect(
            child: Align(
              alignment: Alignment.topLeft,
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_displayVodName(item.title), maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold, color: Colors.white,
                    shadows: const [Shadow(color: Colors.black87, blurRadius: 12)],
                  )),
                const SizedBox(height: 8),
                Text([
                  if (item.year != null) '${item.year}',
                  if (item.durationSeconds != null && item.durationSeconds! > 0) '${item.durationSeconds! ~/ 60} min',
                  if (item.rating != null) '★ ${item.rating!.toStringAsFixed(1)}',
                ].join('  ·  '), style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white)),
                if (item.plot?.trim().isNotEmpty == true) ...[
                  const SizedBox(height: 10),
                  Text(item.plot!, maxLines: 3, overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Colors.white.withValues(alpha: .94), height: 1.35,
                      shadows: const [Shadow(color: Colors.black87, blurRadius: 8)],
                    )),
                ],
              ],
            ),
          ),
          ),
        ),
      ],
    );
    });
  }

}

class _MainTabButton extends StatelessWidget {
  const _MainTabButton({required this.label, required this.selected, required this.icon, required this.onPressed});
  final String label;
  final bool selected;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Expanded(child: FocusableButton(
      onPressed: onPressed,
      useBackgroundFocus: true,
      child: FilledButton.tonalIcon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: selected ? colors.primaryContainer : colors.surfaceContainerHighest,
          foregroundColor: selected ? colors.onPrimaryContainer : colors.onSurface,
          minimumSize: const Size.fromHeight(48),
        ),
        icon: Icon(icon),
        label: Text(label),
      ),
    ));
  }
}

class _VodGroupSelectionDialog extends StatefulWidget {
  const _VodGroupSelectionDialog({
    required this.groups,
    required this.sourceNames,
    required this.initial,
    required this.palette,
    required this.initialKind,
  });
  final Map<String, Map<String, List<String>>> groups;
  final Map<String, String> sourceNames;
  final Map<String, Map<String, List<String>>> initial;
  final vision_theme.VisionIptvMenuColors palette;
  final IptvVodKind initialKind;

  @override
  State<_VodGroupSelectionDialog> createState() => _VodGroupSelectionDialogState();
}

class _VodGroupSelectionDialogState extends State<_VodGroupSelectionDialog> {
  late IptvVodKind _kind = widget.initialKind;
  final FocusNode _cancelFocus = FocusNode(debugLabel: 'VOD cancelar');
  final FocusNode _saveFocus = FocusNode(debugLabel: 'VOD guardar');

  @override
  void dispose() {
    _cancelFocus.dispose();
    _saveFocus.dispose();
    super.dispose();
  }

  String get _key => _kind == IptvVodKind.movie ? 'movie' : 'series';

  List<String> _selection(String sourceId) => widget.initial[sourceId]?[_key] ?? <String>[];

  void _setAll(String sourceId, List<String> groups, bool enabled) {
    setState(() => widget.initial[sourceId]![_key] = enabled ? List<String>.from(groups) : <String>[]);
  }

  void _toggle(String sourceId, String group) {
    setState(() {
      final selected = widget.initial[sourceId]![_key]!;
      if (!selected.remove(group)) selected.add(group);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final total = widget.groups.values.fold<int>(0, (sum, value) => sum + (value[_key]?.length ?? 0));
    final selectedCount = widget.groups.entries.fold<int>(0, (sum, entry) =>
      sum + _selection(entry.key).where((group) => (entry.value[_key] ?? const []).contains(group)).length);

    Widget action(String label, VoidCallback onPressed, {
      bool primary = false,
      bool autofocus = false,
      FocusNode? focusNode,
      VoidCallback? onNavigateLeft,
      VoidCallback? onNavigateRight,
    }) {
      final foreground = primary ? p.focusedText : p.text;
      return FocusableButton(
        onPressed: onPressed,
        autofocus: autofocus,
        focusNode: focusNode,
        onNavigateLeft: onNavigateLeft,
        onNavigateRight: onNavigateRight,
        useBackgroundFocus: true,
        child: primary
          ? FilledButton(onPressed: onPressed, style: FilledButton.styleFrom(
              backgroundColor: p.focus, foregroundColor: p.focusedText,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 13),
            ), child: Text(label))
          : TextButton(onPressed: onPressed, style: TextButton.styleFrom(
              foregroundColor: foreground,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            ), child: Text(label)),
      );
    }

    return Dialog(
      backgroundColor: p.panel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: SizedBox(
        width: 700,
        height: (MediaQuery.sizeOf(context).height * .82).clamp(360.0, 680.0),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Grupos de VOD', style: TextStyle(color: p.text, fontSize: 22, fontWeight: FontWeight.bold)),
            const SizedBox(height: 5),
            Text('Selecciona qué categorías quieres incluir en el catálogo.',
              style: TextStyle(color: p.secondary, fontSize: 13)),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: _kindButton('Películas', IptvVodKind.movie, Icons.movie, p)),
              const SizedBox(width: 10),
              Expanded(child: _kindButton('Series', IptvVodKind.series, Icons.tv, p)),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: Text('$selectedCount de $total grupos seleccionados',
                style: TextStyle(color: p.secondary, fontSize: 13))),
              action('Seleccionar todos', () {
                for (final entry in widget.groups.entries) {
                  _setAll(entry.key, entry.value[_key] ?? const [], true);
                }
              }),
              action('Ninguno', () {
                for (final entry in widget.groups.entries) {
                  _setAll(entry.key, entry.value[_key] ?? const [], false);
                }
              }),
            ]),
            Divider(color: p.secondary.withValues(alpha: .35), height: 14),
            Expanded(child: total == 0
              ? Center(child: Text('No se han encontrado grupos para este tipo de contenido.',
                  style: TextStyle(color: p.secondary)))
              : ListView(
                  children: [
                    for (final entry in widget.groups.entries)
                      if ((entry.value[_key] ?? const <String>[]).isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 10, bottom: 5),
                          child: Text(widget.sourceNames[entry.key] ?? 'Lista IPTV',
                            style: TextStyle(color: p.accent, fontSize: 15, fontWeight: FontWeight.bold)),
                        ),
                        for (final group in entry.value[_key]!)
                          _groupRow(entry.key, group, p,
                            onNavigateRight: () => _cancelFocus.requestFocus()),
                      ],
                  ],
                ),
            ),
            Divider(color: p.secondary.withValues(alpha: .35), height: 16),
            // This action bar is deliberately outside the scrolling group list.
            // Save and Cancel stay visible regardless of catalogue size.
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              action('Cancelar', () => Navigator.pop(context, false),
                focusNode: _cancelFocus,
                onNavigateRight: () => _saveFocus.requestFocus()),
              const SizedBox(width: 12),
              action('Guardar selección', () => Navigator.pop(context, true),
                primary: true, autofocus: true, focusNode: _saveFocus,
                onNavigateLeft: () => _cancelFocus.requestFocus()),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _kindButton(String label, IptvVodKind kind, IconData icon, vision_theme.VisionIptvMenuColors p) {
    final selected = _kind == kind;
    return FocusableButton(
      onPressed: () => setState(() => _kind = kind),
      useBackgroundFocus: true,
      child: FilledButton.tonalIcon(
        onPressed: () => setState(() => _kind = kind),
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(46),
          backgroundColor: selected ? p.focus : p.button,
          foregroundColor: selected ? p.focusedText : p.text,
        ),
        icon: Icon(icon),
        label: Text(label),
      ),
    );
  }

  Widget _groupRow(String sourceId, String group, vision_theme.VisionIptvMenuColors p,
      {VoidCallback? onNavigateRight}) {
    final checked = _selection(sourceId).contains(group);
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: FocusableButton(
        onPressed: () => _toggle(sourceId, group),
        useBackgroundFocus: true,
        onNavigateRight: onNavigateRight,
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: p.button,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(children: [
            Icon(checked ? Icons.check_box : Icons.check_box_outline_blank,
              color: checked ? p.accent : p.secondary, size: 22),
            const SizedBox(width: 12),
            Expanded(child: Text(group, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.text, fontSize: 14))),
          ]),
        ),
      ),
    );
  }
}


/// One-line VOD title that makes a single horizontal pass while its poster
/// card owns focus. It never loops and resets when focus leaves the card.
class _VodPosterTitle extends StatefulWidget {
  const _VodPosterTitle({required this.title, required this.style, required this.focused});
  final String title;
  final TextStyle? style;
  final bool focused;

  @override
  State<_VodPosterTitle> createState() => _VodPosterTitleState();
}

class _VodPosterTitleState extends State<_VodPosterTitle> {
  final ScrollController _controller = ScrollController();
  bool _passStarted = false;
  int _passGeneration = 0;

  @override
  void didUpdateWidget(covariant _VodPosterTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.focused) {
      _passGeneration++;
      _passStarted = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller.hasClients) _controller.jumpTo(0);
      });
    } else if (!oldWidget.focused) {
      _startPass();
    }
  }

  void _startPass() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !widget.focused || !_controller.hasClients || _passStarted) return;
      _passStarted = true;
      final generation = ++_passGeneration;
      final max = _controller.position.maxScrollExtent;
      if (max <= 1) {
        _passStarted = false;
        return;
      }
      final duration = Duration(milliseconds: (max * 35).round().clamp(900, 4200).toInt());

      // Keep marqueeing while this poster remains focused. Each pass moves
      // left to the end, pauses, returns to the start, then waits before
      // beginning the next pass.
      while (mounted && widget.focused && generation == _passGeneration) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (!mounted || !widget.focused || generation != _passGeneration || !_controller.hasClients) break;
        await _controller.animateTo(max, duration: duration, curve: Curves.linear);
        if (!mounted || !widget.focused || generation != _passGeneration || !_controller.hasClients) break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (!mounted || !widget.focused || generation != _passGeneration || !_controller.hasClients) break;
        await _controller.animateTo(0, duration: duration, curve: Curves.linear);
        if (!mounted || !widget.focused || generation != _passGeneration || !_controller.hasClients) break;
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
      if (generation == _passGeneration) _passStarted = false;
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.focused) _startPass();

    // Position the alphabetic baseline from the actual font metrics so the
    // visible line box is vertically centered in the 27px title strip.
    final textPainter = TextPainter(
      text: TextSpan(text: widget.title, style: widget.style),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final lineMetrics = textPainter.computeLineMetrics();
    final line = lineMetrics.isEmpty ? null : lineMetrics.first;
    final baseline = line == null
        ? 13.5
        : 13.5 + (line.ascent - line.descent) / 2;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: SizedBox(
        height: 27,
        child: ClipRect(
          child: SingleChildScrollView(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Baseline(
                baseline: baseline,
                baselineType: TextBaseline.alphabetic,
                child: Transform.translate(
                  offset: const Offset(0, -5),
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    softWrap: false,
                    style: widget.style,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
