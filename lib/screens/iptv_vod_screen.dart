import 'package:flutter/material.dart';

import '../models/iptv_vod_item.dart';
import '../services/iptv_vod_catalog_service.dart';

class IptvVodScreen extends StatefulWidget {
  const IptvVodScreen({super.key});
  @override
  State<IptvVodScreen> createState() => _IptvVodScreenState();
}

class _IptvVodScreenState extends State<IptvVodScreen> {
  final _service = IptvVodCatalogService();
  late Future<List<IptvVodItem>> _catalog = _service.load();
  int _tab = 0;
  String _query = '';

  Future<void> _refresh() async {
    final next = _service.load(refresh: true);
    setState(() => _catalog = next);
    await next;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('IPTV · Películas y series'),
        actions: [IconButton(
          tooltip: 'Actualizar catálogo',
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
        )],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(children: [
            Expanded(child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('Películas'), icon: Icon(Icons.movie)),
                ButtonSegment(value: 1, label: Text('Series'), icon: Icon(Icons.tv)),
              ],
              selected: {_tab},
              onSelectionChanged: (value) => setState(() => _tab = value.first),
            )),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search), hintText: 'Buscar en el catálogo',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
          ),
        ),
        Expanded(child: FutureBuilder<List<IptvVodItem>>(
          future: _catalog,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) return Center(child: Text('No se pudo cargar el catálogo: ${snapshot.error}'));
            final kind = _tab == 0 ? IptvVodKind.movie : IptvVodKind.series;
            final items = (snapshot.data ?? const <IptvVodItem>[])
                .where((item) => item.kind == kind &&
                    item.title.toLowerCase().contains(_query)).toList();
            if (items.isEmpty) return Center(child: Text(
              _query.isEmpty
                ? 'No hay ${_tab == 0 ? 'películas' : 'series'} IPTV en las fuentes activas.'
                : 'No hay resultados para «$_query».'));
            return GridView.builder(
              padding: const EdgeInsets.all(20),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 190, childAspectRatio: .62,
                crossAxisSpacing: 14, mainAxisSpacing: 18),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: item.posterUrl == null
                      ? Container(color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          child: const Center(child: Icon(Icons.movie, size: 42)))
                      : Image.network(item.posterUrl!, fit: BoxFit.cover,
                          width: double.infinity,
                          errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image))),
                  )),
                  const SizedBox(height: 7),
                  Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall),
                  if (item.year != null) Text('${item.year}',
                    style: Theme.of(context).textTheme.bodySmall),
                ]);
              },
            );
          },
        )),
      ]),
    );
  }
}
