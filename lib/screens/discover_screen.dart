import 'dart:async';
import '../media/ids.dart';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:plezy/widgets/app_icon.dart';
import '../widgets/server_activities_button.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import '../focus/focusable_action_bar.dart';
import '../focus/hub_vertical_navigation.dart';
import '../focus/locked_hub_controller.dart';
import '../focus/input_mode_tracker.dart';
import '../focus/key_event_utils.dart';
import '../focus/dpad_navigator.dart';

import '../media/library_query.dart';
import '../media/media_item.dart';
import '../media/catalog_item_ref.dart';
import '../media/media_item_types.dart';
import '../media/media_kind.dart';
import '../media/media_library.dart';
import '../media/media_stream.dart';
import '../media/media_server_client.dart';
import '../media/media_source_info.dart';
import '../media/media_hub.dart';
import '../utils/library_content_notifier.dart';
import '../utils/media_image_helper.dart';
import '../utils/content_utils.dart';
import '../utils/media_quality_labels.dart';
import '../widgets/cycling_media_backdrop.dart';
import '../widgets/hero_carousel_backdrop.dart';
import '../widgets/optimized_media_image.dart' show ClearLogoImage, OptimizedMediaImage, blurArtwork;
import '../widgets/rasterized_gradient.dart';
import '../widgets/toolbar_scrim.dart';
import '../widgets/system_clock.dart';
import '../providers/discover_provider.dart';
import '../providers/hidden_libraries_provider.dart';
import '../providers/libraries_provider.dart';
import '../providers/multi_server_provider.dart';
import '../providers/watch_state_store.dart';
import '../widgets/hub_section.dart';
import '../widgets/app_menu.dart';
import '../widgets/clickable_cursor.dart';
import '../widgets/loading_indicator_box.dart';
import '../widgets/profile_switching_overlay.dart';
import 'profile/profile_switch_screen.dart';
import 'profile/profile_teardown.dart';
import '../profiles/active_profile_provider.dart';
import '../profiles/profile.dart';
import '../profiles/profile_activation.dart';
import '../profiles/profile_avatar.dart';
import '../services/settings_service.dart';
import '../services/vision_football_api.dart';
import '../widgets/vision_football_center.dart';
import '../services/playback_track_preview.dart';
import '../providers/account_preferences_controller.dart';
import '../widgets/settings_builder.dart';
import '../widgets/fitting_title_text.dart';
import '../widgets/tv_browse_rail.dart';
import '../widgets/tv_spotlight_scaffold.dart';
import '../widgets/plex_trailer_preview.dart';
import '../widgets/series_ambience.dart';
import 'livetv/vision_iptv_screen.dart';
import '../widgets/ambient_spotlight_tint.dart';
import '../widgets/ambient_artwork_palette.dart';
import '../widgets/vision_goal_alerts.dart';
import '../mixins/refreshable.dart';
import '../mixins/tab_visibility_aware.dart';
import '../i18n/strings.g.dart';
import '../utils/app_logger.dart';
import '../utils/dialogs.dart';
import '../utils/formatters.dart';
import '../utils/hub_icons.dart';
import '../utils/media_navigation_helper.dart';
import '../utils/provider_extensions.dart';
import '../utils/snackbar_helper.dart';
import '../utils/video_player_navigation.dart';
import '../utils/layout_constants.dart';
import '../utils/platform_detector.dart';
import '../utils/tone_mapped_logo_image.dart';
import '../theme/mono_tokens.dart';
import 'libraries/content_state_builder.dart';
import 'libraries/state_messages.dart';
import 'main_screen.dart';
import '../navigation/settings_shortcut.dart';
import '../watch_together/watch_together.dart';
import '../providers/companion_remote_provider.dart';
import '../widgets/companion_remote/remote_session_dialog.dart';
import 'companion_remote/mobile_remote_screen.dart';

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key,this.initiallyVisible=true});
  final bool initiallyVisible;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen>
    with Refreshable, ManualRefreshable, FullRefreshable, TabVisibilityAware, FocusableTab, WidgetsBindingObserver {
  static const Duration _heroAutoScrollDuration = Duration(seconds: 8);
  static const Duration _indicatorUpdateInterval = Duration(milliseconds: 200);

  /// Data + refresh policy live in [DiscoverProvider]; this state keeps only
  /// UI concerns (hero carousel, focus, spotlight). The proxy getters keep
  /// the build code reading naturally.
  late final DiscoverProvider _discover;
  int _seenLoadGeneration = 0;

  List<MediaItem> get _onDeck => _discover.onDeck;
  List<MediaHub> _catalogHubs = const [];
  Map<String, LibraryPageLoader<MediaItem>> _catalogPageLoaders = {};
  List<MediaHub>? _combinedHubsCache;
  (List<MediaHub>, List<MediaHub>, bool, bool, DiscoverCatalogSort, DiscoverCatalogSort)? _combinedHubsCacheKey;
  late final LibrariesProvider _librariesProvider;
  late final HiddenLibrariesProvider _hiddenLibrariesProvider;
  String? _catalogLibrariesSignature;
  String? _catalogLoadingSignature;
  int _catalogLoadGeneration = 0;
  StreamSubscription<dynamic>? _catalogChangesSubscription;
  Timer? _catalogChangeDebounce;
  DateTime? _lastCatalogRefresh;
  static const _catalogRefreshInterval = Duration(minutes: 2);

  List<MediaHub> get _hubs {
    final settings = SettingsService.instance;
    final movieSort = settings.read(SettingsService.discoverMoviesSort);
    final seriesSort = settings.read(SettingsService.discoverSeriesSort);
    final key = (_discover.hubs, _catalogHubs,
        settings.read(SettingsService.showAllMyMoviesDiscover),
        settings.read(SettingsService.showAllMySeriesDiscover), movieSort, seriesSort);
    if (_combinedHubsCache != null && key == _combinedHubsCacheKey) return _combinedHubsCache!;
    _combinedHubsCacheKey = key;
    // Plex may return collection shelves alongside ordinary movie/show hubs.
    // These shelves can contain virtual collections, including ones whose
    // members are not present in the user's libraries.
    final mediaHubs = _discover.hubs.where((hub) =>
        hub.type.toLowerCase() != MediaKind.collection.id &&
        hub.items.every((item) => item.kind != MediaKind.collection));
    return _combinedHubsCache = [
      ...mediaHubs,
      for (final hub in _catalogHubs)
        if ((hub.id != 'discover.all.movie' || SettingsService.instance.read(SettingsService.showAllMyMoviesDiscover)) &&
            (hub.id != 'discover.all.show' || SettingsService.instance.read(SettingsService.showAllMySeriesDiscover)))
          // Plex already sorts the series catalog by its newest episode.
          // Keep that server order for date-added; other choices sort locally.
          (hub.id == 'discover.all.show' &&
                  (seriesSort == DiscoverCatalogSort.dateAdded || seriesSort == DiscoverCatalogSort.original)
              ? hub
              : _sortedCatalogHub(hub, hub.id == 'discover.all.movie' ? movieSort : seriesSort)),
    ];
  }

  /// Sort the entire accumulated catalog, not just its initial preview page.
  /// The paginated loader retains its own unsorted offset, so background
  /// loading continues correctly as each new page arrives.
  MediaHub _sortedCatalogHub(MediaHub hub, DiscoverCatalogSort sort) {
    // Older installations may still have 'original' saved; treat it as date added.
    if (sort == DiscoverCatalogSort.original) sort = DiscoverCatalogSort.dateAdded;
    final items = List<MediaItem>.of(hub.items);
    int compare(MediaItem a, MediaItem b) {
      if (sort == DiscoverCatalogSort.dateAdded) {
        final date = (b.addedAt ?? 0).compareTo(a.addedAt ?? 0);
        if (date != 0) return date;
      } else if (sort == DiscoverCatalogSort.releaseDate) {
        final date = (b.originallyAvailableAt ?? '').compareTo(a.originallyAvailableAt ?? '');
        if (date != 0) return date;
        final year = (b.year ?? 0).compareTo(a.year ?? 0);
        if (year != 0) return year;
      }
      final title = (a.titleSort ?? a.title ?? '').toLowerCase()
          .compareTo((b.titleSort ?? b.title ?? '').toLowerCase());
      if (title != 0) return title;
      return a.globalKey.compareTo(b.globalKey);
    }
    items.sort(compare);
    return hub.copyWith(items: items);
  }

  bool get _hasMoreContinueWatching => _discover.hasMoreContinueWatching;
  bool get _isLoading => _discover.isLoading;
  bool get _areHubsLoading => _discover.areHubsLoading;
  String? get _errorMessage => _discover.errorMessage == null ? null : t.errors.unableToLoad(context: t.discover.title);

  bool _switchingProfile = false;
  final PageController _heroController = PageController();
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<int> _heroIndex = ValueNotifier<int>(0);
  final Map<String, ({MediaItem item, MediaSourceInfo? source, int mediaIndex})> _heroFormatMetadata = {};
  final Set<String> _heroFormatMetadataRequests = {};
  int _heroFormatGeneration = 0;

  void _invalidateHeroFormatMetadata() {
    if (!mounted) return;
    setState(() {
      _heroFormatGeneration++;
      _heroFormatMetadata.clear();
      _heroFormatMetadataRequests.clear();
    });
  }

  /// Discover hub rows can omit stream details. Probe the same cached source
  /// metadata used by the detail screen, so the hero reports the server-selected
  /// audio track and matching media version. This read-only lookup never starts
  /// playback or a transcode.
  void _ensureHeroFormatMetadata(MediaItem item) {
    if (item.kind != MediaKind.movie && item.kind != MediaKind.episode) return;
    if (item is PlexMediaItem && item.subtype == 'clip') return;

    final key = item.globalKey;
    if (_heroFormatMetadata.containsKey(key) || !_heroFormatMetadataRequests.add(key)) return;
    final generation = _heroFormatGeneration;

    Future<void>(() async {
      try {
        final client = context.tryGetMediaClientWithFallback(serverIdOrNull(item.serverId));
        if (client == null) return;
        final fetched = await client.fetchItem(item.id);
        if (!mounted || fetched == null) return;
        final detailedItem = fetched.copyWith(
          serverId: item.serverId ?? fetched.serverId,
          serverName: item.serverName ?? fetched.serverName,
        );
        await client.fetchPlaybackExtras(detailedItem.id, forceRefresh: true);
        final source = await client.fetchCachedMediaSourceInfo(detailedItem.id);
        if (!mounted || generation != _heroFormatGeneration) return;
        setState(() => _heroFormatMetadata[key] = (
          item: detailedItem,
          source: source,
          mediaIndex: source?.mediaIndex ?? 0,
        ));
      } catch (error, stackTrace) {
        appLogger.w('Unable to load hero movie or episode format metadata', error: error, stackTrace: stackTrace);
      } finally {
        if (generation == _heroFormatGeneration) _heroFormatMetadataRequests.remove(key);
      }
    });
  }
  Timer? _autoScrollTimer;
  Timer? _indicatorTimer;
  final ValueNotifier<double> _indicatorProgress = ValueNotifier(0.0);
  bool _isAutoScrollPaused = false;
  bool _heroFocusPausedAutoScroll = false;
  final TvSpotlightController _spotlight = TvSpotlightController();
  Timer? _artworkWarmTimer;
  int _artworkWarmGeneration=0;
  bool _artworkWarming=false;
  ({MediaHub hub,MediaItem item,int generation})? _artworkWarmPending;

  void _cancelArtworkWarm(){
    _artworkWarmTimer?.cancel();
    _artworkWarmTimer=null;
    _artworkWarmPending=null;
    ++_artworkWarmGeneration;
  }

  bool _artworkWarmActive(int generation)=>mounted&&!_liveDisposed&&_isTabVisible&&
    generation==_artworkWarmGeneration&&!_openingLive&&!_footballPresentationFrozen&&!VisionFootballCenter.isOpen&&
    _liveSelected==null&&_recordingSelected==null&&_sportsSelected==null&&
    _tvBrowseRailKey.currentState?.hasRailFocus==true&&ModalRoute.of(context)?.isCurrent==true&&
    (WidgetsBinding.instance.lifecycleState==null||WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed);

  void _scheduleArtworkWarm(MediaHub hub,MediaItem item){
    _cancelArtworkWarm();
    if(hub.id.startsWith('discover.')&&(hub.id=='discover.iptv'||hub.id=='discover.sports'||hub.id=='discover.recordings'))return;
    if(!item.isMovie&&!item.isShow&&!item.isSeason&&!item.isEpisode)return;
    final generation=_artworkWarmGeneration;
    if(!_artworkWarmActive(generation))return;
    _artworkWarmTimer=Timer(const Duration(milliseconds:450),(){
      _artworkWarmTimer=null;
      if(!_artworkWarmActive(generation))return;
      _artworkWarmPending=(hub:hub,item:item,generation:generation);
      unawaited(_drainArtworkWarm());
    });
  }

  Future<void> _drainArtworkWarm()async{
    if(_artworkWarming)return;
    _artworkWarming=true;
    try{
      while(_artworkWarmPending!=null){
        final work=_artworkWarmPending!;
        _artworkWarmPending=null;
        if(!_artworkWarmActive(work.generation))continue;
        final index=work.hub.items.indexWhere((v)=>v.globalKey==work.item.globalKey);
        if(index<0)continue;
        for(final delta in [1,-1,2,-2]){
          if(!_artworkWarmActive(work.generation))break;
          final next=index+delta;
          if(next<0||next>=work.hub.items.length)continue;
          try{await _warmNeighbourArtwork(work.hub,work.hub.items[next],work.generation);}catch(_){}
        }
      }
    }finally{_artworkWarming=false;}
  }

  Future<void> _warmNeighbourArtwork(MediaHub hub,MediaItem original,int generation)async{
    bool active()=>_artworkWarmActive(generation);
    if(!active()||(!original.isMovie&&!original.isShow&&!original.isSeason&&!original.isEpisode))return;
    final client=_getMediaClientForItem(original);
    // No extra metadata requests: use only the already available hub records.
    var item=_resolveRecentShowMetadata(original);
    final size=MediaQuery.sizeOf(context);
    final catalog=item.catalogItem;
    if(catalog!=null){
      final banner=catalog.bannerUrl;
      final backdrop=banner!=null&&banner.isNotEmpty?banner:catalog.backdropFor((size.width*MediaQuery.devicePixelRatioOf(context)).ceil());
      final logo=catalog.logoUrl;
      item=item.copyWith(artPath:backdrop??item.artPath,backdropPaths:backdrop==null?item.backdropPaths:[backdrop],clearLogoPath:logo!=null&&logo.isNotEmpty?logo:null);
    }
    Future<void> warm(String? path,double width,double height,ImageType type,{MediaServerClient? imageClient})async{
      if(!active()||path==null||path.isEmpty||width<=0||height<=0)return;
      final ratio=MediaImageHelper.artworkPixelRatio(context,imageType:type);
      final url=MediaImageHelper.getOptimizedImageUrl(client:imageClient,thumbPath:path,maxWidth:width,maxHeight:height,pixelRatio:ratio,imageType:type);
      if(url.isEmpty)return;
      final (w,h)=MediaImageHelper.getMemCacheDimensions(displayWidth:(width*ratio).round(),displayHeight:(height*ratio).round(),imageType:type);
      final provider=MediaImageHelper.serverArtworkProvider(imageUrl:url,memWidth:w,memHeight:h);
      // precacheImage shares the renderer's bounded provider and RAM budget.
      // Only one speculative decode runs at a time; current focus wins.
      final status=provider.obtainCacheStatus(configuration:createLocalImageConfiguration(context));
      final cached=await status;
      if(!active()||cached?.tracked==true)return;
      await precacheImage(provider,context,onError:(_,__) {});
      await Future<void>.delayed(const Duration(milliseconds:80));
    }
    final aspect=size.width/size.height;
    final art=item.heroRotationPaths(containerAspectRatio:aspect).where((p)=>p.isNotEmpty).firstOrNull??
      item.heroArtCandidates(containerAspectRatio:aspect).firstOrNull??item.thumbPath;
    await warm(art,size.width,size.height,ImageType.art,imageClient:client);
    if(!active())return;
    final scale=TvLayoutConstants.scaleOf(context);
    final left=(24*scale).clamp(18.0,40.0).toDouble()+MainScreenFocusScope.foregroundLeftOf(context);
    final logoWidth=math.min(TvLayoutConstants.compactHeroLogoWidth*scale,size.width*.57-left);
    await warm(item.clearLogoPath,logoWidth,TvLayoutConstants.compactHeroLogoHeight*scale,ImageType.heroLogo,imageClient:client);
    if(!active())return;
    final ambientPath=item.heroArtCandidates(containerAspectRatio:16/9).firstOrNull??item.thumbPath;
    if(ambientPath!=null&&ambientPath.isNotEmpty&&SettingsService.instance.read(SettingsService.tvDynamicAmbientBackground)){
      await AmbientArtworkPalette.resolve(path:ambientPath,client:client,allowNetwork:true);
    }
    if(!active())return;
    final geometry=_tvBrowseRailKey.currentState?.unmountedPosterGeometry(hub,original);
    if(geometry==null)return;
    final mode=SettingsService.instance.read(SettingsService.episodePosterMode);
    final type=MediaImageHelper.cardImageType(original,mode,mixedHubContext:geometry.mixed);
    final target=MediaImageHelper.artworkTargetPx(context,geometry.width,imageType:type);
    final cardCatalog=original.catalogItem;
    final poster=(type==ImageType.thumb?cardCatalog?.backdropFor(target):cardCatalog?.posterFor(target))??
      original.posterThumb(mode:mode,mixedHubContext:geometry.mixed);
    await warm(poster,geometry.width,geometry.height,type,imageClient:cardCatalog==null?client:null);
  }

  // A Plex recently-added hub may carry a partial show record, unlike the
  // library catalog. Hydrate only focused shows and cache the full metadata.
  final Map<String, MediaItem> _recentShowDetails = {};
  final Set<String> _recentShowPending = {};
  final Set<String> _recentShowAttempted = {};

  bool _isRecentlyAddedShow(MediaItem item) => item is PlexMediaItem &&
      (item.kind == MediaKind.show || (item.kind == MediaKind.season && item.parentId != null)) &&
      _discover.hubs.any((hub) {
        final identity = '${hub.identifier ?? hub.id} ${hub.title}'.toLowerCase();
        return (identity.contains('recent') || identity.contains('reciente')) &&
            hub.items.any((entry) => entry.globalKey == item.globalKey);
      });

  void _ensureRecentShowDetails(MediaItem item) {
    if (!_isRecentlyAddedShow(item)) return;
    final key = item.globalKey;
    if (_recentShowDetails.containsKey(key) ||
        _recentShowAttempted.contains(key) ||
        !_recentShowPending.add(key)) return;
    Future<void>(() async {
      try {
        final client = _getMediaClientForItem(item);
        final lookupId = item.kind == MediaKind.season ? item.parentId! : item.id;
        final fetched = await client?.fetchItem(lookupId);
        if (!mounted || fetched == null || fetched.kind != MediaKind.show) return;
        final detailed = fetched.copyWith(
          serverId: item.serverId ?? fetched.serverId,
          serverName: item.serverName ?? fetched.serverName,
          libraryId: fetched.libraryId ?? item.libraryId,
        );
        setState(() => _recentShowDetails[key] = detailed);
      } catch (error, stackTrace) {
        appLogger.w('Unable to load recently added series details',
            error: error, stackTrace: stackTrace);
      } finally {
        _recentShowPending.remove(key);
        _recentShowAttempted.add(key);
      }
    });
  }

  MediaItem? _resolveTvSpotlight(List<MediaHub> hubs) {
    final item = _spotlight.resolve(hubs);
    if (item == null) return null;
    _ensureHeroFormatMetadata(item);
    _ensureRecentShowDetails(item);
    return _resolveRecentShowMetadata(item);
  }

  /// The full-library rail is already known to have complete metadata for
  /// shows that arrive as sparse entries in Plex's recently-added hub.
  /// Prefer that exact show (same server and title) when the hub omits its
  /// synopsis. Its canonical rating key also drives trailer extras lookup.
  MediaItem _resolveRecentShowMetadata(MediaItem item) {
    if (!_isRecentlyAddedShow(item)) return item;
    final fetched = _recentShowDetails[item.globalKey] ?? item;
    if (fetched.kind == MediaKind.show && fetched.summary?.trim().isNotEmpty == true) return fetched;
    if (item.kind == MediaKind.season) return fetched;
    final catalogTitle = (item.title ?? '').trim().toLowerCase();
    if (catalogTitle.isEmpty) return fetched;
    for (final hub in _catalogHubs) {
      if (hub.id != 'discover.all.show') continue;
      for (final candidate in hub.items) {
        if (candidate.kind != MediaKind.show ||
            candidate.serverId != item.serverId ||
            (candidate.title ?? '').trim().toLowerCase() != catalogTitle ||
            candidate.summary?.trim().isNotEmpty != true) continue;
        return candidate;
      }
    }
    return fetched;
  }

  MediaItem? _synopsisPanelItem;
  final ScrollController _synopsisScrollController = ScrollController();
  late final FocusNode _synopsisFocusNode = FocusNode(debugLabel: 'discover_synopsis_panel');
  late bool _isTabVisible = widget.initiallyVisible;
  // One presentation per app process, not per tab visit or Discover rebuild.
  static bool _continueCycleUsedThisLaunch = false;
  Timer? _continueCycleTimer;
  bool _continueCycleActive = false;
  int _continueCycleIndex = 0;

  int get _continueCycleSeconds => switch (SettingsService.instance.read(SettingsService.continueWatchingCycleDelay)) {
    ContinueWatchingCycleDelay.s3 => 3,
    ContinueWatchingCycleDelay.s5 => 5,
    ContinueWatchingCycleDelay.s7 => 7,
    ContinueWatchingCycleDelay.s10 => 10,
    ContinueWatchingCycleDelay.s15 => 15,
  };

  // Return false so the very same key event reaches its original handler.
  bool _onContinueCycleRemoteKey(KeyEvent event) {
    if (event is KeyDownEvent && _isTabVisible && PlatformDetector.isTV()) {
      // Even a key pressed during initial loading cancels this launch's tour.
      if (!_continueCycleUsedThisLaunch) _continueCycleUsedThisLaunch = true;
      if (_continueCycleActive) _stopContinueCycle();
    }
    return false;
  }

  void _stopContinueCycle() {
    _continueCycleTimer?.cancel();
    _continueCycleTimer = null;
    if (!_continueCycleActive) return;
    if (mounted) setState(() => _continueCycleActive = false);
  }

  void _maybeStartContinueCycle() {
    if (!mounted || VisionFootballCenter.isOpen || _footballPresentationFrozen || visionDiscoverReturnId!=null || _preparedLiveReturn!=null || _restoringLiveReturn || _liveReturnClaimedInitialFocus || _continueCycleUsedThisLaunch || _continueCycleActive ||
        !PlatformDetector.isTV() || !_isTabVisible || _onDeck.length < 2 ||
        !SettingsService.instance.read(SettingsService.continueWatchingAutoCycle)) return;
    _continueCycleUsedThisLaunch = true;
    _continueCycleIndex = 0;
    setState(() => _continueCycleActive = true);
    // The presentation disables preview even during its initial waiting period.
    unawaited(PlexTrailerPreview.stop());
    _continueCycleTimer = Timer.periodic(Duration(seconds: _continueCycleSeconds), (timer) {
      if (!mounted || VisionFootballCenter.isOpen || _footballPresentationFrozen || visionDiscoverReturnId!=null || _preparedLiveReturn!=null || _restoringLiveReturn || _liveReturnClaimedInitialFocus || !_isTabVisible || !(ModalRoute.of(context)?.isCurrent ?? false) ||
          _onDeck.length < 2 || !SettingsService.instance.read(SettingsService.continueWatchingAutoCycle)) {
        _stopContinueCycle();
        return;
      }
      final next = (_continueCycleIndex + 1) % _onDeck.length;
      if (_tvBrowseRailKey.currentState?.selectContinueWatchingCycleItem(next) != true) {
        _stopContinueCycle();
        return;
      }
      _continueCycleIndex = next;
    });
  }

  bool _initialLoadComplete = false;
  bool _pendingTvBrowseRailFocus = false;
  int _railClaimGeneration=0;
  bool _liveReturnClaimedInitialFocus=false;

  /// The armed rail claim is the screen's first focus (its initial load),
  /// which a root route covering the session holds for the uncover instead of
  /// dropping; see [TvBrowseRailState.requestInitialFocus].
  bool _pendingTvBrowseRailFocusIsInitial = false;

  /// Primary focus when the rail claim was armed; see [_railClaimAbandoned].
  FocusNode? _railClaimFocusOrigin;

  GlobalKey<HubSectionState>? _continueWatchingHubKey;
  final Map<String, GlobalKey<HubSectionState>> _hubKeysByIdentity = {};
  List<GlobalKey<HubSectionState>> _orderedHubKeys = const [];
  final _tvBrowseRailKey = GlobalKey<TvBrowseRailState>();
  final _hubFocusMemory = HubFocusMemory();

  late FocusNode _heroFocusNode;
  final _actionBarKey = GlobalKey<FocusableActionBarState>();
  final _serverActivitiesButtonKey = GlobalKey<ServerActivitiesButtonState>();
  final _userMenuKey = GlobalKey<AppMenuButtonState<String>>();

  /// Backend-neutral hero client lookup. Returns the actual
  /// [MediaServerClient] for the item's server (Plex or Jellyfin) so
  /// [MediaImageHelper] uses the right transcoder for sized URLs.
  MediaServerClient? _getMediaClientForItem(MediaItem? item) {
    final serverId = item?.serverId;
    if (serverId == null) {
      return context.tryGetMediaClientForServer(null);
    }
    return context.tryGetMediaClientForServer(ServerId(serverId));
  }

  String _hubIdentity(MediaHub hub) => '${hub.serverId ?? ''}:${hub.identifier ?? hub.id}';

  /// Rebuild the per-hub focus keys, keyed by hub *identity* rather than
  /// list position so a row's focus memory follows it when the provider
  /// re-sorts hubs (library-order change). Existing keys are reused to avoid
  /// mass deep unmounts (ARM32 stack overflow during finalizeTree);
  /// duplicate identities get positional suffixes so two rows can never
  /// share a GlobalKey.
  void _updateHubKeys() {
    final occurrences = <String, int>{};
    final liveIdentities = <String>{};
    final ordered = <GlobalKey<HubSectionState>>[];
    for (final hub in _hubs) {
      var identity = _hubIdentity(hub);
      final occurrence = occurrences.update(identity, (n) => n + 1, ifAbsent: () => 0);
      if (occurrence > 0) identity = '$identity#$occurrence';
      liveIdentities.add(identity);
      ordered.add(_hubKeysByIdentity.putIfAbsent(identity, GlobalKey<HubSectionState>.new));
    }
    _hubKeysByIdentity.removeWhere((identity, _) => !liveIdentities.contains(identity));
    _orderedHubKeys = ordered;
    _continueWatchingHubKey ??= GlobalKey<HubSectionState>();
  }

  List<GlobalKey<HubSectionState>> get _allHubKeys {
    final keys = <GlobalKey<HubSectionState>>[];
    if (_continueWatchingHubKey != null && _onDeck.isNotEmpty) {
      keys.add(_continueWatchingHubKey!);
    }
    keys.addAll(_orderedHubKeys);
    return keys;
  }

  bool get _isHeroSectionVisible => _onDeck.isNotEmpty && context.settingsRead(SettingsService.showHeroSection);

  // Memoized on provider list identity (the provider always replaces _onDeck/
  // _hubs with fresh instances on change, never mutates in place) so unrelated
  // rebuilds hand TvBrowseRail the same hubs list and its didUpdateWidget
  // fast path — and the cached rail widget below — kick in.

  List<VisionDiscoverRecording> _recordings=[];
  List<MediaItem> _recordingItems=[];
  VisionDiscoverRecording? _recordingSelected;
  bool _recordingLoading=false,_recordingReload=false;
  Future<void> _loadRecordingRow({bool network=false})async{
    if(_liveDisposed||!mounted||_footballPresentationFrozen)return;
    if(_recordingLoading){_recordingReload=true;return;}
    _recordingLoading=true;
    try{
      final records=await loadVisionDiscoverRecordings(refreshNetwork:network);
      if(!mounted||_liveDisposed||_footballPresentationFrozen)return;
      if(records.map((r)=>r.signature).join('|')==_recordings.map((r)=>r.signature).join('|'))return;
      if(_recordingSelected!=null&&!records.any((r)=>r.id==_recordingSelected!.id))_leaveLiveRow();
      setState((){
        _recordings=records;
        if(_recordingSelected!=null){for(final r in records){if(r.id==_recordingSelected!.id){_recordingSelected=r;break;}}}
        _recordingItems=[for(final r in records)MediaItem.plex(id:'recording:${r.id}',kind:MediaKind.movie,title:epgPlainText(r.title),thumbPath:r.poster,year:r.year,summary:epgPlainText(r.description),tagline:r.growing?'REC':null,durationMs:r.durationMs,viewOffsetMs:r.positionMs)];
        _tvBrowseHubsCache=null;
      });
    }catch(_){}finally{_recordingLoading=false;if(_recordingReload&&!_liveDisposed){_recordingReload=false;unawaited(_loadRecordingRow());}}
  }
  void _recordingRowChanged(){if(_isTabVisible)unawaited(_loadRecordingRow());}
  Future<bool> _activateRecordingItem(MediaHub hub,MediaItem item)async{
    final i=_recordingItems.indexWhere((v)=>v.id==item.id);if(i<0)return true;
    if(_openingLive)return true;
    final r=_recordings[i];
    if(!_liveAuto&&(!_livePlaying||_recordingSelected?.id!=r.id)){setState((){_recordingSelected=r;_livePlaying=true;});return true;}
    _openingLive=true;_leaveLiveRow();await WidgetsBinding.instance.endOfFrame;await waitVisionDiscoverPreviewClosed();
    try{if(mounted)await openVisionDiscoverRecording(context,r);}finally{_openingLive=false;}
    if(mounted&&!_liveDisposed){await _loadRecordingRow(network:true);WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_tvBrowseRailKey.currentState?.restoreMovieFocus(hub,item);});}
    return true;
  }
  Future<void> _manageRecordingItem(MediaItem item)async{
    final i=_recordingItems.indexWhere((v)=>v.id==item.id);if(i<0)return;
    final r=_recordings[i];_leaveLiveRow();await WidgetsBinding.instance.endOfFrame;await waitVisionDiscoverPreviewClosed();
    if(mounted)await manageVisionDiscoverRecording(context,r);
    if(mounted){await _loadRecordingRow(network:true);_tvBrowseRailKey.currentState?.requestFocus();}
  }
  Widget _recordingSpotlight(VisionDiscoverRecording r){
    final art=r.poster.isNotEmpty?r.poster:r.logo;
    return AmbientSpotlightTint(item:MediaItem.plex(id:'recording-art:${r.id}:$art',kind:MediaKind.movie,thumbPath:art,artPath:art),client:null,allowNetwork:true,localArtworkPathResolver:null,childBuilder:(context)=>LayoutBuilder(builder:(context,constraints){
      final width=constraints.maxWidth,height=constraints.maxHeight;
      final videoWidth=math.min(width*.40,height*.345*16/9),videoHeight=videoWidth*9/16;
      final infoLeft=MainScreenFocusScope.foregroundLeftOf(context)+width*.022,videoRight=width*.025;
      final infoWidth=(width-videoRight-videoWidth-infoLeft-width*.025).clamp(0.0,double.infinity).toDouble();
      return Stack(children:[
        Positioned(top:height*.035,left:infoLeft,width:infoWidth,height:height*.415,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          SizedBox(height:math.min(65.0,height*.12),child:r.logo.startsWith('http')?Image.network(r.logo,fit:BoxFit.contain,errorBuilder:(_,__,___)=>Text(r.name,style:const TextStyle(color:Colors.white,fontSize:24))):Text(r.name,style:const TextStyle(color:Colors.white,fontSize:24))),
          const SizedBox(height:8),EpgColorText(r.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:20,fontWeight:FontWeight.bold)),
          Text(r.schedule,style:TextStyle(color:r.growing?Colors.redAccent:const Color(0xFF90CAF9),fontSize:13)),
          if(r.subtitle.isNotEmpty)EpgColorText(r.subtitle,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:12)),
          const SizedBox(height:8),Flexible(child:LayoutBuilder(builder:(context,bounds)=>EpgColorText(r.description,maxLines:(bounds.maxHeight/19).floor().clamp(1,5).toInt(),overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:14,height:19/14)))),
        ])),
        Positioned(top:height*.105,right:videoRight,width:videoWidth,height:videoHeight,child:_livePlaying?VisionDiscoverRecordingPreview(key:ValueKey(r.id),recording:r):VisionDiscoverRecordingPoster(recording:r)),
      ]);
    }));
  }


  List<VisionDiscoverSport> _sports=[];
  List<MediaItem> _sportsItems=[];
  VisionDiscoverSport? _sportsSelected;
  List<MediaHub>? _footballOverlayHubs;
  ({String hubKey,String? itemKey,int slot})? _footballOverlaySelection;
  bool _footballRestoringFocus=false,_sportsMenuOpen=false;
  bool get _footballPresentationFrozen=>_sportsMenuOpen||_footballOverlayHubs!=null||_footballRestoringFocus;
  void _footballOverlayChanged(){
    if(!mounted||_liveDisposed||!PlatformDetector.isTV())return;
    if(VisionFootballCenter.isOpen){
      _freezeSportsPresentation();
    }else if(!_sportsMenuOpen){
      _unfreezeSportsPresentation(closingToChannel:VisionFootballCenter.closingToChannel);
    }
  }
  void _freezeSportsPresentation(){
    _cancelArtworkWarm();
    if(!_isTabVisible||!(ModalRoute.of(context)?.isCurrent??false)||_footballOverlayHubs!=null)return;
    final rail=_tvBrowseRailKey.currentState;
    _footballOverlaySelection=rail?.hasRailFocus==true?rail?.captureOverlaySelection():null;
    final hubs=_tvBrowseHubs;
    _spotlight.cancelPendingSelection();
    _pendingTvBrowseRailFocus=false;
    _continueCycleUsedThisLaunch=true;
    _stopContinueCycle();
    _footballTimer?.cancel();
    _footballTimer=null;
    // Keep the existing scoreboard and live preview mounted while a
    // consultation dialog owns focus. Invalidate only the pending score query.
    _footballGeneration++;
    _footballPolling=false;
    setState(()=>_footballOverlayHubs=hubs);
    unawaited(PlexTrailerPreview.stop());
    unawaited(SeriesAmbienceSession.stopForPlayback());
  }
  void _unfreezeSportsPresentation({bool closingToChannel=false,bool reloadSports=false}){
    if(!mounted||_liveDisposed||_footballOverlayHubs==null)return;
    final selection=_footballOverlaySelection;
    _footballOverlaySelection=null;
    final restore=_isTabVisible&&!closingToChannel&&selection!=null;
    setState((){
      _footballOverlayHubs=null;
      _footballRestoringFocus=restore;
    });
    if(restore){
      WidgetsBinding.instance.addPostFrameCallback((_){
        if(!mounted||_liveDisposed)return;
        if(VisionFootballCenter.isOpen||_sportsMenuOpen){setState(()=>_footballRestoringFocus=false);return;}
        final rail=_tvBrowseRailKey.currentState;
        if(_isTabVisible&&(ModalRoute.of(context)?.isCurrent??false)&&rail!=null){
          rail.restoreOverlaySelection(selection!);
          setState(()=>_footballRestoringFocus=false);
          rail.requestFocus();
          _liveRowChanged();
          if(reloadSports)unawaited(_loadSportsRow());
        }else{setState(()=>_footballRestoringFocus=false);}
      });
    }else if(_isTabVisible&&!closingToChannel){
      _liveRowChanged();
      if(reloadSports)unawaited(_loadSportsRow());
    }
  }
  void _onRailFocusLost(){
    _cancelArtworkWarm();
    if(VisionFootballCenter.isOpen||_footballPresentationFrozen||_restoringLiveReturn||_preparedLiveReturn!=null||visionDiscoverReturnId!=null)return;
    _leaveLiveRow();
  }

  Timer? _footballTimer;
  int _footballGeneration=0;
  String? _footballEventId;
  VisionFootballFixture? _footballScore;
  bool _footballTest=false;
  DateTime _footballActivity=DateTime(0);
  bool _footballPolling=false;
  int _footballAge=-1;
  bool _footballRemoteKey(KeyEvent event){
    if(event is! KeyDownEvent&&event is! KeyRepeatEvent)return false;
    if(!_isTabVisible||!mounted||_liveDisposed)return false;
    _footballActivity=DateTime.now();
    final id=_footballEventId,generation=_footballGeneration;
    if(id!=null&&_footballActive(id,generation)&&!_footballPolling&&_footballTimer==null){
      unawaited(_primeFootball(id,generation));
    }
    return false;
  }
  void _updateFootballAge(){
    final score=_footballScore;
    if(!mounted||!_isTabVisible||score==null)return;
    final age=DateTime.now().difference(score.updatedAt).inMinutes;
    if(age!=_footballAge)setState(()=>_footballAge=age);
  }
  bool _footballEligible(VisionDiscoverSport e)=>VisionFootballFixture.normalize(e.sport)=='futbol';
  bool _footballActive(String id,int generation)=>mounted&&!_liveDisposed&&_isTabVisible&&!_openingLive&&!VisionFootballCenter.isOpen&&!_footballPresentationFrozen&&
      _footballGeneration==generation&&_sportsSelected?.id==id&&_footballEligible(_sportsSelected!)&&
      _tvBrowseRailKey.currentState?.hasRailFocus==true&&ModalRoute.of(context)?.isCurrent==true&&
      (WidgetsBinding.instance.lifecycleState==null||WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed);
  void _stopFootball(){
    _footballTimer?.cancel();_footballTimer=null;_footballGeneration++;_footballEventId=null;_footballScore=null;_footballTest=false;_footballPolling=false;_footballAge=-1;
  }
  void _startFootball(VisionDiscoverSport event){
    if(!mounted||!_isTabVisible||_openingLive||VisionFootballCenter.isOpen||_footballPresentationFrozen||_tvBrowseRailKey.currentState?.hasRailFocus!=true||ModalRoute.of(context)?.isCurrent!=true||!_footballEligible(event)||_footballEventId==event.id)return;
    _stopFootball();
    _footballEventId=event.id;
    _footballActivity=DateTime.now();
    final generation=_footballGeneration;
    unawaited(_primeFootball(event.id,generation));
  }

  Future<void> _primeFootball(String id,int generation)async{
    if(!_footballActive(id,generation)||_footballPolling)return;
    _footballPolling=true;
    VisionFootballFixture? cached;
    bool schedule=false;
    try{
      final settings=await VisionFootballApi.settings();
      if(!_footballActive(id,generation))return;
      final event=_sportsSelected!;
      if(!settings.enabled||(!settings.test&&!event.live)){
        if(_footballScore!=null)setState(()=>_footballScore=null);
        return;
      }
      schedule=true;
      if(!settings.test){
        final includeEspn=await VisionFootballApi.espnEnabled();
        if(!_footballActive(id,generation))return;
        final start=event.channel.start,stop=event.channel.stop;
        if(start!=null&&stop!=null){
          cached=VisionFootballApi.cachedScoreForEvent(epgPlainText(event.channel.programme),start,stop,league:VisionFootballApi.espnLeagueForCompetition(event.competition),includeEspn:includeEspn);
        }
        if(cached!=null){
          final score=cached;
          setState((){_footballScore=score;_footballTest=false;_footballAge=DateTime.now().difference(score.updatedAt).inMinutes;});
        }
      }
    }catch(_){schedule=true;}
    finally{
      if(generation==_footballGeneration){
        _footballPolling=false;
        if(schedule&&_footballActive(id,generation)&&DateTime.now().difference(_footballActivity)<VisionFootballApi.interval){
          _footballTimer?.cancel();
          _footballTimer=Timer(VisionFootballApi.cachedScoreRefreshDelay(cached,DateTime.now()),()=>unawaited(_pollFootball(id,generation)));
        }
      }
    }
  }

  Future<void> _pollFootball(String id,int generation)async{
    bool active()=>_footballActive(id,generation);
    _footballTimer=null;
    if(!active()){if(generation==_footballGeneration&&mounted)setState(_stopFootball);return;}
    if(_footballPolling||DateTime.now().difference(_footballActivity)>=VisionFootballApi.interval)return;
    _footballPolling=true;
    try{
      final settings=await VisionFootballApi.settings();
      if(!active())return;
      final event=_sportsSelected!;
      if(!settings.enabled||(!settings.test&&!event.live)){
        if(_footballScore!=null)setState(()=>_footballScore=null);
        return;
      }
      bool queryActive()=>active()&&DateTime.now().difference(_footballActivity)<VisionFootballApi.interval&&(settings.test||_sportsSelected!.live);
      final espnLeague=VisionFootballApi.espnLeagueForCompetition(event.competition);
      if(!settings.test&&event.channel.start!=null&&event.channel.stop!=null){
        final includeEspn=await VisionFootballApi.espnEnabled();
        if(!queryActive())return;
        final cached=VisionFootballApi.cachedScoreForEvent(epgPlainText(event.channel.programme),event.channel.start!,event.channel.stop!,league:espnLeague,includeEspn:includeEspn);
        if(cached!=null&&DateTime.now().difference(cached.updatedAt)<VisionFootballApi.interval){
          setState((){_footballScore=cached;_footballTest=false;_footballAge=DateTime.now().difference(cached.updatedAt).inMinutes;});
          _footballTimer=Timer(VisionFootballApi.cachedScoreRefreshDelay(cached,DateTime.now()),()=>unawaited(_pollFootball(id,generation)));
          return;
        }
      }
      final fixtures=espnLeague==141&&!settings.test&&await VisionFootballApi.espnEnabled()?const <VisionFootballFixture>[]:await VisionFootballApi.liveFixtures(queryActive);
      if(!queryActive())return;
      VisionFootballFixture? score;
      if(settings.test){
        final prior=_footballScore;
        final available=fixtures.isNotEmpty?fixtures:(await VisionFootballApi.fallbackFixtures(queryActive)).where((f)=>f.live).toList();
        if(!queryActive())return;
        score=available.isNotEmpty?(available.where((f)=>f.id==prior?.id).firstOrNull??available.first):await VisionFootballApi.recentExample(queryActive);
      }else{
        score=await VisionFootballApi.scoreForEvent(fixtures,epgPlainText(event.channel.programme),event.channel.start!,event.channel.stop!,_footballTest?null:_footballScore,queryActive,espnLeague:espnLeague);
      }
      if(!queryActive())return;
      setState((){if(score!=null||_footballScore==null||_footballTest!=settings.test)_footballScore=score;_footballTest=settings.test;_footballAge=_footballScore==null?-1:DateTime.now().difference(_footballScore!.updatedAt).inMinutes;});
    }catch(_){}
    finally{
      if(generation==_footballGeneration){
        _footballPolling=false;
        if(active()&&DateTime.now().difference(_footballActivity)<VisionFootballApi.interval)_footballTimer??=Timer(VisionFootballApi.interval,()=>unawaited(_pollFootball(id,generation)));
        else if(!active()&&mounted)setState(_stopFootball);
      }
    }
  }

  // Display only; preserve the original EPG title for matching and reminders.
  String _sportTitle(VisionDiscoverSport event){
    final plain=epgPlainText(event.channel.programme).trim();
    if(event.live)return plain;
    return plain.replaceFirst(RegExp(r'^directo(?:\s*[:–—-]\s*|\s+|$)',caseSensitive:false),'').trimLeft();
  }
  void _checkSportTitleTransitions(){
    if(VisionFootballCenter.isOpen||_footballPresentationFrozen)return;
    if(!mounted||!_isTabVisible||_liveDisposed||_sportsLoading)return;
    if(_sports.length!=_sportsItems.length)return;
    for(var i=0;i<_sports.length;i++){
      final event=_sports[i];
      if(!DateTime.now().isBefore(event.channel.stop!)||_sportsItems[i].title!=_sportTitle(event)){
        unawaited(_loadSportsRow());return;
      }
    }
  }

  Widget _footballPanel(VisionFootballFixture score){
    return LayoutBuilder(builder:(context,bounds){
      if(bounds.maxHeight<24||bounds.maxWidth<80)return const SizedBox.shrink();
      final height=bounds.maxHeight;
      final width=bounds.maxWidth;
      final footerHeight=height>=64?math.min(33.0,height*.25):0.0;
      final mainHeight=math.max(1.0,height-footerHeight);
      final crestSize=math.min(80.0,math.min(width*.24,math.max(10.0,mainHeight-31)));
      Widget team(String url,String name,int? id)=>Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
        SizedBox(width:crestSize,height:crestSize,child:url.startsWith('https://')
          ? (Uri.tryParse(url)?.path.toLowerCase().endsWith('.svg')==true
            ? SvgPicture.network(url,key:ValueKey('football-svg:$id:$url'),fit:BoxFit.contain,placeholderBuilder:(_)=>Icon(Icons.shield_outlined,color:Colors.white54,size:crestSize*.75))
            : Image.network(url,key:ValueKey('football-crest:$id:$url'),fit:BoxFit.contain,cacheWidth:180,errorBuilder:(_,__,___)=>Icon(Icons.shield_outlined,color:Colors.white54,size:crestSize*.75)))
          : Icon(Icons.shield_outlined,color:Colors.white54,size:crestSize*.75)),
        const SizedBox(height:3),
        Flexible(child:Text(name,maxLines:2,overflow:TextOverflow.ellipsis,textAlign:TextAlign.center,style:TextStyle(color:Colors.white,fontSize:mainHeight<60?12:15,fontWeight:FontWeight.w600,height:1.05))),
      ]));
      final duplicated=score.homeLogo.isNotEmpty&&score.homeLogo==score.awayLogo;
      final matchState=score.stateLabel;
      final clock=score.clock;
      return SizedBox(height:height,child:Column(mainAxisSize:MainAxisSize.min,children:[
        SizedBox(height:mainHeight,child:Row(children:[
          team(score.homeLogo,score.home,score.homeId),
          Expanded(child:FittedBox(fit:BoxFit.scaleDown,child:Column(mainAxisSize:MainAxisSize.min,children:[
            Text(score.statusLabel,style:TextStyle(color:score.statusColor,fontSize:11,fontWeight:FontWeight.w600)),
            Text(score.scoreText,style:const TextStyle(color:Colors.white,fontSize:42,fontWeight:FontWeight.bold,height:1.05)),
            if(!score.finished&&!score.breakTime&&clock.toLowerCase()!=matchState.toLowerCase())Text(clock,style:const TextStyle(color:Color(0xFF90CAF9),fontSize:20,fontWeight:FontWeight.w600,height:1.1)),
            if(!score.finished&&!score.breakTime&&matchState.toLowerCase()!='en directo')Text(matchState,style:const TextStyle(color:Colors.white70,fontSize:12,height:1.2)),
          ]))),
          team(duplicated?'':score.awayLogo,score.away,score.awayId),
        ])),
        if(footerHeight>0)SizedBox(height:footerHeight,child:FittedBox(fit:BoxFit.scaleDown,child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text([if(_footballTest)'PRUEBA',if(score.league.isNotEmpty)score.league].join(' · '),maxLines:1,style:TextStyle(color:_footballTest?Colors.amber:Colors.white70,fontSize:12)),
          Text(score.ageLabel,style:const TextStyle(color:Colors.white54,fontSize:10)),
        ]))),
      ]));
    });
  }

  bool _sportsLoading=false,_sportsReload=false;
  int _sportsDays=3;
  Timer? _sportsReminderTimer;
  bool _sportsReminderBusy=false;
  Future<void> _loadSportsRow()async{
    if(_liveDisposed||!mounted||_footballPresentationFrozen)return;
    if(_sportsLoading){_sportsReload=true;return;}
    _sportsLoading=true;
    try{
      final days=await visionDiscoverSportsDays();
      final events=await loadVisionDiscoverSports();
      if(!mounted||_liveDisposed||_footballPresentationFrozen)return;
      final next=[for(final e in events)MediaItem.plex(id:'sport:${e.id}',kind:MediaKind.movie,title:_sportTitle(e),thumbPath:e.channel.poster,summary:epgPlainText(e.channel.description),tagline:'${e.reminded?'🔔 ':''}${e.channel.schedule}')];
      String signature(List<MediaItem> items)=>items.map((i)=>'${i.id}|${i.title}|${i.tagline}|${i.thumbPath}').join('\n');
      if(days==_sportsDays&&signature(next)==signature(_sportsItems)){
        final selected=_sportsSelected;
        final updated=selected==null?null:events.where((e)=>e.id==selected.id).firstOrNull;
        _sports=events;
        if(updated!=null){if(selected!.sourceSignature!=updated.sourceSignature){setState(()=>_sportsSelected=updated);}else{_sportsSelected=updated;} _startFootball(updated);}
        return;
      }
      if(_sportsSelected!=null&&!events.any((e)=>e.id==_sportsSelected!.id)){
        if(!_returnFromSportsToLive())_leaveLiveRow();
      }
      setState((){
        _sports=events;_sportsItems=next;_sportsDays=days;_tvBrowseHubsCache=null;
        if(_sportsSelected!=null){_sportsSelected=events.where((e)=>e.id==_sportsSelected!.id).firstOrNull;}
      });
      if(_sportsSelected!=null)_startFootball(_sportsSelected!);
    }catch(_){}finally{
      _sportsLoading=false;
      if(_sportsReload&&!_liveDisposed){_sportsReload=false;unawaited(_loadSportsRow());}
    }
  }
  Future<bool> _activateSport(MediaHub hub,MediaItem item)async{
    final index=_sportsItems.indexWhere((v)=>v.id==item.id);
    if(index<0||_openingLive||_footballPresentationFrozen||VisionFootballCenter.isOpen)return true;
    final event=_sports[index];
    if(event.channel.start!.isAfter(DateTime.now())){
      // A reminder is a consultation, not a playback handoff. Freeze the
      // sports rail before the dialog steals focus and keep the live player
      // mounted until all reminder submenus and their transitions close.
      _sportsMenuOpen=true;
      _freezeSportsPresentation();
      try{
        await editVisionSportReminder(context,event);
      }finally{
        _sportsMenuOpen=false;
        if(mounted&&!_liveDisposed&&!VisionFootballCenter.isOpen){
          _unfreezeSportsPresentation(reloadSports:true);
        }
      }
      return true;
    }
    if(!event.live){await _loadSportsRow();return true;}
    _openingLive=true;
    try{
      if(_livePlaying&&_liveSelected?.id==event.channel.id)await transferVisionDiscoverToFullscreen(event.channel.id);
      if(!mounted)return true;
      _leaveLiveRow();
      if(mounted)setState(()=>_openingLiveChannel=event.channel);
      await WidgetsBinding.instance.endOfFrame;
      await waitVisionDiscoverPreviewClosed();
      if(mounted)await openVisionDiscoverChannel(context,event.channel);
    }finally{
      _openingLive=false;_openingLiveChannel=null;
      if(mounted)setState((){});
    }
    if(mounted&&!_liveDisposed){
      if(await _restoreLiveReturn())return true;
      await _loadSportsRow();
      WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_tvBrowseRailKey.currentState?.restoreMovieFocus(hub,item);});
    }
    return true;
  }

  Future<void> _checkSportsReminders()async{
    if(!mounted||_liveDisposed||!_isTabVisible||_openingLive||_footballPresentationFrozen||VisionFootballCenter.isOpen||_sportsReminderBusy||ModalRoute.of(context)?.isCurrent!=true)return;
    _sportsReminderBusy=true;
    try{
      final channel=await checkVisionDiscoverReminders(context);
      if(channel==null||!mounted||!_isTabVisible||_openingLive||_footballPresentationFrozen||VisionFootballCenter.isOpen||ModalRoute.of(context)?.isCurrent!=true)return;
      _openingLive=true;
      try{
        _leaveLiveRow();
        if(mounted)setState(()=>_openingLiveChannel=channel);
        await WidgetsBinding.instance.endOfFrame;
        await waitVisionDiscoverPreviewClosed();
        if(mounted)await openVisionDiscoverChannel(context,channel);
      }finally{_openingLive=false;_openingLiveChannel=null;if(mounted)setState((){});}
      if(mounted){await _loadSportsRow();_tvBrowseRailKey.currentState?.requestFocus();}
    }finally{_sportsReminderBusy=false;}
  }

  List<VisionDiscoverChannel> _liveChannels = [];
  List<MediaItem> _liveItems = [];
  VisionDiscoverChannel? _liveSelected;
  bool _liveTransition = false;
  bool _liveAuto = true, _livePlaying = false, _liveProgramme = true;
  bool _openingLive = false;
  VisionDiscoverChannel? _openingLiveChannel;
  int _liveLoadGeneration = 0;
  int _liveFocusGeneration = 0;
  Timer? _liveRefreshTimer;
  bool _liveDisposed = false;
  bool _restoringLiveReturn=false;
  String? _preparedLiveReturn;
  void _prioritizeLiveReturn(){
    // The first entry may still have the startup presentation and focus
    // callbacks queued. An explicit IPTV handoff supersedes both forever
    // for this Discover instance, not only until its return token is consumed.
    _continueCycleUsedThisLaunch=true;
    _stopContinueCycle();
    _spotlight.cancelPendingSelection();
    _pendingTvBrowseRailFocus=false;
    _railClaimGeneration++;
  }
  void _acceptLiveReturnFocus(){
    _prioritizeLiveReturn();
    _liveReturnClaimedInitialFocus=true;
    _initialLoadComplete=true;
  }
  Future<bool> _prepareLiveReturn(String id)async{
    if(!mounted||_liveDisposed)return false;
    _prioritizeLiveReturn();
    // Use the existing row first: do not wait for EPG/database refresh.
    if(!_liveChannels.any((c)=>c.id==id))await _loadLiveRow();
    if(!mounted||visionDiscoverReturnId!=id)return false;
    final index=_liveChannels.indexWhere((c)=>c.id==id);
    if(index<0)return false;
    final hub=_tvBrowseHubs.where((h)=>h.id=='discover.iptv').firstOrNull;
    final rail=_tvBrowseRailKey.currentState;
    if(hub==null||rail==null)return false;
    _preparedLiveReturn=id;
    _pendingTvBrowseRailFocus=false;
    ++_liveFocusGeneration;
    if(!rail.prepareItemFocus(hub,_liveItems[index])){_preparedLiveReturn=null;return false;}
    _acceptLiveReturnFocus();
    setState((){_stopFootball();_liveSelected=_liveChannels[index];_recordingSelected=null;_sportsSelected=null;_livePlaying=true;_liveTransition=false;});
    // Prepare layout without moving the native video until Discover is visible.
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    return mounted&&_preparedLiveReturn==id;
  }
  Future<bool> _restoreLiveReturn()async{
    final id=visionDiscoverReturnId;
    if(id==null||!mounted||!_isTabVisible||_liveDisposed||_openingLive||_restoringLiveReturn)return false;
    _restoringLiveReturn=true;
    _prioritizeLiveReturn();
    try{
      if(_preparedLiveReturn==id){
        _acceptLiveReturnFocus();
        setState(()=>_preparedLiveReturn=null);
        _pendingTvBrowseRailFocus=false;
        _tvBrowseRailKey.currentState?.requestFocus();
        consumeVisionDiscoverReturn(id);
        return true;
      }
      await SeriesAmbienceSession.stopForPlayback();
      await PlexTrailerPreview.stop();
      for(var attempt=0;attempt<30;attempt++){
        if(!mounted||!_isTabVisible||_liveDisposed||visionDiscoverReturnId!=id)return false;
        await _loadLiveRow();
        if(!mounted||!_isTabVisible||_liveDisposed||visionDiscoverReturnId!=id)return false;
        final index=_liveChannels.indexWhere((c)=>c.id==id);
        if(index>=0&&ModalRoute.of(context)?.isCurrent==true){
          final hubs=_tvBrowseHubs;
          final hub=hubs.where((h)=>h.id=='discover.iptv').firstOrNull;
          final rail=_tvBrowseRailKey.currentState;
          if(hub!=null&&rail!=null){
            ++_liveFocusGeneration;
            _pendingTvBrowseRailFocus=false;
            setState((){_stopFootball();_liveSelected=_liveChannels[index];_recordingSelected=null;_sportsSelected=null;_livePlaying=true;_liveTransition=false;});
            if(!rail.prepareItemFocus(hub,_liveItems[index]))continue;
            _acceptLiveReturnFocus();
            rail.requestFocus();
            consumeVisionDiscoverReturn(id);
            return true;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds:100));
      }
      if(visionDiscoverReturnId==id)await discardVisionDiscoverHandoff();
      return false;
    }finally{_restoringLiveReturn=false;}
  }

  Future<void> _loadLiveRow() async {
    if(!mounted||_liveDisposed||_footballPresentationFrozen)return;
    final generation = ++_liveLoadGeneration;
    try {
      unawaited(_loadSportsRow());
      final auto = await visionDiscoverAuto();
      final programme=await visionDiscoverProgramme();
      final channels = await loadVisionDiscoverChannels();
      if (!mounted || _liveDisposed || _footballPresentationFrozen || generation != _liveLoadGeneration) return;
      if (_liveAuto != auto) setState(() { _liveAuto = auto; if(_sportsSelected==null)_livePlaying = auto; });
      final old = _liveChannels;
      if (_liveProgramme==programme && old.length == channels.length && List.generate(old.length, (i) => old[i].id == channels[i].id && old[i].name == channels[i].name && old[i].logo == channels[i].logo && old[i].programme == channels[i].programme && old[i].description == channels[i].description && old[i].schedule == channels[i].schedule && old[i].poster == channels[i].poster && old[i].subtitle == channels[i].subtitle && old[i].start == channels[i].start && old[i].stop == channels[i].stop).every((v) => v)) return;
      if (_liveSelected != null && !channels.any((c) => c.id == _liveSelected!.id)) _leaveLiveRow();
      setState(() {
        _liveProgramme=programme;
        _liveChannels = channels;
        if (_liveSelected != null) { for (final c in channels) { if (c.id == _liveSelected!.id) { _liveSelected = c; break; } } }
        _liveItems = [for (final c in channels) MediaItem.plex(id: 'iptv:${c.id}', kind: MediaKind.episode, title: c.name, thumbPath: c.logo, summary: epgPlainText(c.description), tagline: programme?epgPlainText(c.programme):null, durationMs: programme?c.start?.millisecondsSinceEpoch:null, viewOffsetMs: programme?c.stop?.millisecondsSinceEpoch:null)];
        _tvBrowseHubsCache = null;
      });
    } catch (_) {}
  }
  void _liveRowChanged() { if (PlatformDetector.isTV()) {unawaited(_loadLiveRow());unawaited(_loadRecordingRow(network:true));} }
  void _leaveLiveRow() {
    if(_preparedLiveReturn!=null&&visionDiscoverReturnId==_preparedLiveReturn)return;
    if (_liveDisposed || !mounted || (_liveSelected == null && _recordingSelected==null && _sportsSelected==null && !_liveTransition)) return;
    final generation = ++_liveFocusGeneration;
    setState(() { _stopFootball(); _liveSelected = null; _recordingSelected=null; _sportsSelected=null; _livePlaying = false; _liveTransition = true; });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await waitVisionDiscoverPreviewClosed();
      if (mounted && !_liveDisposed && generation == _liveFocusGeneration) setState(() => _liveTransition = false);
    });
  }
  void _focusLiveOrMedia(MediaItem item) {
    if(VisionFootballCenter.isOpen||_footballPresentationFrozen||_openingLive||_preparedLiveReturn!=null||_restoringLiveReturn)return;
    final si=_sportsItems.indexWhere((i)=>i.id==item.id);
    if(si>=0){
      if(!_isTabVisible||_liveDisposed||_tvBrowseRailKey.currentState?.hasRailFocus!=true||ModalRoute.of(context)?.isCurrent!=true)return;
      final event=_sports[si];
      if(_sportsSelected?.id==event.id){_startFootball(event);return;}
      ++_liveFocusGeneration;
      setState((){_stopFootball();_sportsSelected=event;_recordingSelected=null;if(_liveSelected==null||!_livePlaying){_liveSelected=null;_livePlaying=false;}_liveTransition=false;});
      _startFootball(event);
      unawaited(PlexTrailerPreview.stop());unawaited(SeriesAmbienceSession.stopForPlayback());return;
    }
    final ri=_recordingItems.indexWhere((i)=>i.id==item.id);
    if(ri>=0){if(_openingLive||!_isTabVisible||_liveDisposed||_tvBrowseRailKey.currentState?.hasRailFocus!=true||ModalRoute.of(context)?.isCurrent!=true)return;final r=_recordings[ri];if(_recordingSelected?.id==r.id)return;unawaited(SeriesAmbienceSession.stopForPlayback());++_liveFocusGeneration;setState((){_stopFootball();_liveSelected=null;_recordingSelected=r;_sportsSelected=null;_livePlaying=_liveAuto;_liveTransition=false;});unawaited(PlexTrailerPreview.stop());return;}
    final index = _liveItems.indexWhere((i) => i.id == item.id);
    if (index < 0) { _leaveLiveRow(); _setSpotlightItem(item); return; }
    if (_openingLive || _restoringLiveReturn || !_isTabVisible || _liveDisposed || _tvBrowseRailKey.currentState?.hasRailFocus != true || ModalRoute.of(context)?.isCurrent != true) return;
    final channel = _liveChannels[index];
    if (_liveSelected?.id == channel.id) {
      if(_sportsSelected!=null){setState((){_stopFootball();_sportsSelected=null;});}
      return;
    }
    unawaited(SeriesAmbienceSession.stopForPlayback());
    ++_liveFocusGeneration;
    setState(() { _stopFootball(); _liveSelected = channel; _recordingSelected=null; _sportsSelected=null; _livePlaying = _liveAuto; _liveTransition = false; });
    unawaited(PlexTrailerPreview.stop());
  }
  Future<bool> _activateLiveItem(MediaItem item) async {
    final index = _liveItems.indexWhere((i) => i.id == item.id);
    if (index < 0) return false;
    if (_openingLive) return true;
    final channel = _liveChannels[index];
    if (!_liveAuto && (!_livePlaying || _liveSelected?.id != channel.id)) {
      setState(() { _liveSelected = channel; _livePlaying = true; });
      return true;
    }
    _openingLive = true;
    try {
      await transferVisionDiscoverToFullscreen(channel.id);
      if (!mounted) return true;
      // Retire the preview widget as before, but retain the channel artwork
      // rather than exposing the previously selected Plex title.
      _openingLiveChannel = channel;
      _leaveLiveRow();
      if (mounted) setState(() {});
      await WidgetsBinding.instance.endOfFrame;
      await waitVisionDiscoverPreviewClosed();
      if (mounted) await openVisionDiscoverChannel(context, channel);
    } finally {
      _openingLive = false;
      _openingLiveChannel = null;
      if (mounted) setState(() {});
    }
    if (mounted && !_liveDisposed) { if(await _restoreLiveReturn())return true; await _loadLiveRow(); if (mounted) { _tvBrowseRailKey.currentState?.requestFocus(); WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && !_liveDisposed) _tvBrowseRailKey.currentState?.requestFocus(); }); } }
    return true;
  }
  bool _returnFromSportsToLive(){
    final playing=_liveSelected;
    if(!mounted||_sportsSelected==null||playing==null||!_livePlaying)return false;
    final index=_liveChannels.indexWhere((c)=>c.id==playing.id);
    final hub=_tvBrowseHubs.where((h)=>h.id=='discover.iptv').firstOrNull;
    final rail=_tvBrowseRailKey.currentState;
    if(index<0||hub==null||rail==null)return false;
    if(!rail.prepareItemFocus(hub,_liveItems[index]))return false;
    setState((){_stopFootball();_sportsSelected=null;});
    rail.requestFocus();return true;
  }
  VisionGoalContext? _goalDiscoverContext(){
    if(!_isTabVisible||_liveDisposed)return null;
    if(_openingLive||_restoringLiveReturn||_preparedLiveReturn!=null||VisionFootballCenter.isOpen||_footballPresentationFrozen||_recordingSelected!=null&&_livePlaying)return const VisionGoalContext.blocked();
    final c=_liveSelected;
    if(c==null||!_livePlaying)return const VisionGoalContext('discover');
    return VisionGoalContext('discover',requiresViewing:true,viewing:visionGoalViewingForDiscover(c));
  }
  bool get _canReturnFromSports=>_sportsSelected!=null&&_liveSelected!=null&&_livePlaying;
  void _discoverRailBack(){if(!_returnFromSportsToLive())_navigateToSidebar();}
  Widget _liveSpotlight(VisionDiscoverChannel channel, {bool showPreview = true,VisionDiscoverSport? sport}) {
    // Keep the same Positioned slot, widget type and channel key across
    // Live and Sports selections so the native preview is never disposed.
    final previewChannel=sport!=null&&_livePlaying?_liveSelected:showPreview&&_livePlaying?channel:null;
    final artwork = channel.poster.isNotEmpty ? channel.poster : channel.logo;
    return AmbientSpotlightTint(item: MediaItem.plex(id: 'iptv-art:${channel.id}:$artwork', kind: MediaKind.episode, thumbPath: artwork, artPath: artwork), client: null, allowNetwork: true, localArtworkPathResolver: null, childBuilder: (context) => LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth, height = constraints.maxHeight;
      final videoWidth = math.min(width * .40, height * .345 * 16 / 9);
      final videoHeight = videoWidth * 9 / 16;
      final sidebar = MainScreenFocusScope.foregroundLeftOf(context);
      final infoLeft = sidebar + width * .022;
      final videoRight = width * .025;
      final infoWidth = (width - videoRight - videoWidth - infoLeft - width * .025).clamp(0.0, double.infinity).toDouble();
      final videoTop = height * .105;
      final infoTop = height * .035;
      final score=sport!=null&&_footballEventId==sport.id&&(_footballTest||sport.live)?_footballScore:null;
      return Stack(children: [
        Positioned(top: infoTop, left: infoLeft, width: infoWidth, height: height * .415,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if(sport==null)
              SizedBox(height: math.min(65.0, height * .12), child: channel.logo.startsWith('http')
                ? Image.network(channel.logo, fit: BoxFit.contain, errorBuilder: (_, __, ___) => Text(channel.name, style: const TextStyle(color: Colors.white, fontSize: 24)))
                : Text(channel.name, style: const TextStyle(color: Colors.white, fontSize: 24)))
            else
              SizedBox(height:math.min(65.0,height*.12),child:Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
                ConstrainedBox(constraints:BoxConstraints(maxWidth:math.min(145.0,infoWidth*.30)),child:sport.sourceLogo.startsWith('http')
                  ? Image.network(sport.sourceLogo,fit:BoxFit.contain,errorBuilder:(_,__,___)=>Text(sport.sourceName,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.w600)))
                  : Text(sport.sourceName,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.w600))),
                const SizedBox(width:10),
                if(sport.favorite)...[const Icon(Icons.star,color:Colors.amber,size:21),const SizedBox(width:6)],
                if(sport.sourceCount>1)...[const Icon(Icons.link,color:Color(0xFF90CAF9),size:21),const SizedBox(width:4),Text('${sport.sourceCount}',style:const TextStyle(color:Color(0xFF90CAF9),fontSize:13,fontWeight:FontWeight.w600)),const SizedBox(width:9)],
                Expanded(child:Text('${sport.sourceList} / ${sport.sourceGroup}',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Color(0xFF90CAF9),fontSize:13,height:1.2))),
              ])),
            const SizedBox(height: 8),
            EpgColorText(sport==null?channel.programme:_sportTitle(sport), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
            if(score!=null)...[
              const SizedBox(height:4),
              Expanded(child:_footballPanel(score)),
            ]else...[
              if (channel.schedule.isNotEmpty) Text(channel.schedule, style: const TextStyle(color: Color(0xFF90CAF9), fontSize: 13)),
              if (channel.subtitle.isNotEmpty) EpgColorText(channel.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
              const SizedBox(height: 8),
              Flexible(child: LayoutBuilder(builder: (context, bounds) {
                final lines=(bounds.maxHeight/19.0).floor().clamp(1,5).toInt();
                return EpgColorText(channel.description,maxLines:lines,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:14,height:19/14));
              })),
            ],
          ])),
        Positioned(top: videoTop, right: videoRight, width: videoWidth, height: videoHeight,
          child: previewChannel!=null ? VisionDiscoverPreview(key: ValueKey(previewChannel.id), channel: previewChannel,visible:_isTabVisible&&_preparedLiveReturn==null&&!_openingLive) : VisionDiscoverPoster(channel: channel)),
      ]);
    }));
  }

  List<MediaHub>? _tvBrowseHubsCache;
  (List<MediaItem>, List<MediaHub>, bool, String)? _tvBrowseHubsCacheKey;

  List<MediaHub> get _tvBrowseHubs {
    final key = (_onDeck, _hubs, _hasMoreContinueWatching, t.discover.continueWatching);
    if (_tvBrowseHubsCache != null && key == _tvBrowseHubsCacheKey) return _tvBrowseHubsCache!;
    final hubs = <MediaHub>[];
    if (_onDeck.isNotEmpty) {
      hubs.add(_continueWatchingHub);
    }
    hubs.addAll(_hubs.where((hub) => hub.items.isNotEmpty));
    if (_liveItems.isNotEmpty) hubs.add(MediaHub(id: 'discover.iptv', title: 'TV en vivo (Favoritos)', type: 'episode', size: _liveItems.length, more: false, items: _liveItems));
    if(_sportsItems.isNotEmpty)hubs.add(MediaHub(id:'discover.sports',title:_sportsDays==1?'Deportes hoy':'Próximos eventos deportivos',type:'movie',size:_sportsItems.length,more:false,items:_sportsItems));
    if(_recordingItems.isNotEmpty)hubs.add(MediaHub(id:'discover.recordings',title:'Grabaciones',type:'movie',size:_recordingItems.length,more:false,items:_recordingItems));
    _tvBrowseHubsCache = hubs;
    _tvBrowseHubsCacheKey = key;
    return hubs;
  }

  /// The synthesized Continue Watching row, rendered ahead of the backend hubs
  /// on both the mobile list and the TV rail.
  MediaHub get _continueWatchingHub => MediaHub(
    id: 'continue_watching',
    title: t.discover.continueWatching,
    type: 'mixed',
    identifier: '_continue_watching_',
    size: _onDeck.length + (_hasMoreContinueWatching ? 1 : 0),
    more: _hasMoreContinueWatching,
    items: _onDeck,
  );

  void _setSpotlightItem(MediaItem item) {
    if(VisionFootballCenter.isOpen||_footballPresentationFrozen)return;
    _spotlight.select(item);
    _ensureHeroFormatMetadata(item);
    _ensureRecentShowDetails(item);
  }

  Widget? _buildTvSpotlightFormatMetadata(MediaItem? item) {
    if (!SettingsService.instance.read(SettingsService.showHeroFormatBadges)) return null;
    if (item == null || (item.kind != MediaKind.movie && item.kind != MediaKind.episode)) return null;
    if (item is PlexMediaItem && item.subtype == 'clip') return null;
    final metadata = _heroFormatMetadata[item.globalKey];
    if (metadata == null) return null;
    final formatItem = metadata.item;
    final versionIndex = metadata.mediaIndex;
    final videoLabels = buildMediaVideoLabels(formatItem, versionIndex: versionIndex);
    return _buildHeroLogoLine(
      isTv: true,
      is4K: _heroIs4K(videoLabels),
      isFullHd: videoLabels.any((label) => RegExp(r'1080p|Full HD', caseSensitive: false).hasMatch(label)),
      audio: _heroMovieAudioBadge(formatItem, metadata.source),
      dolbyVision: _heroMovieHasDolbyVision(formatItem, versionIndex),
      hdr10Plus: _heroMovieHasHdr10Plus(formatItem, versionIndex),
      hdr10: _heroMovieHasHdr10(formatItem, versionIndex),
      spanishForced: _heroHasSelectedSpanishForcedSubtitle(formatItem, metadata.source),
    );
  }

  void _openSynopsisPanel(MediaItem item) {
    item = _resolveRecentShowMetadata(item);
    if (!mounted) return;
    if (_synopsisScrollController.hasClients) _synopsisScrollController.jumpTo(0);
    setState(() => _synopsisPanelItem = item);
    // Request focus only after the panel has entered the widget tree. Relying
    // on autofocus here is timing-sensitive when the rail owns a locked focus
    // node and the panel is inserted into an already-mounted Stack.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _synopsisPanelItem == item && _synopsisFocusNode.canRequestFocus) {
        _synopsisFocusNode.requestFocus();
      }
    });
  }

  void _closeSynopsisPanel() {
    if (!mounted || _synopsisPanelItem == null) return;
    setState(() => _synopsisPanelItem = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _tvBrowseRailKey.currentState?.requestFocus();
    });
  }

  KeyEventResult _handleSynopsisPanelKeyEvent(FocusNode node, KeyEvent event) {
    final backResult = handleBackKeyAction(event, _closeSynopsisPanel);
    if (backResult != KeyEventResult.ignored) return backResult;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;

    final position = _synopsisScrollController.hasClients
        ? _synopsisScrollController.position
        : null;
    if (event.logicalKey.isUpKey || event.logicalKey.isDownKey) {
      if (position != null) {
        final direction = event.logicalKey.isDownKey ? 1.0 : -1.0;
        final target = (position.pixels + direction * position.viewportDimension * 0.68)
            .clamp(0.0, position.maxScrollExtent)
            .toDouble();
        _synopsisScrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        );
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey.isLeftKey || event.logicalKey.isRightKey) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildSynopsisPanel(MediaItem item) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final scale = TvLayoutConstants.scaleOf(context);
    final title = item.grandparentTitle ?? item.displayTitle;
    final hideSpoiler = SettingsService.instance.read(SettingsService.hideSpoilers) && item.shouldHideSpoiler;
    final summary = hideSpoiler ? t.messages.noDescriptionAvailable : item.summary;
    final width = MediaQuery.sizeOf(context).width;
    final height = MediaQuery.sizeOf(context).height;

    return Positioned.fill(
      child: Focus(
        focusNode: _synopsisFocusNode,
        onKeyEvent: _handleSynopsisPanelKeyEvent,
        child: ColoredBox(
          color: Colors.black.withValues(alpha: 0.76),
          child: Center(
            child: Container(
              width: math.min(width * 0.86, 1320.0 * scale),
              height: height * 0.78,
              padding: EdgeInsets.all(30 * scale),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                borderRadius: BorderRadius.circular(22 * scale),
                border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.65)),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.42), blurRadius: 34, spreadRadius: 4)],
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: math.min(width * 0.23, 300.0 * scale),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14 * scale),
                      child: OptimizedMediaImage.poster(
                        client: _getMediaClientForItem(item),
                        imagePath: item.thumbPath,
                        fit: BoxFit.contain,
                        fallbackIcon: Symbols.movie_rounded,
                      ),
                    ),
                  ),
                  SizedBox(width: 34 * scale),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            color: colorScheme.onSurface,
                            fontWeight: FontWeight.w800,
                            fontSize: 30 * scale,
                          ),
                        ),
                        if (item.year != null) ...[
                          SizedBox(height: 8 * scale),
                          Text(
                            item.year.toString(),
                            style: theme.textTheme.titleMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                        ],
                        SizedBox(height: 22 * scale),
                        Expanded(
                          child: Scrollbar(
                            controller: _synopsisScrollController,
                            thumbVisibility: true,
                            child: SingleChildScrollView(
                              controller: _synopsisScrollController,
                              padding: EdgeInsets.only(right: 18 * scale, bottom: 8 * scale),
                              child: Text(
                                summary?.isNotEmpty == true ? summary! : t.messages.noDescriptionAvailable,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: colorScheme.onSurface.withValues(alpha: 0.9),
                                  fontSize: 21 * scale,
                                  height: 1.55,
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(height: 12 * scale),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            'BACK',
                            style: theme.textTheme.labelLarge?.copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _onCatalogLibrariesChanged() => unawaited(_refreshCatalogHubs(force: true));

  void _onCatalogContentChanged() {
    _catalogChangeDebounce?.cancel();
    _catalogChangeDebounce = Timer(const Duration(seconds: 2), () {
      if (mounted) unawaited(_refreshCatalogHubs(force: true));
    });
  }

  void _refreshCatalogIfDue() {
    final last = _lastCatalogRefresh;
    if (last == null || DateTime.now().difference(last) >= _catalogRefreshInterval) {
      unawaited(_refreshCatalogHubs(force: true));
    }
  }

  /// Reconcile an edited or otherwise changed item in both backend-provided
  /// Discover hubs and the locally synthesized complete library shelves.
  /// Those shelves own their item lists, so DiscoverProvider.updateItem alone
  /// cannot refresh their artwork after MetadataEditScreen returns.
  Future<void> _refreshDiscoverItem(MediaItem source) async {
    _invalidateHeroFormatMetadata();
    await _discover.updateItem(source);
    if (!mounted || source.serverId == null) return;
    final globalKey = source.globalKey;
    final isCatalogItem = _catalogHubs.any(
      (hub) => hub.items.any((item) => item.globalKey == globalKey),
    );
    if (!isCatalogItem) return;

    try {
      final client = context.tryGetMediaClientForServer(ServerId(source.serverId!));
      final updated = await client?.fetchItem(source.id);
      if (!mounted || updated == null) return;

      final refreshed = updated.copyWith(
        serverId: source.serverId ?? updated.serverId,
        serverName: source.serverName ?? updated.serverName,
        libraryId: updated.libraryId ?? source.libraryId,
      );
      final changed = _catalogHubs.any((hub) => hub.items.any((item) => item.globalKey == globalKey));
      if (!changed) return;
      final nextHubs = <MediaHub>[
        for (final hub in _catalogHubs)
          hub.copyWith(
            items: [
              for (final item in hub.items)
                if (item.globalKey == globalKey) refreshed else item,
            ],
          ),
      ];

      setState(() {
        _catalogHubs = nextHubs;
        _combinedHubsCache = null;
        _updateHubKeys();
      });
    } catch (error, stackTrace) {
      appLogger.w(
        'Discover: failed to refresh edited catalog item ${source.displayTitle}',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Add one complete, paginated movie catalog and one series catalog to
  /// Discover. Each catalog can span several libraries and servers; its
  /// global offsets are translated into the corresponding per-library page.
  Future<void> _refreshCatalogHubs({bool force = false}) async {
    await _hiddenLibrariesProvider.ensureInitialized();
    if (!mounted) return;

    final hiddenKeys = _hiddenLibrariesProvider.hiddenLibraryKeys;
    final libraries = _librariesProvider.libraries
        .where((library) =>
            (library.kind == MediaKind.movie || library.kind == MediaKind.show) &&
            !hiddenKeys.contains(library.globalKey))
        .toList();
    final signature = libraries
        .map((library) => '${library.globalKey}:${library.kind.name}:${library.title}')
        .join('|');
    if (signature == _catalogLoadingSignature) return;
    if (!force && signature == _catalogLibrariesSignature) return;

    _catalogLoadingSignature = signature;
    final generation = ++_catalogLoadGeneration;
    final grouped = <MediaKind, List<MediaLibrary>>{
      MediaKind.movie: [],
      MediaKind.show: [],
    };
    for (final library in libraries) {
      grouped[library.kind]!.add(library);
    }

    final nextHubs = <MediaHub>[];
    final nextLoaders = <String, LibraryPageLoader<MediaItem>>{};
    for (final kind in [MediaKind.movie, MediaKind.show]) {
      final sourceResults = await Future.wait(grouped[kind]!.map((library) async {
        final serverId = library.serverId;
        final client = context.tryGetMediaClientForServer(
          serverId == null ? null : ServerId(serverId),
        );
        if (client == null) return null;
        try {
          final page = await client.fetchLibraryPagedContent(
            library.id,
            query: LibraryQuery(
              kind: kind,
              offset: 0,
              limit: 20,
              sort: kind == MediaKind.show ? const LibrarySort(field: 'episode.addedAt') : null,
            ),
            libraryKind: kind,
          );
          return _DiscoverCatalogSource(
            library: library,
            client: client,
            totalCount: page.totalCount > page.items.length ? page.totalCount : page.items.length,
            previewItems: page.items,
          );
        } catch (error, stackTrace) {
          appLogger.w(
            'Discover: failed to load ${kind.id} catalog preview from ${library.title}',
            error: error,
            stackTrace: stackTrace,
          );
          return null;
        }
      }));

      final sources = sourceResults.whereType<_DiscoverCatalogSource>().toList();
      final totalCount = sources.fold<int>(0, (sum, source) => sum + source.totalCount);
      final previewItems = sources.expand((source) => source.previewItems).take(20).toList();
      if (totalCount == 0 || previewItems.isEmpty) continue;

      final hubId = 'discover.all.${kind.id}';
      nextHubs.add(MediaHub(
        id: hubId,
        identifier: hubId,
        title: kind == MediaKind.movie ? 'Todas mis Películas' : 'Todas mis Series',
        type: kind.id,
        size: totalCount,
        // The complete catalog is appended to this horizontal shelf in the
        // background. Do not expose the generic View All poster grid.
        more: false,
        items: previewItems,
      ));

      nextLoaders[hubId] = (start, size, abort) async {
        final end = start + size;
        var libraryBase = 0;
        final pageItems = <MediaItem>[];
        for (final source in sources) {
          abort?.throwIfAborted();
          final libraryEnd = libraryBase + source.totalCount;
          final overlapStart = start > libraryBase ? start : libraryBase;
          final overlapEnd = end < libraryEnd ? end : libraryEnd;
          if (overlapStart < overlapEnd) {
            final localOffset = overlapStart - libraryBase;
            final localLimit = overlapEnd - overlapStart;
            final page = await source.client.fetchLibraryPagedContent(
              source.library.id,
              query: LibraryQuery(
                kind: kind,
                offset: localOffset,
                limit: localLimit,
                sort: kind == MediaKind.show ? const LibrarySort(field: 'episode.addedAt') : null,
              ),
              libraryKind: kind,
              abort: abort,
            );
            pageItems.addAll(page.items);
          }
          libraryBase = libraryEnd;
          if (libraryBase >= end) break;
        }
        return LibraryPage<MediaItem>(
          items: pageItems,
          totalCount: totalCount,
          offset: start,
        );
      };
    }

    if (!mounted || generation != _catalogLoadGeneration) return;
    _catalogLibrariesSignature = signature;
    _lastCatalogRefresh = DateTime.now();
    _catalogLoadingSignature = null;
    setState(() {
      _catalogHubs = nextHubs;
      _catalogPageLoaders = nextLoaders;
      _combinedHubsCache = null;
      _updateHubKeys();
    });
    if (!_initialLoadComplete && PlatformDetector.isTV() && _catalogHubs.isNotEmpty) {
      _initialLoadComplete = true;
      _focusTvBrowseRailWhenReady(initial: true);
    }

    // Keep filling each horizontal shelf until every real library item is
    // present. Cards are appended progressively, so the user can already
    // browse and open details while the remaining pages are fetched.
    for (final hub in _catalogHubs) {
      final loader = _catalogPageLoaders[hub.id];
      if (loader != null && hub.items.length < hub.size) {
        unawaited(_loadCatalogShelfCompletely(hub, loader, generation));
      }
    }
  }

  Future<void> _loadCatalogShelfCompletely(
    MediaHub initialHub,
    LibraryPageLoader<MediaItem> loader,
    int generation,
  ) async {
    final items = List<MediaItem>.of(initialHub.items);
    final seenKeys = items.map((item) => item.globalKey).toSet();
    while (items.length < initialHub.size) {
      if (!mounted || generation != _catalogLoadGeneration) return;
      final requested = math.min(100, initialHub.size - items.length).toInt();
      try {
        final page = await loader(items.length, requested, null);
        if (!mounted || generation != _catalogLoadGeneration) return;
        if (page.items.isEmpty) break;
        var added = 0;
        for (final item in page.items) {
          if (seenKeys.add(item.globalKey)) {
            items.add(item);
            added++;
          }
        }
        if (added == 0) break;

        final updatedItems = List<MediaItem>.of(items);
        setState(() {
          _catalogHubs = [
            for (final hub in _catalogHubs)
              if (hub.id == initialHub.id)
                hub.copyWith(items: updatedItems, size: initialHub.size)
              else
                hub,
          ];
          _combinedHubsCache = null;
          // Page additions only change the items in an existing shelf.
          // Hub identities and order are unchanged, so rebuilding all
          // GlobalKey mappings on every 100-item page is unnecessary.
          // _updateHubKeys() still runs when shelves are initially replaced.
        });
      } catch (error, stackTrace) {
        appLogger.w(
          'Discover: failed to finish ${initialHub.type} catalog shelf',
          error: error,
          stackTrace: stackTrace,
        );
        break;
      }
    }
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  }

  void _focusTopActions() {
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final actionBar = _actionBarKey.currentState;
    if (actionBar != null) {
      actionBar.requestFocusOnFirst();
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      _actionBarKey.currentState?.requestFocusOnFirst();
    });
  }

  void _focusTopBoundary() {
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    if (PlatformDetector.isTV()) {
      _focusTopActions();
    } else if (_isHeroSectionVisible) {
      _heroFocusNode.requestFocus();
    } else {
      _focusTopActions();
    }
    _scrollToTop();
  }

  void _focusContentFromAppBar() {
    if (PlatformDetector.isTV()) {
      _focusTvBrowseRailWhenReady(immediate: true);
      return;
    }

    if (_isHeroSectionVisible) {
      _heroFocusNode.requestFocus();
      return;
    }

    final keys = _allHubKeys;
    if (keys.isNotEmpty) {
      keys.first.currentState?.requestFocusFromMemory();
    }
  }

  void _focusTvBrowseRailWhenReady({bool immediate = false, bool initial = false}) {
    if (!PlatformDetector.isTV()||VisionFootballCenter.isOpen||_footballPresentationFrozen) return;
    if(visionDiscoverReturnId!=null||_preparedLiveReturn!=null||_restoringLiveReturn||(initial&&_liveReturnClaimedInitialFocus)){_pendingTvBrowseRailFocus=false;return;}
    if (!_isTabVisible || !(ModalRoute.of(context)?.isCurrent ?? false)) {
      _pendingTvBrowseRailFocus = false;
      return;
    }

    final claimGeneration=++_railClaimGeneration;
    _pendingTvBrowseRailFocus = true;
    _pendingTvBrowseRailFocusIsInitial = initial;
    _railClaimFocusOrigin = FocusManager.instance.primaryFocus;
    if (immediate && _tvBrowseHubs.isNotEmpty) {
      final rail = _tvBrowseRailKey.currentState;
      if (rail != null) {
        _claimTvBrowseRail(rail);
        return;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted||claimGeneration!=_railClaimGeneration||!_pendingTvBrowseRailFocus) return;
      if (visionDiscoverReturnId!=null||_preparedLiveReturn!=null||_restoringLiveReturn||(initial&&_liveReturnClaimedInitialFocus)||VisionFootballCenter.isOpen||_footballPresentationFrozen||!_isTabVisible || !(ModalRoute.of(context)?.isCurrent ?? false)) {
        _pendingTvBrowseRailFocus = false;
        return;
      }
      if (_tvBrowseHubs.isEmpty) return;
      final rail = _tvBrowseRailKey.currentState;
      if (rail == null) return;
      _claimTvBrowseRail(rail);
    });
  }

  void _claimTvBrowseRail(TvBrowseRailState rail) {
    if(!_pendingTvBrowseRailFocus)return;
    _pendingTvBrowseRailFocus = false;
    if(VisionFootballCenter.isOpen||_footballPresentationFrozen||visionDiscoverReturnId!=null||_preparedLiveReturn!=null||_restoringLiveReturn||(_pendingTvBrowseRailFocusIsInitial&&_liveReturnClaimedInitialFocus))return;
    if (_pendingTvBrowseRailFocusIsInitial) {
      rail.requestInitialFocus();
    } else {
      rail.requestFocus();
    }
  }

  /// A rail-focus request stays armed while the rail has no hubs to focus
  /// (empty first load), so hubs landing later still receive it. It must not
  /// outlive the user's own navigation: hubs arriving minutes later would
  /// yank the remote off a sidebar item the user has since moved to.
  ///
  /// Where focus *sits* cannot tell those apart — MainScreen hands a tab over
  /// while focus is still on the sidebar item that selected it, and that
  /// request is as live as one made from a bare scope. What distinguishes a
  /// stale claim is that focus *moved* after the request was armed and now
  /// rests on a control off this screen. A bare scope — MainScreen's content
  /// scope before any child has focus — is "nowhere yet", not a destination.
  bool get _railClaimAbandoned {
    final node = FocusManager.instance.primaryFocus;
    if (identical(node, _railClaimFocusOrigin)) return false;
    final focusContext = node?.context;
    if (node == null || node is FocusScopeNode || focusContext == null) return false;
    return !identical(focusContext.findAncestorStateOfType<_DiscoverScreenState>(), this);
  }

  void _applyPendingTvBrowseRailFocus() {
    if (!_pendingTvBrowseRailFocus) return;
    if (_railClaimAbandoned) {
      _pendingTvBrowseRailFocus = false;
      return;
    }
    _focusTvBrowseRailWhenReady(initial: _pendingTvBrowseRailFocusIsInitial);
  }

  /// Handle vertical navigation between hubs
  /// Returns true if the navigation was handled
  bool _handleVerticalNavigation(int hubIndex, bool isUp) {
    final keys = _allHubKeys;
    return navigateVerticalHubRows(
      hubCount: keys.length,
      hubIndex: hubIndex,
      isUp: isUp,
      onTopBoundary: _focusTopBoundary,
      requestFocus: (targetIndex) {
        keys[targetIndex].currentState?.requestFocusFromMemory();
      },
    );
  }

  void _navigateToSidebar() {
    // Leaving Discover's posters for the sidebar is not a route handoff.
    // Stop immediately; keep the shared session's three-second grace period
    // intact for Discover <-> movie detail navigation.
    _leaveLiveRow();
    if (PlatformDetector.isTV()) unawaited(PlexTrailerPreview.stop());
    MainScreenFocusScope.focusSidebarOf(context);
  }

  @override
  void initState() {
    super.initState();
    VisionGoalSurface.register(this,context,30,_goalDiscoverContext);
    WidgetsBinding.instance.addObserver(this);
    if (PlatformDetector.isTV()) {
      unawaited(AmbientArtworkPalette.initialize());
      VisionFootballCenter.visibility.addListener(_footballOverlayChanged);
      visionPrepareDiscoverReturn=_prepareLiveReturn;
      visionDiscoverIptvChanged.addListener(_liveRowChanged);
      visionDiscoverRecordingsChanged.addListener(_recordingRowChanged);
      unawaited(_loadRecordingRow(network:true));
      unawaited(_loadLiveRow());
      _sportsReminderTimer=Timer.periodic(const Duration(seconds:5),(_){_checkSportTitleTransitions();_updateFootballAge();unawaited(_checkSportsReminders());});
      _liveRefreshTimer = Timer.periodic(const Duration(minutes: 1), (_) { if (_isTabVisible) {unawaited(_loadLiveRow());unawaited(_loadRecordingRow(network:true));} });
    }
    _heroFocusNode = FocusNode(debugLabel: 'hero_section');
    _heroFocusNode.addListener(_onHeroFocusChanged);
    _discover = context.read<DiscoverProvider>();
    _seenLoadGeneration = _discover.loadGeneration;
    _discover.addListener(_onDiscoverChanged);
    _librariesProvider = context.read<LibrariesProvider>();
    _hiddenLibrariesProvider = context.read<HiddenLibrariesProvider>();
    _librariesProvider.addListener(_onCatalogLibrariesChanged);
    _hiddenLibrariesProvider.addListener(_onCatalogLibrariesChanged);
    _catalogChangesSubscription = LibraryContentNotifier().stream.listen((_) => _onCatalogContentChanged());
    unawaited(_refreshCatalogHubs());
    _updateHubKeys();
    unawaited(_discover.load());
    _startAutoScroll();
    HardwareKeyboard.instance.addHandler(_onContinueCycleRemoteKey);
    HardwareKeyboard.instance.addHandler(_footballRemoteKey);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStartContinueCycle());
  }

  /// Mirror provider changes into this state's UI concerns: rebuild, apply
  /// pending TV-rail focus, and keep the hero carousel index in sync — a
  /// fresh [DiscoverProvider.load] resets it, a background Continue Watching
  /// refresh only clamps it.
  /// Everything the build reads from the provider (list identities — the
  /// provider replaces lists on change — plus the scalar flags). Notifies
  /// that leave this unchanged (e.g. a watch-state-driven Continue Watching
  /// refresh that found nothing new) skip the setState so the whole screen —
  /// TV rail included — is not rebuilt for nothing.
  (List<MediaItem>, List<MediaHub>, bool, bool, bool, String?) get _renderSignature =>
      (_onDeck, _hubs, _hasMoreContinueWatching, _isLoading, _areHubsLoading, _discover.errorMessage);

  (List<MediaItem>, List<MediaHub>, bool, bool, bool, String?)? _seenRenderSignature;

  void _onDiscoverChanged() {
    if (!mounted) return;
    final generation = _discover.loadGeneration;
    final isNewLoad = generation != _seenLoadGeneration;
    _seenLoadGeneration = generation;
    final heroOutOfBounds = _heroIndex.value >= _onDeck.length;
    final signature = _renderSignature;
    final renderChanged = isNewLoad || heroOutOfBounds || signature != _seenRenderSignature;
    _seenRenderSignature = signature;

    if (renderChanged) {
      setState(() {
        if (isNewLoad || heroOutOfBounds) _heroIndex.value = 0;
        _updateHubKeys();
      });
    }
    _applyPendingTvBrowseRailFocus();
    if (!_continueCycleUsedThisLaunch && _onDeck.length >= 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStartContinueCycle());
    }
    if (_continueCycleActive && _onDeck.length < 2) _stopContinueCycle();

    if ((isNewLoad || heroOutOfBounds) && _heroController.hasClients && _onDeck.isNotEmpty) {
      _heroController.jumpToPage(0);
    }
    // Focus hero when fresh content lands, but only if no modal route is on top
    if (isNewLoad && !PlatformDetector.isTV() && _onDeck.isNotEmpty && (ModalRoute.of(context)?.isCurrent ?? false)) {
      _heroFocusNode.requestFocus();
    }

    // On initial load, focus content so the user doesn't start on the toolbar
    if (!_initialLoadComplete) {
      if (PlatformDetector.isTV() && (_onDeck.isNotEmpty || _hubs.isNotEmpty)) {
        _initialLoadComplete = true;
        _focusTvBrowseRailWhenReady(initial: true);
      } else if (!PlatformDetector.isTV() && _onDeck.isNotEmpty) {
        _initialLoadComplete = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
          if (_heroFocusNode.canRequestFocus) {
            _heroFocusNode.requestFocus();
          }
        });
      }
    }
  }

  void _onHeroFocusChanged() {
    if (!PlatformDetector.isTV()) return;

    if (_heroFocusNode.hasFocus) {
      _heroFocusPausedAutoScroll = true;
      _autoScrollTimer?.cancel();
      _stopIndicatorProgress();
      return;
    }

    if (_heroFocusPausedAutoScroll) {
      _heroFocusPausedAutoScroll = false;
      if (_isTabVisible && !_isAutoScrollPaused) _startAutoScroll();
    }
  }

  /// Handle key events for the hero section.
  KeyEventResult _handleHeroKeyEvent(FocusNode node, KeyEvent event) {
    final backResult = handleBackKeyAction(event, _navigateToSidebar);
    if (backResult != KeyEventResult.ignored) return backResult;

    return dpadKeyHandler(
      onDown: () {
        final keys = _allHubKeys;
        if (keys.isNotEmpty) keys.first.currentState?.requestFocusFromMemory();
      },
      onUp: _focusTopActions,
      onLeft: () {
        if (_heroIndex.value > 0) {
          _heroController.previousPage(duration: tokens(context).slow, curve: Curves.easeInOut);
        } else {
          _navigateToSidebar();
        }
      },
      onRight: () {
        if (_heroIndex.value < _onDeck.length - 1) {
          _heroController.nextPage(duration: tokens(context).slow, curve: Curves.easeInOut);
        }
      },
      onSelect: () {
        final heroIndex = _heroIndex.value;
        if (_onDeck.isNotEmpty && heroIndex < _onDeck.length) {
          navigateToMediaItem(context, _onDeck[heroIndex], playDirectly: true);
        }
      },
    )(node, event);
  }

  @override
  void dispose() {
    _cancelArtworkWarm();
    VisionGoalSurface.unregister(this);
    _liveDisposed = true;
    VisionFootballCenter.visibility.removeListener(_footballOverlayChanged);
    if(visionPrepareDiscoverReturn==_prepareLiveReturn)visionPrepareDiscoverReturn=null;
    visionDiscoverIptvChanged.removeListener(_liveRowChanged);
    visionDiscoverRecordingsChanged.removeListener(_recordingRowChanged);
    _liveRefreshTimer?.cancel();
    _sportsReminderTimer?.cancel();
    _stopFootball();
    HardwareKeyboard.instance.removeHandler(_onContinueCycleRemoteKey);
    HardwareKeyboard.instance.removeHandler(_footballRemoteKey);
    _continueCycleTimer?.cancel();
    _discover.removeListener(_onDiscoverChanged);
    _librariesProvider.removeListener(_onCatalogLibrariesChanged);
    _hiddenLibrariesProvider.removeListener(_onCatalogLibrariesChanged);
    _catalogChangesSubscription?.cancel();
    _catalogChangeDebounce?.cancel();
    _catalogLoadGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    _autoScrollTimer?.cancel();
    _indicatorTimer?.cancel();
    _spotlight.dispose();
    _synopsisScrollController.dispose();
    _synopsisFocusNode.dispose();
    _indicatorProgress.dispose();
    _heroIndex.dispose();
    _heroController.dispose();
    _scrollController.dispose();
    _heroFocusNode.removeListener(_onHeroFocusChanged);
    _heroFocusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Restart auto-scroll only if discover tab is visible
      if (_isTabVisible && !_isAutoScrollPaused) _startAutoScroll();
      // Stale hubs refetch on every resume — cheap timestamp check, and a
      // desktop window-focus gain after hours away should refresh too (#1646).
      _refreshCatalogIfDue();
      final startedFullPass = _discover.refreshIfStale();
      // Refresh continue watching on mobile only
      // (on desktop, "resumed" fires on every window focus gain)
      if (!startedFullPass && (Platform.isIOS || Platform.isAndroid)) {
        unawaited(_discover.refreshContinueWatching());
      }
    } else if (state == AppLifecycleState.inactive || state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _cancelArtworkWarm();
      _leaveLiveRow();
      _stopContinueCycle();
      // Stop animations to prevent scroll state corruption while backgrounded
      _autoScrollTimer?.cancel();
      _stopIndicatorProgress();
    }
  }

  void _startAutoScroll() {
    _autoScrollTimer?.cancel();
    if (PlatformDetector.isTV()) return;
    if (_isAutoScrollPaused) return;

    _startIndicatorProgress();
    _autoScrollTimer = Timer.periodic(_heroAutoScrollDuration, (timer) {
      if (_onDeck.isEmpty || !_heroController.hasClients || _isAutoScrollPaused) {
        return;
      }

      // Validate current index is within bounds before calculating next page
      if (_heroIndex.value >= _onDeck.length) _heroIndex.value = 0;

      final nextPage = (_heroIndex.value + 1) % _onDeck.length;
      _heroController.animateToPage(nextPage, duration: const Duration(milliseconds: 500), curve: Curves.easeInOut);
      // Wait for page transition to complete before resetting progress
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted && !_isAutoScrollPaused) {
          _startIndicatorProgress();
        }
      });
    });
  }

  void _startIndicatorProgress() {
    if (!mounted) return;
    _indicatorTimer?.cancel();
    _indicatorProgress.value = 0.0;
    final totalSteps = _heroAutoScrollDuration.inMilliseconds ~/ _indicatorUpdateInterval.inMilliseconds;
    int step = 0;
    _indicatorTimer = Timer.periodic(_indicatorUpdateInterval, (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      step++;
      _indicatorProgress.value = (step / totalSteps).clamp(0.0, 1.0);
      if (step >= totalSteps) {
        timer.cancel();
      }
    });
  }

  void _stopIndicatorProgress() {
    _indicatorTimer?.cancel();
  }

  void _resetAutoScrollTimer() {
    _autoScrollTimer?.cancel();
    _startAutoScroll();
  }

  void _pauseAutoScroll() {
    setState(() {
      _isAutoScrollPaused = true;
    });
    _autoScrollTimer?.cancel();
    _stopIndicatorProgress();
  }

  void _resumeAutoScroll() {
    setState(() {
      _isAutoScrollPaused = false;
    });
    _startAutoScroll();
  }

  @override
  void onTabHidden() {
    _cancelArtworkWarm();
    _leaveLiveRow();
    _stopContinueCycle();
    _isTabVisible = false;
    _pendingTvBrowseRailFocus = false;
    _autoScrollTimer?.cancel();
    _stopIndicatorProgress();
  }

  @override
  void onTabShown() {
    _isTabVisible = true;
    if(visionDiscoverReturnId!=null)unawaited(_restoreLiveReturn());
    _liveRowChanged();
    _discover.refreshIfStale();
    _refreshCatalogIfDue();
    if (!_isAutoScrollPaused) {
      _startAutoScroll();
    }
  }

  @override
  void focusActiveTabIfReady() {
    if (PlatformDetector.isTV()) {
      if(visionDiscoverReturnId!=null){unawaited(_restoreLiveReturn());return;}
      _focusTvBrowseRailWhenReady();
      return;
    }
    _focusTopBoundary();
  }

  // Helper method to calculate visible dot range (max 5 dots)
  ({int start, int end}) _getVisibleDotRange() {
    final totalDots = _onDeck.length;
    if (totalDots <= 5) {
      return (start: 0, end: totalDots - 1);
    }

    // Center the active dot when possible
    final center = _heroIndex.value;
    final int start = (center - 2).clamp(0, totalDots - 5);
    final int end = start + 4; // 5 dots total (0-4 inclusive)

    return (start: start, end: end);
  }

  // Helper method to determine dot size based on position
  double _getDotSize(int dotIndex, int start, int end) {
    final totalDots = _onDeck.length;

    // If we have 5 or fewer dots, all are full size (8px)
    if (totalDots <= 5) {
      return 8.0;
    }

    // First and last visible dots are smaller if there are more items beyond them
    final isFirstVisible = dotIndex == start && start > 0;
    final isLastVisible = dotIndex == end && end < totalDots - 1;

    if (isFirstVisible || isLastVisible) {
      return 5.0; // Smaller edge dots
    }

    return 8.0; // Normal size
  }

  @override
  void manualRefresh() => unawaited(_refreshFromToolbar());

  Future<void> _refreshFromToolbar() async {
    _invalidateHeroFormatMetadata();
    unawaited(_refreshCatalogHubs(force: true));
    final outcome = await _discover.refreshNow();
    if (!mounted) return;
    switch (outcome) {
      case DiscoverRefreshOutcome.failed:
        showErrorSnackBar(context, t.errors.unableToLoad(context: t.discover.title));
      case DiscoverRefreshOutcome.degraded:
        appLogger.w('Discover refresh completed with partial server failures');
      case DiscoverRefreshOutcome.cancelled:
      case DiscoverRefreshOutcome.refreshed:
        break;
    }
  }

  // Public method to refresh content (for normal navigation)
  @override
  void refresh() {
    _invalidateHeroFormatMetadata();
    _refreshCatalogIfDue();
    // A stale-resume refresh must also refetch the home hubs; otherwise new
    // server-side media never appears until a restart (#1646). When fresh,
    // only Continue Watching refetches — one on-deck call, zero hub calls.
    if (_discover.refreshIfStale()) return;
    unawaited(_discover.refreshContinueWatching());
  }

  // Public method to fully reload all content (for profile switches)
  @override
  void fullRefresh() {
    unawaited(_refreshCatalogHubs(force: true));
    unawaited(_discover.load());
  }

  @override
  void primeRefresh() {
    // `initState` already fired `load()`. On cold start that pass is still
    // running when the online-entry hook primes the tab, and asking again only
    // queues an identical trailing pass — the whole home fan-out twice (#1784).
    // When nothing is in flight (reconnect-from-offline, a first pass that
    // gave up because no server was online yet, or one skipped because the
    // profile was still binding) a real refresh is still owed.
    if (_discover.isLoadInFlight) return;
    fullRefresh();
  }

  /// Whether the loaded hubs span more than one connected server.
  bool _hubsSpanMultipleServers() {
    final serverIds = _hubs.where((hub) => hub.serverId != null).map((hub) => hub.serverId).toSet();
    return serverIds.length > 1;
  }

  Future<void> _handleLogout() async {
    final confirm = await showConfirmDialog(
      context,
      title: t.common.logout,
      message: t.messages.logoutConfirm,
      confirmText: t.common.logout,
      isDestructive: true,
    );

    if (confirm && mounted) {
      await logoutAllProfiles(context);
    }
  }

  void _handleSwitchProfile(BuildContext context) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute(builder: (context) => const ProfileSwitchScreen()));
  }

  void _handleOpenSettings(BuildContext context) {
    final mainScope = MainScreenFocusScope.of(context, listen: false);
    if (mainScope != null) {
      mainScope.openSettings?.call();
      return;
    }

    Navigator.push(context, buildSettingsRoute());
  }

  /// Build the [FocusableAction] wrapping the user menu.
  /// Pulls live state from [ActiveProfileProvider]; the menu reuses
  /// [_userMenuItems] for the menu contents so d-pad and tap paths
  /// stay in sync.
  FocusableAction _buildUserMenuAction(BuildContext context) {
    final activeProvider = context.watch<ActiveProfileProvider>();
    final active = activeProvider.active;
    final profiles = activeProvider.profiles;

    return FocusableAction(
      onPressed: _switchingProfile ? null : () => _userMenuKey.currentState?.showButtonMenu(focusFirstItem: true),
      child: AppMenuButton<String>(
        key: _userMenuKey,
        enabled: !_switchingProfile,
        icon: active != null
            ? ProfileAvatar(profile: active, size: 32, avatarUrl: activeProvider.avatarUrlFor(active.id))
            : const AppIcon(Symbols.account_circle_rounded, fill: 1, size: 32, color: Colors.white),
        tooltip: t.profiles.sectionTitle,
        adaptiveSheet: true,
        anchorAlignment: AppMenuAnchorAlignment.end,
        onSelected: (value) => unawaited(_handleUserMenuAction(context, value)),
        entriesBuilder: (context) =>
            _userMenuItems(context, activeProfile: active, profiles: profiles, activeProvider: activeProvider),
      ),
    );
  }

  List<AppMenuEntry<String>> _userMenuItems(
    BuildContext context, {
    required Profile? activeProfile,
    required List<Profile> profiles,
    required ActiveProfileProvider activeProvider,
  }) {
    final theme = Theme.of(context);
    final switchable = profiles.where((p) => p.id != activeProfile?.id).toList();

    return [
      for (final p in switchable)
        AppMenuItem<String>(
          value: 'profile:${p.id}',
          leading: ProfileAvatar(profile: p, size: 24, avatarUrl: activeProvider.avatarUrlFor(p.id)),
          label: p.displayName,
          trailing: p.isPinProtected
              ? AppIcon(Symbols.lock_rounded, fill: 1, size: 14, color: theme.colorScheme.onSurfaceVariant)
              : null,
        ),
      if (switchable.isNotEmpty) const AppMenuDivider(),
      AppMenuItem<String>(value: 'manage_profiles', icon: Symbols.group_rounded, label: t.profiles.sectionTitle),
      AppMenuItem<String>(value: 'settings', icon: Symbols.settings_rounded, label: t.common.settings),
      AppMenuItem<String>(value: 'logout', icon: Symbols.logout_rounded, label: t.common.logout),
    ];
  }

  Future<void> _handleUserMenuAction(BuildContext context, String value) async {
    if (_switchingProfile) return;
    if (value == 'logout') {
      unawaited(_handleLogout());
      return;
    }
    if (value == 'manage_profiles') {
      _handleSwitchProfile(context);
      return;
    }
    if (value == 'settings') {
      _handleOpenSettings(context);
      return;
    }
    if (value.startsWith('profile:')) {
      final id = value.substring('profile:'.length);
      final active = context.read<ActiveProfileProvider>();
      final target = active.profiles.where((p) => p.id == id).firstOrNull;
      if (target == null) return;
      await _switchProfileFromMenu(target);
    }
  }

  Future<void> _switchProfileFromMenu(Profile profile) async {
    if (_switchingProfile) return;
    setState(() => _switchingProfile = true);
    try {
      await switchProfileFromUi(context, profile);
    } finally {
      if (mounted) {
        setState(() => _switchingProfile = false);
      }
    }
  }

  Widget _buildOverlaidAppBar() {
    final colorScheme = Theme.of(context).colorScheme;
    final foregroundColor = colorScheme.onSurface;
    return ToolbarScrim(
      child: Row(
        children: [
          if (!PlatformDetector.isTV())
            Text(
              t.discover.title,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(color: foregroundColor, fontWeight: .bold),
            ),
          const Spacer(),
          // TV only: a fullscreen leanback app hides the system clock, while a
          // phone status bar and a desktop menu bar already show one.
          if (PlatformDetector.isTV()) ...[
            SystemClock(
              style: Theme.of(context).textTheme.titleMedium?.copyWith(color: foregroundColor, fontWeight: .w500),
            ),
            const SizedBox(width: 12),
          ],
          Consumer2<WatchTogetherProvider, CompanionRemoteProvider>(
            builder: (context, watchTogether, companionRemote, _) {
              final isDesktop = PlatformDetector.shouldActAsRemoteHost(context);
              void openWatchTogether() =>
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const WatchTogetherScreen()));
              void openCompanionRemote() {
                if (isDesktop) {
                  RemoteSessionDialog.show(context);
                } else {
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const MobileRemoteScreen()));
                }
              }

              return FocusableActionBar(
                key: _actionBarKey,
                onNavigateLeft: _navigateToSidebar,
                onNavigateDown: _focusContentFromAppBar,
                actions: [
                  FocusableAction(icon: Symbols.refresh_rounded, iconColor: foregroundColor, onPressed: manualRefresh),
                  // Watch Together
                  FocusableAction(
                    onPressed: openWatchTogether,
                    child: Stack(
                      children: [
                        IconButton(
                          icon: AppIcon(
                            Symbols.group_rounded,
                            fill: watchTogether.isInSession ? 1 : 0,
                            color: watchTogether.isInSession ? colorScheme.primary : foregroundColor,
                          ),
                          onPressed: openWatchTogether,
                          tooltip: t.watchTogether.title,
                        ),
                        // Badges sit over the button they label, so they must
                        // not swallow its hover and clicks (#2846).
                        if (watchTogether.isInSession && watchTogether.participantCount > 1)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: IgnorePointer(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                decoration: BoxDecoration(
                                  color: colorScheme.primary,
                                  borderRadius: const BorderRadius.all(Radius.circular(8)),
                                ),
                                child: Text(
                                  '${watchTogether.participantCount}',
                                  style: TextStyle(color: colorScheme.onPrimary, fontSize: 10, fontWeight: .bold),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Companion Remote
                  FocusableAction(
                    onPressed: openCompanionRemote,
                    child: Stack(
                      children: [
                        IconButton(
                          icon: AppIcon(
                            Symbols.phone_android_rounded,
                            fill: companionRemote.isConnected ? 1 : 0,
                            color: companionRemote.isConnected ? colorScheme.primary : foregroundColor,
                          ),
                          onPressed: openCompanionRemote,
                          tooltip: t.companionRemote.title,
                        ),
                        if (companionRemote.isConnected)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: IgnorePointer(
                              child: Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: Colors.green,
                                  shape: BoxShape.circle,
                                  border: Border.fromBorderSide(BorderSide(color: foregroundColor, width: 1)),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Server Tasks — Plex-only (`/activities` API has no
                  // Jellyfin equivalent), hide the button entirely on
                  // Jellyfin-only profiles so the chrome doesn't show
                  // a permanently empty popover.
                  if (PlatformDetector.isDesktop(context) &&
                      context.select<MultiServerProvider, bool>((p) => p.hasOnlinePlexServers))
                    FocusableAction(
                      onPressed: () => _serverActivitiesButtonKey.currentState?.togglePanel(),
                      child: ServerActivitiesButton(key: _serverActivitiesButtonKey),
                    ),
                  // User menu — profiles + sign out
                  _buildUserMenuAction(context),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SettingsBuilder(
      prefs: const [
        SettingsService.showServerNameOnHubs,
        SettingsService.continueWatchingAutoCycle,
        SettingsService.continueWatchingCycleDelay,
        SettingsService.showHeroSection,
        SettingsService.hideSpoilers,
        SettingsService.showHeroFormatBadges,
        SettingsService.showAllMyMoviesDiscover,
        SettingsService.showAllMySeriesDiscover,
        SettingsService.discoverMoviesSort,
        SettingsService.discoverSeriesSort,
        SettingsService.libraryDensity,
        SettingsService.episodePosterMode,
      ],
      builder: (context) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final svc = SettingsService.instance;
    final showHeroSection = svc.read(SettingsService.showHeroSection);

    if (PlatformDetector.isTV()) {
      return _buildTvContent(context);
    }

    final showServerNameOnHubs = svc.read(SettingsService.showServerNameOnHubs);
    final hubsSpanMultipleServers = _hubsSpanMultipleServers();

    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final theme = Theme.of(context);
    final continueWatchingHub = _onDeck.isEmpty ? null : _continueWatchingHub;
    return Material(
      color: theme.scaffoldBackgroundColor,
      child: Stack(
        children: [
          CustomScrollView(
            controller: _scrollController,
            slivers: [
              // Hero Section (Continue Watching) - at top of screen
              Builder(
                builder: (context) {
                  if (_onDeck.isNotEmpty && showHeroSection) {
                    return _buildHeroSection();
                  }
                  // Add top padding when hero is not shown
                  return SliverToBoxAdapter(
                    child: SizedBox(height: kToolbarHeight + MediaQuery.paddingOf(context).top + 16),
                  );
                },
              ),
              if (_isLoading) LoadingIndicatorBox.sliver,
              if (_errorMessage != null) SliverErrorState(message: _errorMessage!, onRetry: _discover.load),
              if (!_isLoading && _errorMessage == null) ...[
                if (continueWatchingHub != null)
                  SliverToBoxAdapter(
                    child: HubSection(
                      key: _continueWatchingHubKey,
                      hub: continueWatchingHub,
                      focusMemory: _hubFocusMemory,
                      icon: hubIconFor(continueWatchingHub),
                      onRefresh: _refreshDiscoverItem,
                      onRemoveFromContinueWatching: _discover.refreshContinueWatching,
                      isInContinueWatching: true,
                      loadMoreItems: _discover.loadAllContinueWatching,
                      onVerticalNavigation: (isUp) => _handleVerticalNavigation(0, isUp),
                      onNavigateUp: _focusTopBoundary,
                      onNavigateToSidebar: _navigateToSidebar,
                    ),
                  ),

                // Recommendation Hubs (Trending, Top in Genre, etc.)
                for (int i = 0; i < _hubs.length; i++)
                  SliverToBoxAdapter(
                    child: HubSection(
                      key: i < _orderedHubKeys.length ? _orderedHubKeys[i] : null,
                      hub: _hubs[i],
                      focusMemory: _hubFocusMemory,
                      icon: hubIconFor(_hubs[i]),
                      showServerName: showServerNameOnHubs || hubsSpanMultipleServers,
                      onRefresh: _refreshDiscoverItem,
                      fetchPageForHub: (hub) => _catalogPageLoaders[hub.id],
                      // Hub index is i + 1 if continue watching exists, otherwise i
                      onVerticalNavigation: (isUp) => _handleVerticalNavigation(_onDeck.isNotEmpty ? i + 1 : i, isUp),
                      onNavigateUp: (i == 0 && _onDeck.isEmpty) ? _focusTopBoundary : null,
                      onNavigateToSidebar: _navigateToSidebar,
                    ),
                  ),

                // Show loading skeleton for hubs while they're loading
                if (_areHubsLoading && _hubs.isEmpty)
                  for (int i = 0; i < 3; i++)
                    SliverToBoxAdapter(
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: .start,
                          children: [
                            Container(
                              width: 200,
                              height: 24,
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surfaceContainerHighest,
                                borderRadius: const BorderRadius.all(Radius.circular(4)),
                              ),
                            ),
                            const SizedBox(height: 16),
                            SizedBox(
                              height: 200,
                              child: ListView.builder(
                                scrollDirection: Axis.horizontal,
                                itemCount: 5,
                                itemBuilder: (context, index) {
                                  return Container(
                                    margin: const EdgeInsets.only(right: 12),
                                    width: 140,
                                    decoration: BoxDecoration(
                                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(tokens(context).radiusSm),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                if (_onDeck.isEmpty && _hubs.isEmpty && !_areHubsLoading)
                  SliverEmptyState(
                    message: t.discover.noContentAvailable,
                    subtitle: t.discover.addMediaToLibraries,
                    icon: Symbols.movie_rounded,
                  ),

                SliverToBoxAdapter(child: SizedBox(height: 24 + bottomPadding)),
              ],
            ],
          ),
          // Overlaid app bar — excluded from default focus traversal so that
          // initial/tab-switch focus lands on content (hero/hubs), not the toolbar.
          // Toolbar buttons are still reachable via explicit UP from hero section.
          Positioned(top: 0, left: 0, right: 0, child: ExcludeFocusTraversal(child: _buildOverlaidAppBar())),
          if (_switchingProfile) const ProfileSwitchingOverlay(),
          if (_synopsisPanelItem != null) _buildSynopsisPanel(_synopsisPanelItem!),
        ],
      ),
    );
  }

  // Cached so unrelated _buildTvContent rebuilds (loading flags, spotlight
  // geometry) hand Element.updateChild the identical widget instance and the
  // whole rail subtree is skipped. Rebuilt only when its actual inputs change.
  TvBrowseRail? _tvBrowseRailWidget;
  (List<MediaHub>, bool, bool, int)? _tvBrowseRailWidgetKey;

  Widget _cachedTvBrowseRail(List<MediaHub> browseHubs, {required bool showServerName}) {
    final key = (browseHubs, showServerName, _continueCycleActive, _continueCycleSeconds);
    if (_tvBrowseRailWidget != null && key == _tvBrowseRailWidgetKey) return _tvBrowseRailWidget!;
    _tvBrowseRailWidgetKey = key;
    return _tvBrowseRailWidget = TvBrowseRail(
      key: _tvBrowseRailKey,
      hubs: browseHubs,
      initialHubId: 'continue_watching',
      discoverFocusEnhancement: true,
      continueCycleActive: _continueCycleActive,
      continueCycleInterval: Duration(seconds: _continueCycleSeconds),
      focusMemory: _hubFocusMemory,
      showServerName: showServerName,
      iconForHub: (hub, _) => hub.id == 'discover.iptv' ? Icons.tv : hub.id=='discover.recordings'?Icons.video_library:hub.id=='discover.sports'?Icons.sports_soccer:hubIconFor(hub),
      onFocusedItemChanged: _focusLiveOrMedia,
      onFocusedHubItemChanged: _scheduleArtworkWarm,
      onRailFocusLost: _onRailFocusLost,
      onLongPressItem: (item){if(item.id.startsWith('recording:')){unawaited(_manageRecordingItem(item));}else{_openSynopsisPanel(item);}},
      onActivateItem: (hub, item) async {
        if (hub.id == 'discover.iptv') return _activateLiveItem(item);
        if(hub.id=='discover.sports')return _activateSport(hub,item);
        if(hub.id=='discover.recordings')return _activateRecordingItem(hub,item);
        // Recently-added Plex seasons are sparse season records, not full shows.
        // Open the canonical show while retaining the selected season ID.
        // This also lets the TV detail rail initialize its episode focus.
        final hubIdentity = '${hub.identifier ?? hub.id} ${hub.title}'.toLowerCase();
        final isRecentHub = hubIdentity.contains('recent') || hubIdentity.contains('reciente');
        if (isRecentHub && item.kind == MediaKind.season && item.parentId != null) {
          final client = _getMediaClientForItem(item);
          MediaItem? parentShow = _recentShowDetails[item.globalKey];
          if (parentShow?.kind != MediaKind.show) {
            try {
              parentShow = await client?.fetchItem(item.parentId!);
            } catch (error, stackTrace) {
              appLogger.w('Unable to resolve recent season parent for detail navigation',
                  error: error, stackTrace: stackTrace);
            }
          }
          if (!context.mounted) return true;
          final show = parentShow;
          if (show != null && show.kind == MediaKind.show) {
            await navigateToMediaItemDetails(
              context,
              item,
              metadataOverride: show.copyWith(
                serverId: item.serverId ?? show.serverId,
                serverName: item.serverName ?? show.serverName,
                libraryId: show.libraryId ?? item.libraryId,
              ),
              onRefresh: _refreshDiscoverItem,
            );
            return true;
          }
          // Preserve existing navigation if Plex cannot resolve the parent.
          return false;
        }
        // Keep every non-movie and Continue Watching activation unchanged.
        if (!item.isMovie || hub.isContinueWatchingHub || hub.usesContinueWatchingAction) return false;
        final movies = hub.items.where((candidate) => candidate.isMovie).toList(growable: false);
        // The detail carousel reports its final movie before returning here.
        var selectedMovie = item;
        await navigateToMediaItem(
          context,
          item,
          onRefresh: _refreshDiscoverItem,
          movieBrowseItems: movies,
          movieOriginLabel: hub.title,
          onMovieSelectionChanged: (movie) {
            selectedMovie = movie;
            // Synchronize the covered Discover spotlight before the detail
            // route is replaced. On Back the same movie is already selected,
            // avoiding a stale trailer session and a fresh preview delay.
            if (mounted) _setSpotlightItem(movie);
          },
        );
        if (mounted) {
          // The details carousel can leave on a different movie than the one
          // originally opened. Restore the spotlight immediately so its shared
          // trailer session matches the movie before the rail regains focus.
          _setSpotlightItem(selectedMovie);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _tvBrowseRailKey.currentState?.restoreMovieFocus(hub, selectedMovie);
          });
        }
        return true;
      },
      onRefresh: _refreshDiscoverItem,
      onRemoveFromContinueWatching: _discover.refreshContinueWatching,
      isContinueWatchingHub: (hub) => hub.isContinueWatchingHub,
      usesContinueWatchingAction: (hub) => hub.usesContinueWatchingAction,
      // Every other hub pages from its server in View All, as on phones; handing
      // it the preview items only showed that preview again.
      loadMoreItems: (hub) => hub.id == 'continue_watching' ? _discover.loadAllContinueWatching : null,
      fetchPageForHub: (hub) => _catalogPageLoaders[hub.id],
      onNavigateUp: _focusTopActions,
      onNavigateToSidebar: _navigateToSidebar,
      onBack: _discoverRailBack,
      canHandleBack: ()=>_canReturnFromSports,
      tallPosterScale: TvBrowseRailLayout.compactTallPosterScale,
      widePosterScale: TvBrowseRailLayout.compactEpisodeThumbnailScale,
    );
  }

  // Cached for the same reason: every provider notification (Continue
  // Watching refreshes on return from Detail or the player) rebuilds this
  // screen, and the toolbar was most of that rebuild. Its own content reads
  // only the theme, translations and _switchingProfile; the providers and
  // clock inside it rebuild themselves.
  Widget? _tvToolbarOverlayWidget;
  (ThemeData, Translations, bool)? _tvToolbarOverlayWidgetKey;

  Widget _cachedTvToolbarOverlay() {
    final key = (Theme.of(context), t, _switchingProfile);
    if (_tvToolbarOverlayWidget != null && key == _tvToolbarOverlayWidgetKey) return _tvToolbarOverlayWidget!;
    _tvToolbarOverlayWidgetKey = key;
    return _tvToolbarOverlayWidget = TvToolbarOverlay(child: _buildOverlaidAppBar());
  }

  Widget _buildTvContent(BuildContext context) {
    final svc = SettingsService.instance;
    final hideSpoilers = svc.read(SettingsService.hideSpoilers);
    final showServerNameOnHubs = svc.read(SettingsService.showServerNameOnHubs);
    final hubsSpanMultipleServers = _hubsSpanMultipleServers();
    final browseHubs = _footballOverlayHubs??_tvBrowseHubs;

    return TvSpotlightScaffold(
      hubs: browseHubs,
      spotlightListenable: _spotlight,
      resolveSpotlight: () => _resolveTvSpotlight(browseHubs),
      metadataBelowBuilder: _buildTvSpotlightFormatMetadata,
      resolveClient: _getMediaClientForItem,
      hideSpoilers: hideSpoilers,
      seriesAmbience: true,
      allowTrailerPreview: _isTabVisible && !VisionFootballCenter.isOpen && !_footballPresentationFrozen && !_continueCycleActive && _liveSelected == null && _recordingSelected==null && _sportsSelected==null && !_liveTransition && !_openingLive,
      customSpotlight: _openingLiveChannel != null && _liveSelected == null
          ? _liveSpotlight(_openingLiveChannel!, showPreview: false)
          : _sportsSelected!=null?_liveSpotlight(_sportsSelected!.channel,showPreview:false,sport:_sportsSelected):_recordingSelected!=null?_recordingSpotlight(_recordingSelected!):_liveSelected == null ? null : _liveSpotlight(_liveSelected!),
      foreground: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          if (_isLoading || (_areHubsLoading && browseHubs.isEmpty)) const Center(child: CircularProgressIndicator()),
          if (_errorMessage != null)
            ErrorStateWidget(
              message: _errorMessage!,
              icon: Symbols.error_outline_rounded,
              onRetry: _discover.load,
              actionAutofocus: true,
              actionUseBackgroundFocus: true,
            ),
          if (!_isLoading && _errorMessage == null && browseHubs.isEmpty && !_areHubsLoading)
            EmptyStateWidget(
              message: t.discover.noContentAvailable,
              subtitle: t.discover.addMediaToLibraries,
              icon: Symbols.movie_rounded,
            ),
          if (browseHubs.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _cachedTvBrowseRail(browseHubs, showServerName: showServerNameOnHubs || hubsSpanMultipleServers),
            ),
          _cachedTvToolbarOverlay(),
          if (_switchingProfile) const ProfileSwitchingOverlay(),
          if (_synopsisPanelItem != null) _buildSynopsisPanel(_synopsisPanelItem!),
        ],
      ),
    );
  }

  Widget _buildHeroSection() {
    final statusBarHeight = MediaQuery.paddingOf(context).top;
    final useSideNav = PlatformDetector.shouldUseSideNavigation(context);
    final isTv = PlatformDetector.isTV();
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final isLandscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    // Mobile keeps its fixed hero, except where that would swamp the screen.
    // A landscape phone is shorter than the hero itself: fill the viewport
    // and let the item compact. A short portrait viewport (iPhone Duo, compact
    // phones) caps it at about two thirds so the first hub row still shows.
    final heroHeight = isTv
        ? viewportHeight * 0.82
        : useSideNav
        ? viewportHeight * 0.75
        : isLandscape
        ? math.min(500 + statusBarHeight, viewportHeight)
        : math.min(500 + statusBarHeight, viewportHeight * 0.65);
    return SliverToBoxAdapter(
      child: Focus(
        focusNode: _heroFocusNode,
        onKeyEvent: _handleHeroKeyEvent,
        child: SizedBox(
          height: heroHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: _buildHeroBackdrop(heroHeight)),
              PageView.builder(
                controller: _heroController,
                itemCount: _onDeck.length,
                onPageChanged: (index) {
                  if (index >= 0 && index < _onDeck.length) {
                    _heroIndex.value = index;
                    _resetAutoScrollTimer();
                  }
                },
                itemBuilder: (context, index) {
                  final item = _onDeck[index];
                  if (index == _heroIndex.value) _ensureHeroFormatMetadata(item);
                  return _buildHeroItem(item, heroHeight);
                },
              ),
              // Page indicators with animated progress and pause/play button.
              // Hidden on TV only (issue #600: pointer-only control unreachable
              // via d-pad) — never gated on transient input mode, which back-key
              // events, BT keyboards, and gamepads can flip on phones/desktop.
              if (!isTv)
                Positioned(
                  bottom: 16,
                  left: -26,
                  right: 0,
                  // Centered on the same safe width as the hero item above it.
                  child: SafeArea(
                    top: false,
                    bottom: false,
                    child: Row(
                      mainAxisAlignment: .center,
                      children: [
                        // Pause/Play button
                        ClickableCursor(
                          child: GestureDetector(
                            onTap: () {
                              if (_isAutoScrollPaused) {
                                _resumeAutoScroll();
                              } else {
                                _pauseAutoScroll();
                              }
                            },
                            child: AppIcon(
                              _isAutoScrollPaused ? Symbols.play_arrow_rounded : Symbols.pause_rounded,
                              fill: 1,
                              color: Theme.of(context).colorScheme.onSurface,
                              size: 18,
                              semanticLabel: _isAutoScrollPaused
                                  ? t.accessibility.autoScrollPlay
                                  : t.accessibility.autoScrollPause,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ValueListenableBuilder<int>(
                          valueListenable: _heroIndex,
                          builder: (context, heroIndex, _) {
                            final range = _getVisibleDotRange();
                            return Row(
                              mainAxisSize: MainAxisSize.min,
                              children: List.generate(range.end - range.start + 1, (i) {
                                final index = range.start + i;
                                final isActive = heroIndex == index;
                                final dotSize = _getDotSize(index, range.start, range.end);

                                return isActive
                                    ? ValueListenableBuilder<double>(
                                        valueListenable: _indicatorProgress,
                                        builder: (context, progress, child) {
                                          final maxWidth = dotSize * 3;
                                          final fillWidth = dotSize + ((maxWidth - dotSize) * progress);
                                          final onSurface = Theme.of(context).colorScheme.onSurface;
                                          return Container(
                                            margin: const EdgeInsets.symmetric(horizontal: 4),
                                            width: maxWidth,
                                            height: dotSize,
                                            decoration: BoxDecoration(
                                              color: onSurface.withValues(alpha: 0.4),
                                              borderRadius: BorderRadius.circular(dotSize / 2),
                                            ),
                                            child: Align(
                                              alignment: .centerLeft,
                                              child: Container(
                                                width: fillWidth,
                                                height: dotSize,
                                                decoration: BoxDecoration(
                                                  color: onSurface,
                                                  borderRadius: BorderRadius.circular(dotSize / 2),
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      )
                                    : AnimatedContainer(
                                        duration: tokens(context).slow,
                                        curve: Curves.easeInOut,
                                        margin: const EdgeInsets.symmetric(horizontal: 4),
                                        width: dotSize,
                                        height: dotSize,
                                        decoration: BoxDecoration(
                                          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.4),
                                          borderRadius: BorderRadius.circular(dotSize / 2),
                                        ),
                                      );
                              }),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Artwork and scrim behind the hero pages. One shared layer instead of
  /// per-page artwork, so a swipe crossfades between backdrops rather than
  /// sliding two images past each other with a hard seam (#2660).
  Widget _buildHeroBackdrop(double heroHeight) {
    final isTv = PlatformDetector.isTV();
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          // Vertical-scroll parallax plus a fade/zoom when the hero first shows.
          ClipRect(
            child: AnimatedBuilder(
              animation: _scrollController,
              builder: (context, child) {
                final scrollOffset = _scrollController.hasClients ? _scrollController.offset : 0.0;
                return Transform.translate(offset: Offset(0, scrollOffset * 0.3), child: child);
              },
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 800),
                curve: Curves.easeOut,
                builder: (context, value, child) {
                  return Transform.scale(
                    scale: 1.0 + (0.1 * (1 - value)),
                    child: Opacity(opacity: value, child: child),
                  );
                },
                child: ValueListenableBuilder<int>(
                  valueListenable: _heroIndex,
                  builder: (context, heroIndex, _) => HeroCarouselBackdrop(
                    controller: _heroController,
                    currentIndex: heroIndex,
                    itemCount: _onDeck.length,
                    backdropBuilder: (context, index, active, artSize) =>
                        _buildHeroArtwork(_onDeck[index], heroHeight, artSize: artSize, active: active),
                  ),
                ),
              ),
            ),
          ),
          // Gradient Overlay - blends into scaffold background. Rasterised:
          // Impeller's GLES gradient shader over the artwork pushed raster
          // frames past 30ms while scrolling a full-size Linux window; the
          // strip texture keeps the hero at flat-quad cost (~2ms).
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            bottom: -4, // Extend past stack bounds to ensure coverage
            child: Builder(
              builder: (context) {
                final bgColor = Theme.of(context).scaffoldBackgroundColor;
                return RasterizedGradient(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    // Reach full bg before the bottom edge so the hero
                    // blends seamlessly into the content below and the
                    // page dots sit on a solid band.
                    colors: [bgColor.withValues(alpha: 0), bgColor.withValues(alpha: 0.9), bgColor, bgColor],
                    stops: isTv ? const [0.25, 0.78, 0.94, 1.0] : const [0.5, 0.85, 0.94, 1.0],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroArtwork(MediaItem heroItem, double heroHeight, {required Size artSize, required bool active}) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final heroAspectRatio = screenWidth / heroHeight;
    final heroArtPaths = heroItem.heroArtCandidates(containerAspectRatio: heroAspectRatio);
    final fallbackColor = Theme.of(context).colorScheme.surfaceContainerHighest;
    if (heroArtPaths.isEmpty) return ColoredBox(color: fallbackColor);
    // heroClient resolves to the actual server's client (Plex or Jellyfin) so
    // each backend's transcoder builds sized URLs. Size the request to the
    // drift box, which is wider than the hero, so the art stays sharp.
    return blurArtwork(
      CyclingMediaBackdrop(
        mediaKey: heroItem.globalKey,
        imagePaths: heroItem.heroRotationPaths(containerAspectRatio: heroAspectRatio),
        fallbackImagePaths: heroArtPaths,
        client: _getMediaClientForItem(heroItem),
        active: active && _isTabVisible,
        width: artSize.width,
        height: artSize.height,
        fallbackColor: fallbackColor,
      ),
    );
  }

  List<MediaStream> _heroMovieStreams(MediaItem item, int versionIndex) {
    final versions = item.mediaVersions;
    if (versions == null || versionIndex < 0 || versionIndex >= versions.length) return const [];
    for (final part in versions[versionIndex].parts) {
      if (part.streams.isNotEmpty) return part.streams;
    }
    return const [];
  }

  String? _heroMovieAudioBadge(MediaItem item, MediaSourceInfo? source) {
    if (source == null) return null;
    final preview = previewPlaybackTracks(
      item,
      source,
      profile: context.read<AccountPreferencesController?>()?.activePreferences,
    );
    final label = preview?.audio?.label;
    if (label == null) return null;
    return [label.primary, label.secondary].whereType<String>().where((value) => value.isNotEmpty).join(' ');
  }

  bool _heroMovieHasHdr10Plus(MediaItem item, int versionIndex) => _heroMovieStreams(item, versionIndex).any(
    (stream) => stream.kind == MediaStreamKind.video && stream.hdr10Plus,
  );

  bool _heroMovieHasDolbyVision(MediaItem item, int versionIndex) => _heroMovieStreams(item, versionIndex).any(
    (stream) => stream.kind == MediaStreamKind.video && stream.dolbyVision,
  );

  bool _heroIs4K(List<String> labels) => labels.any(
    (label) => RegExp(r'^(4K|2160p)$', caseSensitive: false).hasMatch(label.trim()),
  );

  String? _heroAudioLogoName(String? label) {
    if (label == null) return null;
    final value = label.toUpperCase();
    if (value.contains('ATMOS')) return 'Dolby Atmos';
    if (value.contains('DTS:X') || value.contains('DTS X')) return 'DTS:X';
    if ((value.contains('DTS-HD') || value.contains('DTS HD')) &&
        (value.contains('MASTER') || value.contains(' MA'))) {
      return 'DTS-HD Master Audio';
    }
    if (value.contains('TRUEHD') || value.contains('TRUE HD')) return 'Dolby TrueHD';
    if (value.contains('EAC3') || value.contains('E-AC3') || value.contains('E AC3') || value.contains('DOLBY DIGITAL PLUS') || value.contains('DD+')) return 'Dolby Digital Plus 5.1';
    if (value.contains('AC3') || value.contains('AC-3') || value.contains('DOLBY DIGITAL')) return 'Dolby Digital 5.1';
    if (value.contains('DTS')) return 'DTS 5.1';
    if (value.contains('AAC')) return 'AAC 5.1';
    if (value.contains('STEREO') || value.contains('2.0')) return 'Stereo 2.0';
    return null;
  }

  bool _heroHasSelectedSpanishForcedSubtitle(MediaItem item, MediaSourceInfo? source) {
    if (source == null) return false;
    final preview = previewPlaybackTracks(
      item,
      source,
      profile: context.read<AccountPreferencesController?>()?.activePreferences,
    );
    final subtitle = preview?.subtitle;
    if (subtitle == null || !subtitle.forced) return false;
    final language = [
      subtitle.languageCode,
      subtitle.language,
    ].whereType<String>().join(' ').toLowerCase();
    return RegExp(r'(^|[^a-z])(es|es-es|spa|spanish|español|espanol|castellano)([^a-z]|$)').hasMatch(language);
  }

  bool _heroMovieHasHdr10(MediaItem item, int versionIndex) =>
      _heroMovieStreams(item, versionIndex).any((stream) {
        if (stream.kind != MediaStreamKind.video || stream.dolbyVision || stream.hdr10Plus) return false;
        final details = [stream.profile, stream.title, stream.displayTitle]
            .whereType<String>().join(' ').toUpperCase();
        return RegExp(r'HDR[ -]?10(?![+])').hasMatch(details);
      });

  Widget _buildHeroStyledBadge(String label, {required bool isTv}) {
    final filename = switch (label) {
      '4K UHD' => '4k_uhd.png',
      'FULL HD' => 'full_hd.png',
      'Dolby Vision' => 'dolby_vision.png',
      'HDR10' => 'hdr10.png',
      'HDR10+' => 'hdr10_plus.png',
      'Dolby Atmos' => 'dolby_atmos.png',
      'Dolby TrueHD' => 'dolby_truehd.png',
      'DTS:X' => 'dts_x.png',
      'DTS-HD Master Audio' => 'dts_hd_master_audio.png',
      'Dolby Digital 5.1' => 'dolby_digital_5_1.png',
      'Dolby Digital Plus 5.1' => 'dolby_digital_plus_5_1.png',
      'DTS 5.1' => 'dts_5_1.png',
      'AAC 5.1' => 'aac_5_1.png',
      'Stereo 2.0' => 'stereo_2_0.png',
      'FORZADO' => 'forzado_es.png',
      _ => null,
    };
    if (filename == null) return const SizedBox.shrink();
    return Image.asset(
      'assets/hero_badges/$filename',
      height: isTv ? 20 : 20,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
    );
  }

  Widget? _buildHeroLogoLine({
    required bool isTv,
    required bool is4K,
    required bool isFullHd,
    required String? audio,
    required bool dolbyVision,
    required bool hdr10Plus,
    required bool hdr10,
    required bool spanishForced,
  }) {
    final labels = <String>[
      if (is4K) '4K UHD',
      if (!is4K && isFullHd) 'FULL HD',
      if (dolbyVision) 'Dolby Vision',
      if (hdr10Plus) 'HDR10+',
      if (hdr10) 'HDR10',
      if (_heroAudioLogoName(audio) case final String audioLabel) audioLabel,
      if (spanishForced) 'FORZADO',
    ];
    if (labels.isEmpty) return null;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < labels.length; index++) ...[
            if (index > 0) SizedBox(width: isTv ? 8 : 5),
            _buildHeroStyledBadge(labels[index], isTv: isTv),
          ],
        ],
      ),
    );
  }

  Widget _buildHeroItem(MediaItem heroItem, double heroHeight) {
    final heroClient = _getMediaClientForItem(heroItem);
    final isEpisode = heroItem.isEpisode;
    final showName = heroItem.grandparentTitle ?? heroItem.displayTitle;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isLargeScreen = ScreenBreakpoints.isWideTabletOrLarger(screenWidth);
    final isTv = PlatformDetector.isTV();
    final alignLeft = isTv || isLargeScreen;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    // A landscape phone hands the hero its whole ~400dp viewport, and a short
    // portrait one its capped height; the usual logo and bottom offset would
    // push the content up into the top bar.
    final compact = !isTv && heroHeight < 450;
    final heroLogoWidth = isTv ? TvLayoutConstants.heroLogoWidth : 400.0;
    final heroLogoHeight = isTv
        ? TvLayoutConstants.heroLogoHeight
        : compact
        ? 80.0
        : 120.0;
    final heroTitleStyle = theme.textTheme.displaySmall?.copyWith(
      color: colorScheme.onSurface,
      fontWeight: .bold,
      fontSize: isTv ? 52 : null,
      shadows: [Shadow(color: colorScheme.surface.withValues(alpha: 0.8), blurRadius: 8)],
    );

    final contentTypeLabel = heroItem.isMovie ? t.discover.movie : t.discover.tvShow;

    final hideSpoilers = SettingsService.instance.read(SettingsService.hideSpoilers);
    final shouldHideSpoiler = hideSpoilers && heroItem.shouldHideSpoiler;

    final heroLabel = isEpisode ? "${heroItem.grandparentTitle}, ${heroItem.title}" : heroItem.title;
    final isPlexClip = heroItem is PlexMediaItem && heroItem.subtype == 'clip';
    final isMovieForFormatBadges = (heroItem.kind == MediaKind.movie || heroItem.kind == MediaKind.episode) &&
        !isPlexClip &&
        SettingsService.instance.read(SettingsService.showHeroFormatBadges);
    final formatMetadata = _heroFormatMetadata[heroItem.globalKey];
    final formatItem = formatMetadata?.item ?? heroItem;
    final formatVersionIndex = formatMetadata?.mediaIndex ?? 0;
    final videoLabels = isMovieForFormatBadges
        ? buildMediaVideoLabels(formatItem, versionIndex: formatVersionIndex)
        : const <String>[];
    final is4K = isMovieForFormatBadges && _heroIs4K(videoLabels);
    final audioFormatBadge = isMovieForFormatBadges
        ? _heroMovieAudioBadge(formatItem, formatMetadata?.source)
        : null;
    final hasHdr10Plus = isMovieForFormatBadges && _heroMovieHasHdr10Plus(formatItem, formatVersionIndex);
    final hasDolbyVision = isMovieForFormatBadges && _heroMovieHasDolbyVision(formatItem, formatVersionIndex);
    final hasHdr10 = isMovieForFormatBadges && _heroMovieHasHdr10(formatItem, formatVersionIndex);
    final hasSpanishForcedSubtitle = isMovieForFormatBadges &&
        _heroHasSelectedSpanishForcedSubtitle(formatItem, formatMetadata?.source);
    final formatLogoLine = isMovieForFormatBadges
        ? _buildHeroLogoLine(
            isTv: isTv,
            is4K: is4K,
            isFullHd: !is4K && videoLabels.any((label) => RegExp(r'1080p|Full HD', caseSensitive: false).hasMatch(label)),
            audio: audioFormatBadge,
            dolbyVision: hasDolbyVision,
            hdr10Plus: hasHdr10Plus,
            hdr10: hasHdr10,
            spanishForced: hasSpanishForcedSubtitle,
          )
        : null;
    final hasBasicMetadata = heroItem.year != null || heroItem.contentRating != null || heroItem.rating != null;

    return Semantics(
      label: heroLabel,
      button: true,
      hint: t.accessibility.tapToPlay,
      child: ClickableCursor(
        child: GestureDetector(
          // The artwork lives in the shared backdrop below the PageView, so
          // the page itself must claim taps on its empty area.
          behavior: HitTestBehavior.opaque,
          onTap: () {
            appLogger.d('Activating hero item: ${heroItem.title}');
            navigateToMediaItem(context, heroItem, playDirectly: true);
          },
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              // Content with responsive alignment. Compact trims the offset
              // but still clears the page indicator row (bottom 16, ~18 tall)
              // that sits over every handheld hero.
              Positioned(
                bottom: isTv
                    ? 88
                    : compact
                    ? 44
                    : isLargeScreen
                    ? 80
                    : 50,
                left: 0,
                right: isTv
                    ? screenWidth * 0.36
                    : isLargeScreen
                    ? 200
                    : 0,
                // Horizontal-only SafeArea: the PageView artwork behind stays
                // full-bleed; the foreground text/buttons clear the landscape
                // notch. Vertical placement is handled by `bottom` above.
                child: SafeArea(
                  top: false,
                  bottom: false,
                  child: Padding(
                    padding: .symmetric(
                      horizontal: isTv
                          ? TvLayoutConstants.horizontalInset
                          : isLargeScreen
                          ? 40
                          : 24,
                    ),
                    child: Align(
                      alignment: alignLeft ? Alignment.centerLeft : Alignment.center,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: isTv ? TvLayoutConstants.heroContentMaxWidth : double.infinity,
                        ),
                        child: Column(
                          crossAxisAlignment: alignLeft ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                          mainAxisSize: .min,
                          children: [
                            // Show logo, falling back to the name/title. The
                            // logo keeps its slot; the title gets a wider one.
                            LayoutBuilder(
                              builder: (context, constraints) => ClearLogoImage(
                                client: heroClient,
                                logoPath: heroItem.clearLogoPath,
                                width: math.min(heroLogoWidth, constraints.maxWidth),
                                height: heroLogoHeight,
                                fallbackWidth: ClearLogoImage.fallbackWidthFor(
                                  logoWidth: heroLogoWidth,
                                  available: constraints.maxWidth,
                                ),
                                alignment: alignLeft ? Alignment.bottomLeft : Alignment.bottomCenter,
                                // The hero scrim washes artwork toward the scaffold
                                // background; light themes recolor light-toned logos.
                                logoToneTarget: logoToneTargetFor(
                                  surface: theme.scaffoldBackgroundColor,
                                  foreground: colorScheme.onSurface,
                                ),
                                fallbackBuilder: (context) => FittingTitleText(
                                  showName,
                                  style: heroTitleStyle,
                                  textAlign: alignLeft ? TextAlign.left : TextAlign.center,
                                  alignment: alignLeft ? Alignment.centerLeft : Alignment.center,
                                ),
                              ),
                            ),

                            // Basic metadata and compact format wordmarks. The latter
                            // are deliberately movie-only; episodes may differ by file.
                            if (hasBasicMetadata || formatLogoLine != null) ...[
                              const SizedBox(height: 16),
                              Wrap(
                                alignment: alignLeft ? WrapAlignment.start : WrapAlignment.center,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  if (hasBasicMetadata)
                                    Text(
                                      [
                                        contentTypeLabel,
                                        if (heroItem.rating != null) '★ ${formatRating(heroItem.rating!)}',
                                        if (heroItem.contentRating != null) formatContentRating(heroItem.contentRating!),
                                        if (heroItem.year != null) heroItem.year.toString(),
                                      ].join(' • '),
                                      style: TextStyle(
                                        color: colorScheme.onSurface,
                                        fontSize: isTv ? 18 : 14,
                                        fontWeight: .w600,
                                      ),
                                    ),
                                  if (formatLogoLine != null) formatLogoLine,
                                ],
                              ),
                            ],

                            if (!alignLeft) ...[const SizedBox(height: 20), _buildSmartPlayButton(heroItem)],

                            if (heroItem.summary != null && !shouldHideSpoiler) ...[
                              const SizedBox(height: 12),
                              RichText(
                                maxLines: isTv ? 3 : 2,
                                overflow: .ellipsis,
                                textAlign: alignLeft ? TextAlign.left : TextAlign.center,
                                text: TextSpan(
                                  style: TextStyle(
                                    color: colorScheme.onSurface.withValues(alpha: 0.7),
                                    fontSize: isTv ? 18 : 14,
                                    height: isTv ? 1.45 : 1.4,
                                  ),
                                  children: [
                                    if (isEpisode && heroItem.parentIndex != null && heroItem.index != null)
                                      TextSpan(
                                        text: 'S${heroItem.parentIndex}, E${heroItem.index}: ',
                                        style: TextStyle(fontWeight: .bold, color: colorScheme.onSurface),
                                      ),
                                    TextSpan(
                                      text: heroItem.summary?.isNotEmpty == true
                                          ? heroItem.summary!
                                          : t.messages.noDescriptionAvailable,
                                    ),
                                  ],
                                ),
                              ),
                            ] else if (shouldHideSpoiler &&
                                isEpisode &&
                                heroItem.parentIndex != null &&
                                heroItem.index != null) ...[
                              const SizedBox(height: 12),
                              Text(
                                'S${heroItem.parentIndex}, E${heroItem.index}: ${heroItem.title}',
                                maxLines: 2,
                                overflow: .ellipsis,
                                textAlign: alignLeft ? TextAlign.left : TextAlign.center,
                                style: TextStyle(
                                  color: colorScheme.onSurface.withValues(alpha: 0.7),
                                  fontSize: isTv ? 18 : 14,
                                  height: isTv ? 1.45 : 1.4,
                                ),
                              ),
                            ],

                            if (alignLeft) ...[SizedBox(height: isTv ? 28 : 20), _buildSmartPlayButton(heroItem)],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSmartPlayButton(MediaItem rawHeroItem) {
    return Builder(
      builder: (context) {
        // The on-deck snapshot refetches shortly after a watch event; the store
        // patch bridges the gap so "minutes left" never lags.
        final heroItem = context.withFreshWatchState(rawHeroItem);
        final hasProgress = heroItem.hasActiveProgress;
        final isTv = PlatformDetector.isTV();

        final minutesLeft = hasProgress ? ((heroItem.durationMs! - heroItem.viewOffsetMs!) / 60_000).round() : 0;

        final progress = hasProgress ? heroItem.viewOffsetMs! / heroItem.durationMs! : 0.0;

        return ListenableBuilder(
          listenable: _heroFocusNode,
          builder: (context, _) {
            final showFocus = isTv && _heroFocusNode.hasFocus && InputModeTracker.isKeyboardMode(context);
            final colorScheme = Theme.of(context).colorScheme;
            final backgroundColor = showFocus ? colorScheme.primary : Colors.white;
            final foregroundColor = showFocus ? colorScheme.onPrimary : Colors.black;
            return InkWell(
              onTap: () {
                appLogger.d('Playing: ${heroItem.title}');
                unawaited(navigateToVideoPlayer(context, metadata: heroItem).then((_) {
                  if (mounted) _invalidateHeroFormatMetadata();
                }));
              },
              borderRadius: BorderRadius.all(Radius.circular(isTv ? 32 : 24)),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                curve: Curves.easeOutCubic,
                padding: .symmetric(horizontal: isTv ? 34 : 24, vertical: isTv ? 16 : 12),
                decoration: BoxDecoration(
                  color: backgroundColor,
                  borderRadius: BorderRadius.all(Radius.circular(isTv ? 32 : 24)),
                  boxShadow: showFocus
                      ? [BoxShadow(color: colorScheme.primary.withValues(alpha: 0.35), blurRadius: 28, spreadRadius: 4)]
                      : null,
                ),
                child: Row(
                  mainAxisSize: .min,
                  children: [
                    AppIcon(Symbols.play_arrow_rounded, fill: 1, size: isTv ? 28 : 20, color: foregroundColor),
                    SizedBox(width: isTv ? 12 : 8),
                    if (hasProgress) ...[
                      // Progress bar
                      Container(
                        width: isTv ? 56 : 40,
                        height: isTv ? 8 : 6,
                        decoration: BoxDecoration(
                          color: foregroundColor.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.all(Radius.circular(isTv ? 4 : 3)),
                        ),
                        child: FractionallySizedBox(
                          alignment: .centerLeft,
                          widthFactor: progress,
                          child: Container(
                            decoration: BoxDecoration(
                              color: foregroundColor,
                              borderRadius: BorderRadius.all(Radius.circular(isTv ? 3 : 2)),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: isTv ? 12 : 8),
                      Text(
                        t.discover.minutesLeft(minutes: minutesLeft),
                        style: TextStyle(
                          color: foregroundColor,
                          fontSize: isTv ? 18 : 14,
                          fontWeight: isTv ? FontWeight.w700 : FontWeight.w600,
                        ),
                      ),
                    ] else
                      Text(
                        t.common.play,
                        style: TextStyle(
                          color: foregroundColor,
                          fontSize: isTv ? 18 : 14,
                          fontWeight: isTv ? FontWeight.w700 : FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}


/// One source library contributing a segment to a combined Discover catalog.
class _DiscoverCatalogSource {
  final MediaLibrary library;
  final MediaServerClient client;
  final int totalCount;
  final List<MediaItem> previewItems;

  const _DiscoverCatalogSource({
    required this.library,
    required this.client,
    required this.totalCount,
    required this.previewItems,
  });
}
