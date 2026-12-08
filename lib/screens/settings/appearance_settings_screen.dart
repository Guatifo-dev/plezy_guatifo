import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../i18n/strings.g.dart';
import '../../providers/catalog_sources_provider.dart';
import '../../providers/theme_provider.dart';
import '../../services/settings_service.dart' hide ThemeMode;
import '../../focus/focusable_slider.dart';
import '../../services/device_performance.dart';
import '../../utils/platform_detector.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/overlay_sheet.dart';
import '../../widgets/setting_tile.dart';
import '../../widgets/settings_page.dart';
import '../../widgets/settings_builder.dart';
import '../../widgets/settings_section.dart';
import 'app_icon_setting.dart';
import '../livetv/vision_iptv_screen.dart';
import '../../widgets/focusable_list_tile.dart';
import 'settings_utils.dart';
import 'theme_settings_screen.dart';

String _seriesAmbienceLabel(SeriesAmbience mode) => switch(mode){
  SeriesAmbience.trailer=>'Solo tráiler',
  SeriesAmbience.music=>'Solo música',
  SeriesAmbience.both=>'Tráiler y música',
  SeriesAmbience.off=>'Desactivado',
};

int _trailerDelaySeconds(TrailerPreviewDelay value) => switch (value) {
  TrailerPreviewDelay.s1 => 1,
  TrailerPreviewDelay.s2 => 2,
  TrailerPreviewDelay.s3 => 3,
  TrailerPreviewDelay.s4 => 4,
  TrailerPreviewDelay.s5 => 5,
  TrailerPreviewDelay.s7 => 7,
  TrailerPreviewDelay.s10 => 10,
  TrailerPreviewDelay.s15 => 15,
};

int _cycleDelaySeconds(ContinueWatchingCycleDelay value) => switch (value) {
  ContinueWatchingCycleDelay.s3 => 3,
  ContinueWatchingCycleDelay.s5 => 5,
  ContinueWatchingCycleDelay.s7 => 7,
  ContinueWatchingCycleDelay.s10 => 10,
  ContinueWatchingCycleDelay.s15 => 15,
};

class AppearanceSettingsScreen extends StatelessWidget {
  const AppearanceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Hosts the App icon picker and the Supporter sheet it opens. Content
    // builds below the host so they find it instead of falling back to a
    // modal route, which keeps its drag handle and gives no D-pad focus on TV.
    return OverlaySheetHost(canPop: true, child: Builder(builder: _buildContent));
  }

  Widget _buildContent(BuildContext context) {
    // Nullable watch: hosts without the profile session scope (tests) simply
    // never show the Explore toggle, mirroring the tab's own visibility.
    final hasExplore = context.watch<CatalogSourcesProvider?>()?.hasAnySource ?? false;
    return SettingsPage(
      title: Text(t.settings.appearance),
      children: [
        SettingsGroup(
          title: t.settings.display,
          children: [
            _themeSelector(),
            if (AppIconSetting.isShown(context)) const AppIconSetting(),
            if (PlatformDetector.isAutomotive()) _displayScaleSelector(),
            if (Platform.isAndroid) _visualEffectsSelector(context),
          ],
        ),

        SettingsGroup(
          title: t.settings.libraryAndCards,
          children: [
            _viewModeSelector(),
            _densitySelector(),
            _gridSpacingSelector(),
            _episodePosterModeSelector(),
            SettingSwitchTile(
              pref: SettingsService.showEpisodeNumberOnCards,
              icon: Symbols.tag_rounded,
              title: t.settings.showEpisodeNumberOnCards,
              subtitle: t.settings.showEpisodeNumberOnCardsDescription,
            ),
            if (!PlatformDetector.isTV())
              SettingSwitchTile(
                pref: SettingsService.showSeasonPostersOnTabs,
                icon: Symbols.image_rounded,
                title: t.settings.showSeasonPostersOnTabs,
                subtitle: t.settings.showSeasonPostersOnTabsDescription,
              ),
            SettingSwitchTile(
              pref: SettingsService.showHeroFormatBadges,
              icon: Symbols.high_quality_rounded,
              title: t.settings.showHeroFormatBadges,
              subtitle: t.settings.showHeroFormatBadgesDescription,
            ),
            SettingSwitchTile(
              pref: SettingsService.hideSpoilers,
              icon: Symbols.visibility_off_rounded,
              title: t.settings.hideSpoilers,
              subtitle: t.settings.hideSpoilersDescription,
            ),
            SettingSwitchTile(
              pref: SettingsService.showWatchedIndicators,
              icon: Symbols.check_circle_rounded,
              title: t.settings.showWatchedIndicators,
              subtitle: t.settings.showWatchedIndicatorsDescription,
            ),
            if (PlatformDetector.isTV())
              SettingSwitchTile(
                pref: SettingsService.tvFullCardLayout,
                icon: Symbols.image_rounded,
                title: t.settings.tvFullCardLayout,
                subtitle: t.settings.tvFullCardLayoutDescription,
              ),
            if (PlatformDetector.isTV())
              SettingSwitchTile(
                pref: SettingsService.tvDynamicAmbientBackground,
                icon: Symbols.palette_rounded,
                title: 'Fondo ambiental dinámico',
                subtitle: 'Adapta suavemente el fondo a los colores del fanart seleccionado',
              ),
            if (PlatformDetector.isTV())
              SettingSwitchTile(
                pref: SettingsService.tvCornerSpotlightBackdrop,
                icon: Symbols.picture_in_picture_alt_rounded,
                title: t.settings.tvCornerSpotlightBackdrop,
                subtitle: t.settings.tvCornerSpotlightBackdropDescription,
              ),
            if (PlatformDetector.isTV() && Platform.isAndroid)
              SettingSelectionTile<SeriesAmbience>(
                pref: SettingsService.seriesAmbience,
                icon: Symbols.music_note_rounded,
                title: 'Ambientación de series',
                subtitleBuilder: _seriesAmbienceLabel,
                options: [for(final mode in SeriesAmbience.values) DialogOption(value:mode,title:_seriesAmbienceLabel(mode))],
              ),
            if (PlatformDetector.isTV() && Platform.isAndroid)
              SettingSelectionTile<SeriesThemeVolume>(
                pref: SettingsService.seriesThemeVolume,
                icon: Symbols.volume_up_rounded,
                title: 'Volumen música de series',
                subtitleBuilder: (v)=>'${(v.index+1)*10} %',
                options: [for(final v in SeriesThemeVolume.values) DialogOption(value:v,title:'${(v.index+1)*10} %')],
              ),
            if (PlatformDetector.isTV() && Platform.isAndroid)
              SettingSwitchTile(
                pref: SettingsService.plexTrailerPreview,
                icon: Symbols.movie_rounded,
                title: t.settings.plexTrailerPreview,
                subtitle: t.settings.plexTrailerPreviewDescription,
              ),
              SettingValueBuilder<bool>(
                pref: SettingsService.plexTrailerPreview,
                builder: (context, enabled, _) => ExcludeFocus(
                  excluding: !enabled,
                  child: IgnorePointer(
                    ignoring: !enabled,
                    child: Opacity(
                      opacity: enabled ? 1 : 0.45,
                      child: Column(children: [
                        SettingSelectionTile<TrailerPreviewDelay>(
                          pref: SettingsService.plexTrailerPreviewDelay,
                          icon: Symbols.timer_rounded,
                          title: t.settings.plexTrailerPreviewDelay,
                          subtitleBuilder: (v) => '${_trailerDelaySeconds(v)} s',
                          options: [
                            for (final v in TrailerPreviewDelay.values)
                              DialogOption(value: v, title: '${_trailerDelaySeconds(v)} s'),
                          ],
                        ),
                        SettingSwitchTile(
                          pref: SettingsService.plexTrailerPreviewAudio,
                          icon: Symbols.volume_up_rounded,
                          title: t.settings.plexTrailerPreviewAudio,
                          subtitle: t.settings.plexTrailerPreviewAudioDescription,
                          enabled: enabled,
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            if (PlatformDetector.isTV())
              SettingSwitchTile(
                pref: SettingsService.focusGlow,
                icon: Symbols.lightbulb_rounded,
                title: t.settings.focusGlow,
                subtitle: t.settings.focusGlowDescription,
              ),
          ],
        ),

        SettingsGroup(
          title: t.settings.homeScreen,
          children: [
            if (!PlatformDetector.isTV())
              SettingSwitchTile(
                pref: SettingsService.showHeroSection,
                icon: Symbols.featured_play_list_rounded,
                title: t.settings.showHeroSection,
                subtitle: t.settings.showHeroSectionDescription,
              ),
            SettingSwitchTile(
              pref: SettingsService.showAllMyMoviesDiscover,
              icon: Symbols.movie_rounded,
              title: t.settings.showAllMyMoviesDiscover,
              subtitle: t.settings.showAllMyMoviesDiscoverDescription,
            ),
            SettingSwitchTile(
              pref: SettingsService.showAllMySeriesDiscover,
              icon: Symbols.tv_rounded,
              title: t.settings.showAllMySeriesDiscover,
              subtitle: t.settings.showAllMySeriesDiscoverDescription,
            ),
            if (PlatformDetector.isTV()) const _DiscoverIptvSettings(),
            _discoverCatalogSortSelector(movies: true),
            _discoverCatalogSortSelector(movies: false),
            if (PlatformDetector.isTV())
              SettingSwitchTile(
                pref: SettingsService.continueWatchingAutoCycle,
                icon: Symbols.slideshow_rounded,
                title: 'Recorrido automático de Seguir viendo',
                subtitle: 'Recorre los títulos al arrancar, hasta pulsar cualquier botón del mando',
              ),
            if (PlatformDetector.isTV())
              SettingValueBuilder<bool>(
                pref: SettingsService.continueWatchingAutoCycle,
                builder: (context, enabled, _) => ExcludeFocus(
                  excluding: !enabled,
                  child: IgnorePointer(
                    ignoring: !enabled,
                    child: Opacity(
                      opacity: enabled ? 1 : 0.45,
                      child: SettingSelectionTile<ContinueWatchingCycleDelay>(
                        pref: SettingsService.continueWatchingCycleDelay,
                        icon: Symbols.timer_rounded,
                        title: 'Tiempo entre elementos',
                        subtitleBuilder: (v) => '${_cycleDelaySeconds(v)} s (también antes de comenzar)',
                        options: [for (final v in ContinueWatchingCycleDelay.values)
                          DialogOption(value: v, title: '${_cycleDelaySeconds(v)} s')],
                      ),
                    ),
                  ),
                ),
              ),
            _continueWatchingActionSelector(),
            _episodeActionSelector(),
            SettingSwitchTile(
              pref: SettingsService.useGlobalHubs,
              icon: Symbols.home_rounded,
              title: t.settings.useGlobalHubs,
              subtitle: t.settings.useGlobalHubsDescription,
            ),
            SettingSwitchTile(
              pref: SettingsService.showServerNameOnHubs,
              icon: Symbols.dns_rounded,
              title: t.settings.showServerNameOnHubs,
              subtitle: t.settings.showServerNameOnHubsDescription,
            ),
          ],
        ),

        SettingsGroup(
          title: t.settings.navigation,
          children: [
            if (hasExplore)
              SettingSwitchTile(
                pref: SettingsService.showExploreTab,
                icon: Symbols.explore_rounded,
                title: t.settings.showExploreTab,
                subtitle: t.settings.showExploreTabDescription,
              ),
            if (PlatformDetector.shouldUseSideNavigation(context))
              SettingSwitchTile(
                pref: SettingsService.alwaysKeepSidebarOpen,
                icon: Symbols.dock_to_left_rounded,
                title: t.settings.alwaysKeepSidebarOpen,
                subtitle: t.settings.alwaysKeepSidebarOpenDescription,
              ),
            if (PlatformDetector.shouldUseSideNavigation(context))
              SettingSwitchTile(
                pref: SettingsService.groupLibrariesByServer,
                icon: Symbols.dns_rounded,
                title: t.settings.groupLibrariesByServer,
                subtitle: t.settings.groupLibrariesByServerDescription,
              ),
            if (!PlatformDetector.shouldUseSideNavigation(context))
              SettingSwitchTile(
                pref: SettingsService.showNavBarLabels,
                icon: Symbols.label_rounded,
                title: t.settings.showNavBarLabels,
                subtitle: t.settings.showNavBarLabelsDescription,
              ),
            SettingSwitchTile(
              pref: SettingsService.showUnwatchedCount,
              icon: Symbols.counter_1_rounded,
              title: t.settings.showUnwatchedCount,
              subtitle: t.settings.showUnwatchedCountDescription,
            ),
          ],
        ),

        SettingsGroup(
          title: t.settings.liveTv,
          children: [
            SettingSwitchTile(
              pref: SettingsService.liveTvDefaultFavorites,
              icon: Symbols.star_rounded,
              title: t.settings.liveTvDefaultFavorites,
              subtitle: t.settings.liveTvDefaultFavoritesDescription,
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  // Opens the theme picker; the subtitle and icon follow the theme on screen,
  // which is the device's default theme while a stored Supporter theme is
  // locked.
  Widget _themeSelector() {
    return Consumer<ThemeProvider>(
      builder: (context, themeProvider, _) {
        return SettingNavigationTile(
          icon: themeProvider.themeModeIcon,
          title: t.settings.theme,
          subtitle: themeModeLabel(themeProvider.themeMode),
          destinationBuilder: (_) => const ThemeSettingsScreen(),
        );
      },
    );
  }

  // Same label-row-plus-control layout as SegmentedSetting so slider and
  // button-group tiles read as one family inside a SettingsGroup.
  Widget _densitySelector() {
    return SettingValueBuilder<int>(
      pref: SettingsService.libraryDensity,
      builder: (context, density, _) {
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: .start,
            children: [
              Row(
                children: [
                  const AppIcon(Symbols.grid_view_rounded, fill: 1),
                  const SizedBox(width: 16),
                  Text(t.settings.libraryDensity, style: settingsOptionTitleStyle(context)),
                ],
              ),
              const SizedBox(height: 12),
              FocusableSlider(
                value: density.toDouble(),
                min: 1,
                max: 5,
                divisions: 4,
                onChanged: (v) => SettingsService.instance.write(SettingsService.libraryDensity, v.round()),
              ),
              Row(
                mainAxisAlignment: .spaceBetween,
                children: [
                  Text(t.settings.compact, style: theme.textTheme.bodySmall),
                  Text(t.settings.comfortable, style: theme.textTheme.bodySmall),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _displayScaleSelector() {
    return SettingValueBuilder<double>(
      pref: SettingsService.automotiveUiScale,
      builder: (context, scale, _) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: .start,
            children: [
              Row(
                children: [
                  const AppIcon(Symbols.format_size_rounded, fill: 1),
                  const SizedBox(width: 16),
                  Text(t.settings.displayScale, style: settingsOptionTitleStyle(context)),
                  const Spacer(),
                  Text('${scale.toStringAsFixed(2)}×', style: Theme.of(context).textTheme.bodyMedium),
                ],
              ),
              const SizedBox(height: 12),
              FocusableSlider(
                value: scale,
                min: AutomotiveUiScale.min,
                max: AutomotiveUiScale.max,
                divisions: 20,
                onChanged: (value) => SettingsService.instance.write(SettingsService.automotiveUiScale, value),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _viewModeSelector() => SettingSegmentedTile<ViewMode>(
    pref: SettingsService.viewMode,
    icon: Symbols.view_list_rounded,
    title: t.settings.viewMode,
    segments: [
      ButtonSegment(value: ViewMode.grid, label: Text(t.settings.gridView)),
      ButtonSegment(value: ViewMode.list, label: Text(t.settings.listView)),
    ],
  );

  Widget _gridSpacingSelector() => SettingSegmentedTile<GridSpacing>(
    pref: SettingsService.gridSpacing,
    icon: Symbols.padding_rounded,
    title: t.settings.gridSpacing,
    segments: [
      ButtonSegment(value: GridSpacing.tight, label: Text(t.settings.gridSpacingTight)),
      ButtonSegment(value: GridSpacing.normal, label: Text(t.settings.gridSpacingNormal)),
      ButtonSegment(value: GridSpacing.spacious, label: Text(t.settings.gridSpacingSpacious)),
    ],
  );

  Widget _episodePosterModeSelector() => SettingSegmentedTile<EpisodePosterMode>(
    pref: SettingsService.episodePosterMode,
    icon: Symbols.image_rounded,
    title: t.settings.episodePosterMode,
    segments: [
      ButtonSegment(value: EpisodePosterMode.seriesPoster, label: Text(t.settings.seriesPoster)),
      ButtonSegment(value: EpisodePosterMode.seasonPoster, label: Text(t.settings.seasonPoster)),
      ButtonSegment(value: EpisodePosterMode.episodeThumbnail, label: Text(t.settings.episodeThumbnail)),
    ],
  );

  Widget _discoverCatalogSortSelector({required bool movies}) => SettingSegmentedTile<DiscoverCatalogSort>(
    pref: movies ? SettingsService.discoverMoviesSort : SettingsService.discoverSeriesSort,
    icon: Symbols.sort_rounded,
    title: movies ? t.settings.discoverMoviesSort : t.settings.discoverSeriesSort,
    segments: [
      ButtonSegment(value: DiscoverCatalogSort.dateAdded, label: Text(t.settings.discoverSortDateAdded)),
      ButtonSegment(value: DiscoverCatalogSort.releaseDate, label: Text(t.settings.discoverSortReleaseDate)),
      ButtonSegment(value: DiscoverCatalogSort.title, label: Text(t.settings.discoverSortTitle)),
    ],
  );

  Widget _continueWatchingActionSelector() => SettingSegmentedTile<ContinueWatchingAction>(
    pref: SettingsService.continueWatchingAction,
    icon: Symbols.play_circle_rounded,
    title: t.settings.continueWatchingAction,
    segments: [
      ButtonSegment(value: ContinueWatchingAction.play, label: Text(t.settings.continueWatchingPlay)),
      ButtonSegment(value: ContinueWatchingAction.details, label: Text(t.settings.continueWatchingDetails)),
    ],
  );

  Widget _episodeActionSelector() => SettingSegmentedTile<EpisodeAction>(
    pref: SettingsService.episodeAction,
    icon: Symbols.tv_rounded,
    title: t.settings.episodeAction,
    segments: [
      ButtonSegment(value: EpisodeAction.play, label: Text(t.settings.episodePlay)),
      ButtonSegment(value: EpisodeAction.details, label: Text(t.settings.episodeDetails)),
    ],
  );

  String _visualEffectsLabel(VisualEffectsSetting value) => switch (value) {
    VisualEffectsSetting.auto => t.settings.visualEffectsAuto,
    VisualEffectsSetting.full => t.settings.visualEffectsFull,
    VisualEffectsSetting.reduced => t.settings.visualEffectsReduced,
  };

  Widget _visualEffectsSelector(BuildContext context) => SettingSelectionTile<VisualEffectsSetting>(
    pref: SettingsService.visualEffects,
    icon: Symbols.animation_rounded,
    title: t.settings.visualEffects,
    subtitleBuilder: _visualEffectsLabel,
    options: [
      DialogOption(
        value: VisualEffectsSetting.auto,
        title: t.settings.visualEffectsAuto,
        subtitle: t.settings.visualEffectsAutoDescription,
      ),
      DialogOption(value: VisualEffectsSetting.full, title: t.settings.visualEffectsFull),
      DialogOption(
        value: VisualEffectsSetting.reduced,
        title: t.settings.visualEffectsReduced,
        subtitle: t.settings.visualEffectsReducedDescription,
      ),
    ],
  );
}

class _DiscoverIptvSettings extends StatefulWidget {
  const _DiscoverIptvSettings();
  @override
  State<_DiscoverIptvSettings> createState() => _DiscoverIptvSettingsState();
}
class _DiscoverIptvSettingsState extends State<_DiscoverIptvSettings> {
  bool _available = false, _enabled = false, _auto = true, _programme=true;
  int _generation = 0;
  @override
  void initState() { super.initState(); visionDiscoverIptvChanged.addListener(_reload); _reload(); }
  Future<void> _reload() async {
    final generation = ++_generation;
    final available = await visionDiscoverAvailable();
    final enabled = await visionDiscoverIptvEnabled();
    final auto = await visionDiscoverAuto();
    final programme=await visionDiscoverProgramme();
    if (mounted && generation == _generation) setState(() { _available = available; _enabled = available && enabled; _auto = auto; _programme=programme; });
  }
  @override
  void dispose() { visionDiscoverIptvChanged.removeListener(_reload); super.dispose(); }
  @override
  Widget build(BuildContext context) => Column(children: [
    FocusableSwitchListTile(
      secondary: const Icon(Icons.tv),
      title: const Text('Mostrar TV en vivo (Favoritos)'),
      subtitle: Text(_available ? 'Canales favoritos al final de Discover' : 'Configura primero una lista IPTV activa con canales'),
      value: _enabled,
      onChanged: _available ? (value) async { await setVisionDiscoverEnabled(value); await _reload(); } : null,
    ),
    FocusableSwitchListTile(
      secondary: const Icon(Icons.play_circle_outline),
      title: const Text('Reproducción automática de TV en vivo'),
      subtitle: Text(_auto ? 'Iniciar al seleccionar un canal, sin espera' : 'Pulsar OK para iniciar la vista previa; de nuevo para ampliar'),
      value: _auto,
      onChanged: _enabled ? (value) async { await setVisionDiscoverAuto(value); await _reload(); } : null,
    ),
    FocusableSwitchListTile(secondary:const Icon(Icons.subtitles_outlined),title:const Text('Mostrar información del programa en las miniaturas'),subtitle:const Text('Título y barra de progreso de TV en vivo'),value:_programme,onChanged:_enabled?(value)async{await setVisionDiscoverProgramme(value);await _reload();}:null),
  ]);
}
