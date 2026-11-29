import 'dart:async';
import 'package:flutter/material.dart';
import '../../services/vision_apps.dart';
import '../../widgets/focusable_list_tile.dart';

class VisionAppsSettingsScreen extends StatefulWidget {
  const VisionAppsSettingsScreen({super.key});
  @override
  State<VisionAppsSettingsScreen> createState() => _VisionAppsSettingsState();
}
class _VisionAppsSettingsState extends State<VisionAppsSettingsScreen> {
  bool loading = true;
  String? error;
  @override
  void initState() { super.initState(); unawaited(_refresh()); }
  Future<void> _refresh() async {
    setState(() { loading = true; error = null; });
    try { await VisionApps.load(refresh: true); }
    catch (_) { error = 'No se pudieron consultar las aplicaciones'; }
    if (mounted) setState(() => loading = false);
  }
  Future<void> _change(VoidCallback change) async {
    setState(change);
    await VisionApps.save();
  }
  Future<void> _move(String id, int delta) async {
    final index = VisionApps.selected.indexOf(id);
    final next = index + delta;
    if (index < 0 || next < 0 || next >= VisionApps.selected.length) return;
    await _change(() { VisionApps.selected.removeAt(index); VisionApps.selected.insert(next, id); });
  }
  Future<void> _options(VisionApp app) async {
    final action = await showDialog<int>(context: context, builder: (context) => SimpleDialog(
      title: Text(app.name), children: [
        FocusableListTile(autofocus: true, title: const Text('Subir posición'), onTap: () => Navigator.pop(context, -1)),
        FocusableListTile(title: const Text('Bajar posición'), onTap: () => Navigator.pop(context, 1)),
        FocusableListTile(title: const Text('Quitar de Mis aplicaciones'), onTap: () => Navigator.pop(context, 0)),
      ]));
    if (!mounted || action == null) return;
    if (action == 0) await _change(() => VisionApps.selected.remove(app.package));
    else await _move(app.package, action);
  }
  @override
  Widget build(BuildContext context) {
    final chosen = [for (final id in VisionApps.selected) for (final app in VisionApps.installed) if (app.package == id) app];
    final other = VisionApps.installed.where((app) => !VisionApps.selected.contains(app.package));
    return Scaffold(appBar: AppBar(title: const Text('Mis aplicaciones')), body: ListView(padding: const EdgeInsets.all(16), children: [
      FocusableListTile(autofocus: true, title: const Text('Mostrar fila en Discover'),
        trailing: Icon(VisionApps.enabled ? Icons.check_box : Icons.check_box_outline_blank),
        onTap: loading ? null : () => _change(() => VisionApps.enabled = !VisionApps.enabled)),
      FocusableListTile(title: const Text('Posición de la fila'), subtitle: Text(VisionApps.first ? 'Al principio' : 'Al final'),
        onTap: loading ? null : () => _change(() => VisionApps.first = !VisionApps.first)),
      FocusableListTile(title: const Text('Actualizar aplicaciones instaladas'), leading: const Icon(Icons.refresh), onTap: loading ? null : _refresh),
      if (loading) const Center(child: CircularProgressIndicator()),
      if (error != null) Text(error!),
      if (!loading) ...[
        const Padding(padding: EdgeInsets.all(12), child: Text('Seleccionadas · OK para quitar, OK prolongado para ordenar')),
        for (final app in chosen) _tile(app, true),
        const Padding(padding: EdgeInsets.all(12), child: Text('Aplicaciones instaladas · OK para añadir')),
        for (final app in other) _tile(app, false),
      ],
    ]));
  }
  Widget _tile(VisionApp app, bool selected) => FocusableListTile(key: ValueKey(app.package),
    leading: SizedBox(width: 72, child: app.art == null ? const Icon(Icons.apps) : Image.memory(app.art!, fit: BoxFit.contain)),
    title: Text(app.name), trailing: Icon(selected ? Icons.check_box : Icons.check_box_outline_blank),
    onTap: () => _change(() { if (selected) { VisionApps.selected.remove(app.package); } else { VisionApps.selected.add(app.package); } }),
    onLongPress: selected ? () => _options(app) : null);
}
