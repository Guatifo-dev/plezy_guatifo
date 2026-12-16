import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../focus/focusable_button.dart';
import '../models/iptv_vod_item.dart';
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
  late Future<List<IptvVodItem>> _catalog = _service.load();
  late int _tab = widget.initialTab.clamp(0, 1).toInt();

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
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('IPTV · Películas y series'),
        actions: [
          FocusableButton(
            onPressed: _configureGroups,
            child: IconButton(
              tooltip: 'Elegir grupos VOD',
              onPressed: _configureGroups,
              icon: const Icon(Icons.filter_list),
            ),
          ),
          FocusableButton(
            onPressed: _refresh,
            child: IconButton(
              tooltip: 'Actualizar catálogo',
              onPressed: _refresh,
              icon: const Icon(Icons.refresh),
            ),
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(children: [
            _MainTabButton(label: 'Películas', selected: _tab == 0, icon: Icons.movie,
              onPressed: () => setState(() => _tab = 0)),
            const SizedBox(width: 10),
            _MainTabButton(label: 'Series', selected: _tab == 1, icon: Icons.tv,
              onPressed: () => setState(() => _tab = 1)),
          ]),
        ),
        Expanded(child: FutureBuilder<List<IptvVodItem>>(
          future: _catalog,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('No se pudo cargar el catálogo. Comprueba la conexión y vuelve a intentarlo.\n\n${snapshot.error}', textAlign: TextAlign.center),
              ));
            }
            final kind = _tab == 0 ? IptvVodKind.movie : IptvVodKind.series;
            final items = (snapshot.data ?? const <IptvVodItem>[])
              .where((item) => item.kind == kind)
              .toList();
            if (items.isEmpty) {
              return Center(child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.filter_list, size: 42),
                  const SizedBox(height: 12),
                  const Text('No hay contenido de los grupos seleccionados.'),
                  const SizedBox(height: 8),
                  FocusableButton(
                    autofocus: true,
                    onPressed: _configureGroups,
                    child: FilledButton.icon(
                      onPressed: _configureGroups,
                      icon: const Icon(Icons.tune),
                      label: const Text('Elegir grupos VOD'),
                    ),
                  ),
                ]),
              ));
            }
            return GridView.builder(
              padding: const EdgeInsets.all(20),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 190, childAspectRatio: .62,
                crossAxisSpacing: 14, mainAxisSpacing: 18,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return FocusableButton(
                  onPressed: () {},
                  useBackgroundFocus: true,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: item.posterUrl == null
                      ? Container(
                          color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          child: const Center(child: Icon(Icons.movie, size: 42)),
                        )
                      : Image.network(
                          item.posterUrl!, fit: BoxFit.cover, width: double.infinity,
                          errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image)),
                        ),
                  )),
                  const SizedBox(height: 7),
                  Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall),
                  if (item.year != null)
                    Text('${item.year}', style: Theme.of(context).textTheme.bodySmall),
                ]),
                );
              },
            );
          },
        )),
      ]),
    );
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
