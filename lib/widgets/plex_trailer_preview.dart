import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../media/media_backend.dart';
import '../media/media_item.dart';
import '../media/media_item_types.dart';
import '../media/media_server_client.dart';
import '../media/primary_trailer.dart';
import '../services/settings_service.dart';
import 'settings_builder.dart';
import 'series_ambience.dart';

/// A single logical trailer session shared by the Discover and detail routes.
/// Multiple corner surfaces may attach to it, but extras lookup, the 3-second
/// settle delay and URL resolution happen only once for each selected title.
class PlexTrailerPreview extends StatefulWidget {
  const PlexTrailerPreview({super.key, required this.item, required this.client, this.preserveAspectRatio = false});

  final MediaItem item;
  final MediaServerClient client;
  final bool preserveAspectRatio;

  /// Stops and releases the shared preview before normal playback takes over.
  static void repeatAfterMusic()=>_TrailerPreviewSession.repeatAfterMusic();
  static Future<void> stop() async {
    await _TrailerPreviewSession.stop();
  }

  /// True once the currently attached native surface has rendered a frame.
  /// During route handoff the artwork is covered until this becomes true.
  static ValueListenable<bool> get surfaceReady => _TrailerPreviewSession.surfaceReady;

  /// Non-null only while a trailer has a resolved playback URL.
  static ValueListenable<String?> get activeTrailerUrl => _TrailerPreviewSession.url;

  /// False after the native player reaches the end of this trailer.
  static ValueListenable<bool> get trailerFinished => _TrailerPreviewSession.finished;

  /// The URL belongs to this title, not to another item selected in Discover.
  static bool isActiveFor(MediaItem? item) =>
      item != null && _TrailerPreviewSession.isActiveFor(item);

  /// Marks a route handoff before its new Android surface is attached.
  static void prepareForRoute(Object? routeToken) {
    _TrailerPreviewSession.initialize();
    _TrailerPreviewSession.prepareForRoute(routeToken);
  }

  @override
  State<PlexTrailerPreview> createState() => _PlexTrailerPreviewState();
}

class _PlexTrailerPreviewState extends State<PlexTrailerPreview> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _TrailerPreviewSession.initialize();
    _TrailerPreviewSession.attachWidget();
    _TrailerPreviewSession.ensure(widget.item, widget.client);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A new visible route gets its own full wait, but only while the
    // shared trailer has not started. An active trailer keeps playing.
    _TrailerPreviewSession.enterRoute(
      ModalRoute.of(context),
      widget.item,
      widget.client,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      // A preview is never allowed to keep playing after Plezy leaves the
      // foreground or the activity is being torn down.
      unawaited(PlexTrailerPreview.stop());
    } else if (state == AppLifecycleState.resumed) {
      // Recreate the preview lazily after returning to the app.
      _TrailerPreviewSession.ensure(widget.item, widget.client);
    }
  }

  @override
  void didUpdateWidget(covariant PlexTrailerPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.globalKey != widget.item.globalKey ||
        !identical(oldWidget.client, widget.client)) {
      _TrailerPreviewSession.ensure(widget.item, widget.client);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _TrailerPreviewSession.detachWidget();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: _TrailerPreviewSession.url,
      builder: (context, trailerUrl, _) {
        if (trailerUrl == null) return const SizedBox.shrink();
        return SettingValueBuilder<bool>(
          pref: SettingsService.plexTrailerPreviewAudio,
          builder: (context, audioEnabled, _) => AndroidView(
            key: ValueKey('$trailerUrl-$audioEnabled'),
            viewType: 'com.guatifo.plezy/trailer_preview',
            creationParams: <String, Object>{
              'url': trailerUrl,
              'audioEnabled': audioEnabled,
              'preserveAspectRatio': widget.preserveAspectRatio,
            },
            creationParamsCodec: const StandardMessageCodec(),
            hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          ),
        );
      },
    );
  }
}

abstract final class _TrailerPreviewSession {
  static Duration get _settleDelay => Duration(seconds: switch (SettingsService.instance.read(SettingsService.plexTrailerPreviewDelay)) {
    TrailerPreviewDelay.s1 => 1,
    TrailerPreviewDelay.s2 => 2,
    TrailerPreviewDelay.s3 => 3,
    TrailerPreviewDelay.s4 => 4,
    TrailerPreviewDelay.s5 => 5,
    TrailerPreviewDelay.s7 => 7,
    TrailerPreviewDelay.s10 => 10,
    TrailerPreviewDelay.s15 => 15,
  });
  static const _controlChannel = MethodChannel('com.guatifo.plezy/trailer_preview_control');
  static final ValueNotifier<String?> url = ValueNotifier<String?>(null);
  static final ValueNotifier<bool> surfaceReady = ValueNotifier<bool>(true);
  static final ValueNotifier<bool> finished = ValueNotifier<bool>(false);
  static bool _channelHandlerInstalled = false;
  static Object? _lastPreparedRoute;
  static Object? _lastPendingRoute;
  static Timer? _timer;
  static Stopwatch? _selectionClock;
  static Timer? _orphanStopTimer;
  // Allow the detail route to finish popping and Discover to reattach its
  // Android view without retiring the shared playback position.
  static const Duration _routeHandoffGrace = Duration(seconds: 3);
  static int _attachedWidgets = 0;

  static void attachWidget() {
    _orphanStopTimer?.cancel();
    _orphanStopTimer = null;
    _attachedWidgets++;
  }

  static void detachWidget() {
    if (_attachedWidgets > 0) _attachedWidgets--;
    if (_attachedWidgets != 0) return;

    // Route handoffs can briefly dispose the old PlatformView before the new
    // route mounts its replacement. Wait one short handoff window; if no
    // spotlight has claimed the session again, stop native playback entirely.
    _orphanStopTimer?.cancel();
    _orphanStopTimer = Timer(_routeHandoffGrace, () {
      _orphanStopTimer = null;
      if (_attachedWidgets == 0) unawaited(stop());
    });
  }

  static void initialize() {
    if (_channelHandlerInstalled || !Platform.isAndroid) return;
    _channelHandlerInstalled = true;
    _controlChannel.setMethodCallHandler((call) async {
      if (call.method == 'surfaceWaiting') {
        surfaceReady.value = false;
      } else if (call.method == 'surfaceReady') {
        surfaceReady.value = true;
      } else if (call.method == 'trailerFinished') {
        finished.value = true;
      }
    });
  }

  static void prepareForRoute(Object? routeToken) {
    if (routeToken == null || identical(_lastPreparedRoute, routeToken)) return;
    _lastPreparedRoute = routeToken;
    if (url.value != null) surfaceReady.value = false;
  }
  static void enterRoute(Object? route, MediaItem item, MediaServerClient client) {
    if (route == null || identical(_lastPendingRoute, route)) return;
    final hadPendingTrailer = _itemKey == item.globalKey && url.value == null && _timer != null;
    final wasOnAnotherRoute = _lastPendingRoute != null;
    _lastPendingRoute = route;
    if (!wasOnAnotherRoute || !hadPendingTrailer) return;
    _timer?.cancel();
    final generation = ++_generation;
    _selectionClock=Stopwatch()..start();
    debugPrint('[TrailerPreview] Restarting pending delay after route change');
    _timer = Timer(SeriesAmbienceSession.waitsForMusic(item)?const Duration(milliseconds:500):_settleDelay, () => _load(item, client, generation));
  }

  static bool isActiveFor(MediaItem item) => _itemKey == item.globalKey;

  static String? _itemKey;
  static MediaItem? _lastItem;
  static MediaServerClient? _lastClient;
  static void repeatAfterMusic(){
    final item=_lastItem;final client=_lastClient;
    if(item==null||client==null)return;
    _pendingNativeStop=_stopNative();
    url.value=null;finished.value=false;
    final generation=++_generation;
    _timer=Timer(const Duration(milliseconds:100),()=>_load(item,client,generation));
  }
  static int _generation = 0;
  static Future<void> _pendingNativeStop = Future<void>.value();

  static void ensure(MediaItem item, MediaServerClient client) {
    final key = item.globalKey;
    if(item.isShow){final mode=SettingsService.instance.read(SettingsService.seriesAmbience);if(mode==SeriesAmbience.music||mode==SeriesAmbience.off)return;}
    if (_itemKey == key) return;
    _lastItem=item;_lastClient=client;

    _timer?.cancel();
    _timer = null;
    if (_itemKey != null && _itemKey != key) {
      // Retire the previous title's paused native player before this session
      // resolves its own URL.
      _pendingNativeStop = _stopNative();
    }
    final generation = ++_generation;
    _itemKey = key;
    _lastPreparedRoute = null;
    surfaceReady.value = true;
    finished.value = false;
    url.value = null;

    if (!Platform.isAndroid ||
        item.backend != MediaBackend.plex ||
        (!item.isMovie && !item.isShow) ||
        client.backend != MediaBackend.plex) {
      return;
    }

    _selectionClock=Stopwatch()..start();
    debugPrint('[TrailerPreview] Scheduled shared session item=' + item.id + ' title=' + (item.title ?? ''));
    _timer = Timer(SeriesAmbienceSession.waitsForMusic(item)?const Duration(milliseconds:500):_settleDelay, () => _load(item, client, generation));
  }

  static Future<void> _load(MediaItem item, MediaServerClient client, int generation) async {
    try {
      debugPrint('[TrailerPreview] Fetching Plex extras for item=' + item.id);
      final extras = await client.fetchExtras(item.id);
      if (!_isCurrent(generation)) return;
      debugPrint('[TrailerPreview] Plex returned ' + extras.length.toString() + ' extras');
      final trailer = primaryTrailer(item, extras);
      if (trailer == null) {
        SeriesAmbienceSession.noTrailer(item);
        debugPrint('[TrailerPreview] No trailer identified for item=' + item.id + '; keeping artwork');
        return;
      }

      final target = await client.resolveExternalPlayback(trailer);
      if (!_isCurrent(generation)) return;
      if (target == null || target.url.isEmpty) {
        SeriesAmbienceSession.noTrailer(item);
        debugPrint('[TrailerPreview] Trailer playback URL could not be resolved');
        return;
      }
      await _pendingNativeStop;
      if (!_isCurrent(generation)) return;
      await SeriesAmbienceSession.beforeTrailer(item);
      if (!_isCurrent(generation)) { SeriesAmbienceSession.trailerAborted(); return; }
      // Combined mode without a playable theme falls back to the ordinary
      // trailer delay, measured from selection rather than from metadata lookup.
      if(SeriesAmbienceSession.needsTrailerFallbackDelay(item)){
        final remaining=_settleDelay-(_selectionClock?.elapsed??Duration.zero);
        if(remaining>Duration.zero)await Future<void>.delayed(remaining);
        if(!_isCurrent(generation))return;
      }
      debugPrint('[TrailerPreview] Resolved shared trailer URL for item=' + item.id);
      surfaceReady.value = false;
      finished.value = false;
      url.value = target.url;
    } catch (error) {
      if(_isCurrent(generation))SeriesAmbienceSession.noTrailer(item);
      debugPrint('[TrailerPreview] ERROR loading trailer: ' + error.toString());
    }
  }

  static bool _isCurrent(int generation) => generation == _generation;

  static Future<void> stop() async {
    _orphanStopTimer?.cancel();
    _orphanStopTimer = null;
    _timer?.cancel();
    _timer = null;
    _generation++;
    _itemKey = null;_lastItem=null;_lastClient=null;_selectionClock=null;
    _lastPreparedRoute = null;
    _lastPendingRoute = null;
    surfaceReady.value = true;
    url.value = null;
    await _stopNative();
  }

  static Future<void> _stopNative() async {
    if (!Platform.isAndroid) return;
    try {
      await _controlChannel.invokeMethod<void>('stop');
    } catch (error) {
      debugPrint('[TrailerPreview] Could not stop native preview: ' + error.toString());
    }
  }
}
