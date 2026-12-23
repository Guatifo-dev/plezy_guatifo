part of '../../video_player_screen.dart';

const MethodChannel _visionIptvPipNative = MethodChannel('com.plezy/vision_internal_pip');

extension _VideoPlayerPipMethods on VideoPlayerScreenState {
  Future<void> _openIptvPip() async {
    if (!mounted || !Platform.isAndroid || widget.isLive || widget.iptvVodUrl != null || _isExiting.value) return;
    if (_visionIptvPipActive) {
      try {
        await _visionIptvPipNative.invokeMethod<bool>('focus', {'generation': _visionIptvPipGeneration});
      } catch (_) {}
      return;
    }
    final hadVisiblePip = _visionIptvPipActive;
    if (hadVisiblePip) {
      try {
        await _visionIptvPipNative.invokeMethod<void>('visible', {'value': false});
      } catch (_) {}
    }
    final selection = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute<Map<String, dynamic>>(
        builder: (_) => VisionIptvScreen(
          pipSelectionOnly: true,
          pipAlreadyActive: _visionIptvPipActive,
        ),
      ),
    );
    if (!mounted) return;
    if (selection == null) {
      if (hadVisiblePip && _visionIptvPipActive) {
        try {
          await _visionIptvPipNative.invokeMethod<void>('visible', {'value': true});
        } catch (_) {}
      }
      return;
    }
    if (selection['action'] == 'close') {
      await _closeIptvPip();
      return;
    }
    final url = selection['url'] as String?;
    if (url == null || url.isEmpty) return;
    final generation = ++_visionIptvPipGeneration;
    _visionIptvPipDeadline?.cancel();
    _visionIptvPipNative.setMethodCallHandler((call) async {
      if (!mounted || generation != _visionIptvPipGeneration) return null;
      if (call.method == 'focusRequested') {
        if (call.arguments != generation) return false;
        return _serializeIptvPipFocus<bool>(() async {
          // A previous unfocus may still be restoring Plex. Finish it before
          // deciding whether Plex needs pausing for this new focus session.
          await _visionIptvPipAudioTransition;
          await _setIptvPipAudio(true);
          final currentPlayer = player;
          final shouldResumePlex = currentPlayer?.state.playing == true;
          _visionIptvPipResumePlexOnUnfocus = shouldResumePlex;

          if (currentPlayer != null) {
            try {
              // Pause unconditionally: state.playing can briefly be stale
              // during repeated PiP focus/swap transitions. A frozen Plex
              // frame must never conceal audio continuing in the background.
              await _pauseWithPlaybackIntent(currentPlayer);
            } catch (error, stackTrace) {
              _visionIptvPipResumePlexOnUnfocus = false;
              await _setIptvPipAudio(false);
              appLogger.w('Could not pause Plex while entering IPTV PiP focus', error: error, stackTrace: stackTrace);
              return false;
            }
            if (!mounted || generation != _visionIptvPipGeneration || player != currentPlayer) {
              _visionIptvPipResumePlexOnUnfocus = false;
              await _setIptvPipAudio(false);
              return false;
            }
          }
          return true;
        });
      }
      if (call.method == 'swapRequested') {
        if (_visionIptvPipSwapBusy) return false;
        _visionIptvPipSwapBusy = true;
        try {
          if (_visionIptvPipSwapped) {
            // Native swaps the frozen Plex image out and mutes IPTV before
            // Plex audio is restored, preventing any overlap.
            final applied = await _visionIptvPipNative.invokeMethod<bool>('swap');
            if (applied != true || !mounted || generation != _visionIptvPipGeneration) return false;
            _visionIptvPipSwapped = false;
            await _setIptvPipAudio(false);
            final currentPlayer = player;
            if (_visionIptvPipResumePlexOnUnfocus && currentPlayer != null) {
              try {
                await _playWithPlaybackIntent(currentPlayer);
              } catch (error, stackTrace) {
                appLogger.w('Could not resume Plex after restoring fullscreen', error: error, stackTrace: stackTrace);
              }
            }
          } else {
            // Enforce the media hand-off at the exact moment Plex enters PiP.
            // Do not rely only on focusRequested: that callback can have run
            // earlier, or its playback state can be stale during rapid swaps.
            final currentPlayer = player;
            if (currentPlayer != null) {
              _visionIptvPipResumePlexOnUnfocus = true;
              await _setIptvPipAudio(true);
              await _pausePlexAndConfirmForIptvPip(currentPlayer);
            }
            // Explicitly enable the native IPTV decoder's audio output too;
            // muting Plex alone does not guarantee IPTV is audible.
            await _visionIptvPipNative.invokeMethod<void>('audio', {'enabled': true});
            if (!mounted || generation != _visionIptvPipGeneration) return false;
            final applied = await _visionIptvPipNative.invokeMethod<bool>('swap');
            if (applied != true || !mounted || generation != _visionIptvPipGeneration) return false;
            _visionIptvPipSwapped = true;
          }
          return true;
        } catch (error, stackTrace) {
          appLogger.w('Could not swap Plex and IPTV screens', error: error, stackTrace: stackTrace);
          if (mounted) showErrorSnackBar(context, 'No se pudieron intercambiar las pantallas');
          return false;
        } finally {
          _visionIptvPipSwapBusy = false;
        }
      }
      if (call.method == 'audioChanged') {
        final args = call.arguments;
        if (args is Map && args['generation'] == generation) {
          await _setIptvPipAudio(args['enabled'] == true);
        }
        return null;
      }
      if (call.method == 'zapRequested') {
        final args = call.arguments;
        if (args is Map && args['generation'] == generation) {
          final delta = (args['delta'] as num?)?.toInt() ?? 0;
          if (delta != 0) unawaited(_zapIptvPipChannel(delta));
        }
        return true;
      }
      if (call.arguments != generation) return null;
      if (call.method == 'closeRequested') {
        unawaited(() async {
          await _closeIptvPip();
          if (mounted) _screenFocusNode.requestFocus();
        }());
      } else if (call.method == 'focusReleased') {
        _visionIptvPipSwapped = false;
        await _serializeIptvPipFocus<void>(() async {
          // audioChanged(false) is sent immediately before focusReleased.
          // Wait for that queued restore before restarting Plex.
          await _visionIptvPipAudioTransition;
          await _resumePlexAfterIptvPipFocus();
        });
        if (mounted) _screenFocusNode.requestFocus();
      } else if (call.method == 'ready') {
        _visionIptvPipDeadline?.cancel();
        _visionIptvPipDeadline = null;
        _visionIptvPipActive = true;
        _setPlayerState(() {});
      } else if (call.method == 'failed') {
        _setIptvPipAudio(false);
        await _resumePlexAfterIptvPipFocus();
        _visionIptvPipDeadline?.cancel();
        _visionIptvPipDeadline = null;
        _visionIptvPipActive = false;
        _visionIptvPipSwapped = false;
        _visionIptvPipZapChannels = <Map<String, dynamic>>[];
        _visionIptvPipZapIndex = -1;
        _visionIptvPipGeneration++;
        _visionIptvPipNative.setMethodCallHandler(null);
        _setPlayerState(() {});
        showErrorSnackBar(context, 'No se pudo reproducir el canal IPTV en PiP');
      }
    });
    _visionIptvPipDeadline = Timer(const Duration(seconds: 15), () {
      if (!mounted || generation != _visionIptvPipGeneration || !_visionIptvPipActive) return;
      unawaited(_closeIptvPip());
      if (mounted) showErrorSnackBar(context, 'El canal IPTV no llegó a iniciar en PiP');
    });
    try {
      await _visionIptvPipNative.invokeMethod<bool>('open', {
        'url': url,
        'dash': selection['dash'] == true,
        'license': selection['license'],
        'licenseUrl': selection['licenseUrl'],
        'generation': generation,
        'showHint': true,
      });
      final rawZapChannels = selection['zapChannels'];
      _visionIptvPipZapChannels = rawZapChannels is List
          ? rawZapChannels.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
          : <Map<String, dynamic>>[];
      _visionIptvPipZapIndex = (selection['zapIndex'] as num?)?.toInt() ?? -1;
      if (!mounted || generation != _visionIptvPipGeneration) return;
      _visionIptvPipActive = true;
      _setPlayerState(() {});
    } catch (_) {
      if (generation == _visionIptvPipGeneration) {
        await _closeIptvPip();
        if (mounted) showErrorSnackBar(context, 'No se pudo abrir el canal IPTV en PiP');
      }
    }
  }

  Future<void> _zapIptvPipChannel(int delta) async {
    final channels = _visionIptvPipZapChannels;
    if (_visionIptvPipZapBusy || !_visionIptvPipActive || channels.length < 2) return;
    _visionIptvPipZapBusy = true;
    try {
      final current = _visionIptvPipZapIndex < 0 ? 0 : _visionIptvPipZapIndex;
      final next = (current + delta + channels.length) % channels.length;
      final channel = channels[next];
      var url = channel['url'] as String? ?? '';
      if (url.isEmpty) return;
      if (channel['split'] == true) {
        url = await const MethodChannel('plezy/vision_recording')
                .invokeMethod<String>('splitUrl', {'url': url}) ??
            '';
      }
      if (url.isEmpty || !mounted) return;
      await _visionIptvPipNative.invokeMethod<void>('switch', {
        'url': url,
        'dash': channel['dash'] == true,
        'license': channel['license'],
        'licenseUrl': channel['licenseUrl'],
        'generation': _visionIptvPipGeneration,
      });
      _visionIptvPipZapIndex = next;
    } catch (_) {
      if (mounted) showErrorSnackBar(context, 'No se pudo cambiar el canal del PiP');
    } finally {
      _visionIptvPipZapBusy = false;
    }
  }

  Future<T> _serializeIptvPipFocus<T>(Future<T> Function() action) {
    final previous = _visionIptvPipFocusTransition;
    final release = Completer<void>();
    _visionIptvPipFocusTransition = release.future;
    return () async {
      try {
        await previous;
        return await action();
      } finally {
        if (!release.isCompleted) release.complete();
      }
    }();
  }

  /// Pause Plex immediately before its frame is captured for the IPTV swap.
  /// Verify mpv's native pause property rather than trusting a possibly stale
  /// Flutter playback snapshot; otherwise the frozen PiP can hide live audio.
  Future<void> _pausePlexAndConfirmForIptvPip(Player currentPlayer) async {
    await _pauseWithPlaybackIntent(currentPlayer);
    for (var attempt = 0; attempt < 8; attempt++) {
      final pauseState = await currentPlayer.getProperty('pause');
      final normalized = pauseState?.trim().toLowerCase();
      if (normalized == 'yes' || normalized == 'true' || normalized == '1') return;
      await Future<void>.delayed(const Duration(milliseconds: 75));
    }
    throw StateError('Plex did not confirm the paused state before entering IPTV PiP');
  }

  Future<void> _setIptvPipAudio(bool enabled) {
    // Serialize volume transitions. Rapid focus/swap sequences must never let
    // an older restore overtake a newer mute (or vice versa).
    final transition = _visionIptvPipAudioTransition
        .catchError((Object error, StackTrace stackTrace) {
          appLogger.w('Previous IPTV PiP audio transition failed', error: error, stackTrace: stackTrace);
        })
        .then((_) async {
          final controller = _volumeController;
          if (controller == null) return;

          if (enabled) {
            // Save the settled user volume, not a transient pending preview.
            await controller.idle;
            _visionIptvPipSavedPlexVolume ??= controller.value;
            controller.preview(0);
          } else {
            final saved = _visionIptvPipSavedPlexVolume;
            if (saved != null) controller.preview(saved);
            _visionIptvPipSavedPlexVolume = null;
          }

          // Method-channel acknowledgements wait for mpv to apply the target.
          await controller.idle;
        });
    _visionIptvPipAudioTransition = transition;
    return transition;
  }

  Future<void> _closeIptvPip() async {
    _visionIptvPipGeneration++;
    _visionIptvPipSwapped = false;
    _visionIptvPipSwapBusy = false;
    _visionIptvPipDeadline?.cancel();
    _visionIptvPipDeadline = null;
    try {
      await _visionIptvPipNative.invokeMethod<void>('close');
    } catch (_) {}
    // Close the PiP audio source before restoring Plex volume and playback.
    await _setIptvPipAudio(false);
    await _resumePlexAfterIptvPipFocus();
    _visionIptvPipNative.setMethodCallHandler(null);
    _visionIptvPipActive = false;
    _visionIptvPipSwapped = false;
    _visionIptvPipSwapBusy = false;
    _visionIptvPipZapChannels = <Map<String, dynamic>>[];
    _visionIptvPipZapIndex = -1;
    _visionIptvPipZapBusy = false;
    if (mounted) _setPlayerState(() {});
  }

  Future<void> _resumePlexAfterIptvPipFocus() async {
    if (!_visionIptvPipResumePlexOnUnfocus) return;
    _visionIptvPipResumePlexOnUnfocus = false;
    final currentPlayer = player;
    if (!mounted || currentPlayer == null) return;
    try {
      await _playWithPlaybackIntent(currentPlayer);
    } catch (error, stackTrace) {
      appLogger.w('Could not resume Plex after leaving IPTV PiP focus', error: error, stackTrace: stackTrace);
    }
  }

  void _disposeVisionIptvPip() {
    unawaited(_setIptvPipAudio(false));
    _visionIptvPipResumePlexOnUnfocus = false;
    _visionIptvPipGeneration++;
    _visionIptvPipSwapped = false;
    _visionIptvPipSwapBusy = false;
    _visionIptvPipDeadline?.cancel();
    _visionIptvPipDeadline = null;
    _visionIptvPipNative.setMethodCallHandler(null);
    if (_visionIptvPipActive) {
      unawaited(_visionIptvPipNative.invokeMethod<void>('close').then<void>((_) {}, onError: (_) {}));
    }
    _visionIptvPipActive = false;
    _visionIptvPipZapChannels = <Map<String, dynamic>>[];
    _visionIptvPipZapIndex = -1;
    _visionIptvPipZapBusy = false;
  }

  void _attachPipStateListener() {
    _releasePipStateListener ??= bindListenable(PipService().isPipActive, _onPipStateChanged);
  }

  void _detachPipStateListener() {
    _releasePipStateListener?.call();
    _releasePipStateListener = null;
  }

  void _clearAutoPipEnteringCallback() {
    final callback = _autoPipEnteringCallback;
    if (callback != null && identical(PipService.onAutoPipEntering, callback)) {
      PipService.onAutoPipEntering = null;
    }
    _autoPipEnteringCallback = null;
  }

  /// Initialize VideoFilterManager and the PiP methods if not already set up.
  /// Called from both live TV and VOD playback paths.
  Future<void> _initVideoFilterAndPip() async {
    final currentPlayer = player;
    if (!mounted || currentPlayer == null) return;
    if (_videoFilterManager != null && _pipInitialized) {
      _attachPipStateListener();
      return;
    }

    final needsVideoFilter = _videoFilterManager == null;
    final settings = needsVideoFilter ? await SettingsService.getInstance() : null;
    if (!mounted || player != currentPlayer) return;
    final initialPlayerSize = _lastVideoLayoutPlayer == currentPlayer ? _lastVideoLayoutSize : null;

    if (needsVideoFilter && _videoFilterManager == null && settings != null) {
      _videoFilterManager = VideoFilterManager(
        player: currentPlayer,
        // iOS/tvOS and macOS zoom the native video layer; mpv's video-zoom
        // would force vo_avfoundation's Core Image path and kill HDR/DV
        // passthrough.
        nativeVideoZoom: Platform.isIOS || Platform.isMacOS,
        initialBoxFitMode: ScopedPlayerPrefs.resolve(ScopedPlayerPrefs.boxFitMode, _currentMetadata),
        initialZoomScale: ScopedPlayerPrefs.resolve(ScopedPlayerPrefs.videoZoom, _currentMetadata),
        initialPlayerSize: initialPlayerSize,
        // Reads _currentMetadata at invocation time so a cycle after an
        // in-place episode swap keys against the item actually on screen.
        onBoxFitModeChanged: (mode) =>
            unawaited(ScopedPlayerPrefs.write(ScopedPlayerPrefs.boxFitMode, _currentMetadata, mode)),
      );
      unawaited(_videoFilterManager!.updateVideoFilter());
    }

    _pipInitialized = true;
    _attachPipStateListener();
  }

  Future<void> _togglePIPMode() async {
    if (!_pipInitialized) return;

    final supported = await PipService.isSupported();
    if (!supported) {
      _onPipRequestFailed(t.videoControls.pipErrors.notSupported);
      return;
    }

    // If PiP is already active, exit it
    if (PipService().isPipActive.value) {
      await PipService.exit();
      return;
    }

    // Reset video filter to contain mode before entering PiP. Android, iOS,
    // and macOS all reuse the inline video surface/layer for PiP.
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      if (_pipInitialized) _preparePipFiltersForEntry();
      // Wait a frame for the filter change to take effect
      await Future.delayed(const Duration(milliseconds: 50));
    }

    final dims = await _getVideoDimensions();
    final result = await PipService.enter(width: dims.$1, height: dims.$2);
    if (!result.$1) _onPipRequestFailed(result.$2);
  }

  void _onPipRequestFailed(String? error) {
    if (!mounted) return;
    _restorePipFiltersAfterExit();
    showErrorSnackBar(context, error ?? t.videoControls.pipFailed);
  }

  Future<void> _updateAutoPipState({required bool isPlaying}) async {
    if (!_pipInitialized) return;

    if (!isPlaying) {
      await PipService.setAutoPipReady(ready: false);
      return;
    }

    final dims = await _getVideoDimensions();
    await PipService.setAutoPipReady(ready: true, width: dims.$1, height: dims.$2);
  }

  /// Get current video dimensions (display or storage or fallback to viewport)
  Future<(int? width, int? height)> _getVideoDimensions() async {
    final currentPlayer = player;
    int? width;
    int? height;

    try {
      final dwidth = await currentPlayer?.getProperty('dwidth');
      final dheight = await currentPlayer?.getProperty('dheight');
      if (dwidth != null && dheight != null) {
        width = int.tryParse(dwidth);
        height = int.tryParse(dheight);
      }
    } catch (e) {
      appLogger.d('PiP: dwidth/dheight unavailable', error: e);
    }

    if (width == null || height == null) {
      try {
        final videoWidth = await currentPlayer?.getProperty('width');
        final videoHeight = await currentPlayer?.getProperty('height');
        if (videoWidth != null && videoHeight != null) {
          width = int.tryParse(videoWidth);
          height = int.tryParse(videoHeight);
        }
      } catch (e) {
        appLogger.d('PiP: width/height unavailable', error: e);
      }
    }

    final viewport = _lastVideoLayoutPlayer == currentPlayer ? _lastVideoLayoutSize : null;
    width ??= viewport?.width.toInt();
    height ??= viewport?.height.toInt();

    return (width, height);
  }

  void _preparePipFiltersForEntry() {
    if (!mounted) return;
    if (_pipFiltersPrepared) return;
    _pipFiltersPrepared = true;
    _videoFilterManager?.enterPipMode();
  }

  void _restorePipFiltersAfterExit() {
    if (!mounted) {
      _pipFiltersPrepared = false;
      return;
    }

    final filterManager = _videoFilterManager;
    if (filterManager == null) {
      _pipFiltersPrepared = false;
      return;
    }

    final restoreAmbient = filterManager.hadAmbientLightingBeforePip;
    filterManager.exitPipMode();
    if (restoreAmbient) {
      filterManager.clearPipAmbientLightingFlag();
      unawaited(_visualEffects.restoreAmbientLighting());
    }
    _pipFiltersPrepared = false;
  }

  /// Handle PiP state changes to restore video scaling when exiting PiP
  void _onPipStateChanged() {
    if (!mounted || player == null) {
      _detachPipStateListener();
      return;
    }

    final isInPip = PipService().isPipActive.value;
    _setAndroidAutoPipTransitionInFlight(false, reason: 'pip_state_changed');
    _recordLifecycleState('pip_state_changed', action: isInPip ? 'entered' : 'exited');

    if (!_pipInitialized || _videoFilterManager == null) return;

    if (isInPip) {
      _preparePipFiltersForEntry();
    } else {
      _restorePipFiltersAfterExit();
    }
  }
}
