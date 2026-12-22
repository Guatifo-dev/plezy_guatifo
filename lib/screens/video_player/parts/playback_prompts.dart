part of '../../video_player_screen.dart';

extension _VideoPlayerPlaybackPromptMethods on VideoPlayerScreenState {
  /// IPTV providers generally include the credits in the episode duration.
  /// Show the next-episode prompt 30 seconds before EOF; its countdown must
  /// not cut the current episode short when it expires.
  Future<void> _maybePresentIptvNextEpisodePrompt({
    required int positionMs,
    required int durationMs,
  }) async {
    const promptLeadMs = 30000;
    if (widget.iptvVodUrl == null ||
        durationMs <= 0 ||
        durationMs - positionMs > promptLeadMs ||
        positionMs >= durationMs ||
        !_canNavigateMediaItems() ||
        _episode.next == null ||
        _episode.isLoadingNext ||
        _episode.showPlayNextDialog ||
        _showStillWatchingPrompt ||
        _episode.completionLatch.triggered ||
        !shouldPresentIptvNextEpisodePrompt(
          alreadyPresentedInWindow: _episode.iptvNextEpisodePromptPresented,
          dismissed: _episode.iptvNextEpisodeDismissed,
        ) ||
        PipService().isPipActive.value ||
        SleepTimerService().isEndOfVideoMode) {
      return;
    }

    // Latch before awaiting settings so successive position ticks cannot
    // schedule duplicate prompts. IPTV uses the same latch for the early
    // prompt and the eventual EOF signal.
    _episode.completionLatch.latch();
    final expectedPlayer = player;
    final isKeyboardMode = PlatformDetector.isTV() && InputModeTracker.isKeyboardMode(context, listen: false);
    final settings = await SettingsService.getInstance();
    if (!mounted || expectedPlayer == null || player != expectedPlayer ||
        _episode.isLoadingNext || _episode.showPlayNextDialog) {
      return;
    }

    // A seek or source change during the settings read may have moved away
    // from the end. In that case release the latch so a later approach works.
    final nativeDurationMs = expectedPlayer.state.duration.inMilliseconds;
    final metadataDurationMs = _currentMetadata.durationMs ?? widget.metadata.durationMs ?? 0;
    final currentDurationMs = nativeDurationMs > metadataDurationMs ? nativeDurationMs : metadataDurationMs;
    final currentPositionMs = expectedPlayer.state.position.inMilliseconds;
    if (currentDurationMs <= 0 ||
        currentDurationMs - currentPositionMs > promptLeadMs ||
        currentPositionMs >= currentDurationMs ||
        _episode.next == null) {
      _episode.completionLatch.reset();
      return;
    }

    final serverStopped = _progressTracker?.stoppedByServer ?? false;
    final autoPlayEnabled = !serverStopped && settings.read(SettingsService.autoPlayNextEpisode);
    final countdownSeconds = settings.read(SettingsService.playNextCountdown);

    // Suppress the chrome before presenting the modal. Holds used by focused
    // prompt buttons must never raise the OSD while this lock is active.
    _chromeController.setSuppressed(widget.iptvVodUrl != null);
    appLogger.i(
      'IPTV next-episode prompt: showing with '
      '${((currentDurationMs - currentPositionMs) / 1000).round()}s remaining',
    );
    _episode.iptvNextEpisodePromptPresented = true;
    _setPlayerState(() {
      _episode.showPlayNextDialog = true;
      _episode.iptvAutoAdvanceAfterCompletion = autoPlayEnabled;
      _episode.autoPlayCountdown.value =
          autoPlayEnabled && countdownSeconds > 0 ? countdownSeconds : -1;
    });

    if (isKeyboardMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _playNextConfirmFocusNode.requestFocus();
      });
    }
    if (autoPlayEnabled && countdownSeconds > 0) _startAutoPlayTimer();
  }

  void _onVideoCompleted(bool completed, {bool skipAutoPlayCountdown = false}) async {
    if (!completed) return;
    // Live TV streams are continuous — ignore transient EOF events while an
    // HLS playlist refreshes or crosses a discontinuity.
    if (widget.isLive) {
      _logVideoCompleted('live');
      return;
    }
    // Ignore spurious EOF from the old file during an in-place media-source
    // transition (episode swap, transcode restart, channel switch).
    if (_transitionGate.transition != PlaybackTransition.idle) {
      _logVideoCompleted('transition=${_transitionGate.transition.name}');
      return;
    }
    if (_episode.isResolvingCompletionAdjacency) {
      _logVideoCompleted('resolvingAdjacency');
      return;
    }

    // mpv does not flip the `pause` property on EOF, so _onPlayingStateChanged
    // never fires false.  Normalize all playback-dependent state.
    unawaited(_wakelockController.setEnabled(false));
    // A known, positive duration stands in for the EOF position everywhere
    // below — the position stream can stop a beat short of it on EOF.
    final duration = switch (player?.state.duration) {
      final value? when value.inMilliseconds > 0 => value,
      _ => null,
    };
    unawaited(_sendStoppedProgressOnce(positionOverride: duration));
    // The launch receipt is not ended here: the session may go on to the next
    // episode in place, and a receipt marked `completed` now would report the
    // finished item while the next one plays. It reads the live EOF state
    // meanwhile and ends `completed` from _retireLaunchObserver when the
    // screen leaves on this item.
    _mediaControls.pushPlaybackState();
    unawaited(DiscordRPCService.instance.pausePlayback());
    // The item finished, so real-time trackers get a terminal report now rather
    // than whenever the screen happens to tear down: a completion prompt or
    // end-of-video sleep timer can leave it open for minutes, and until then
    // the service would still show the item as playing. Seed the known duration
    // first. A later dispose or in-place reload finds no context and does
    // nothing.
    if (duration != null) {
      TrackerCoordinator.instance.updatePosition(duration);
    }
    unawaited(TrackerCoordinator.instance.stopPlayback());
    if (_autoPipEnabled) {
      unawaited(_updateAutoPipState(isPlaying: false));
    }

    // End-of-video sleep timer takes precedence over autoplay / next-episode
    // dialogs: the user explicitly asked to stop after this item.
    final sleepTimerService = SleepTimerService();
    if (sleepTimerService.isEndOfVideoMode && !_episode.completionLatch.triggered) {
      _logVideoCompleted('sleepTimer');
      _episode.completionLatch.latch();
      sleepTimerService.notifyVideoCompleted();
      return;
    }
    if (widget.iptvVodUrl != null &&
        iptvNextEpisodeActionOnNaturalCompletion(
              countdownActive: _episode.autoPlayTimer?.isActive == true && _episode.showPlayNextDialog,
              dismissed: _episode.iptvNextEpisodeDismissed,
            ) ==
            IptvNextEpisodePolicyAction.keepCurrentEpisode) {
      // The viewer dismissed the early prompt, so natural EOF is a decision
      // to return to the series page, not to park on the finished player frame.
      // Use the same route-exit path as other completed items with no next item.
      _episode.completionLatch.latch();
      _logVideoCompleted('iptvPromptDismissed; action=returnToSeries');
      unawaited(_handleBackButton());
      return;
    }
    if (!_canNavigateMediaItems()) {
      _logVideoCompleted('cannotNavigate');
      if (!_episode.completionLatch.triggered) _episode.completionLatch.latch();
      return;
    }

    // IPTV's early prompt may have timed out while the episode was still
    // playing. Defer the actual transition until this natural EOF instead of
    // cutting the remaining seconds off when the countdown reaches zero.
    if (widget.iptvVodUrl != null && _episode.iptvAutoAdvanceAfterCompletion) {
      _episode.iptvNaturalCompletionReached = true;
      // If the configured countdown is still visible, let it finish. If it
      // already expired (or was configured as zero), this EOF is the moment
      // to perform the deferred transition.
      final decision = iptvNextEpisodeActionOnNaturalCompletion(
        countdownActive:
            _episode.autoPlayTimer?.isActive == true && _episode.showPlayNextDialog,
      );
      if (decision == IptvNextEpisodePolicyAction.advance) {
        _episode.iptvAutoAdvanceAfterCompletion = false;
        _logVideoCompleted('action=iptvDeferredAutoplay');
        unawaited(_playNext());
      } else {
        _logVideoCompleted('action=iptvAwaitingPromptCountdown');
      }
      return;
    }

    var navigationAction = completionNavigationAction(
      hasNext: _episode.next != null,
      adjacentStatus: _episode.nextStatus,
    );
    if (navigationAction == CompletionNavigationAction.retryAdjacent) {
      _logVideoCompleted('action=retryAdjacent');
      _episode.isResolvingCompletionAdjacency = true;
      try {
        await _loadAdjacentEpisodes();
      } finally {
        _episode.isResolvingCompletionAdjacency = false;
      }
      if (!mounted) return;
      navigationAction = completionNavigationAction(
        hasNext: _episode.next != null,
        adjacentStatus: _episode.nextStatus,
      );
      if (navigationAction == CompletionNavigationAction.retryAdjacent) {
        _logVideoCompleted('action=retryAdjacent latched');
        _episode.completionLatch.latch();
        showGlobalErrorSnackBar(t.messages.errorLoadingSeries);
        return;
      }
    }

    if (navigationAction == CompletionNavigationAction.presentNext &&
        !_episode.showPlayNextDialog &&
        !_showStillWatchingPrompt &&
        !_episode.completionLatch.triggered) {
      _episode.completionLatch.latch();

      // The server ended this item's session (a Plex admin stop) and nobody
      // has touched playback since: the buffered item was allowed to finish,
      // but starting the next one on the viewer's behalf is not. The prompt
      // waits for a person instead of counting down.
      final serverStopped = _progressTracker?.stoppedByServer ?? false;

      // PiP: skip dialog (user can't interact), auto-play immediately
      if (PipService().isPipActive.value && !serverStopped) {
        _logVideoCompleted('action=presentNext pip');
        unawaited(_playNext());
        return;
      }

      // Capture keyboard mode before async gap
      final isKeyboardMode = PlatformDetector.isTV() && InputModeTracker.isKeyboardMode(context, listen: false);

      final settings = await SettingsService.getInstance();
      if (!mounted) return;
      final autoPlayEnabled = !serverStopped && settings.read(SettingsService.autoPlayNextEpisode);
      final countdownSeconds = settings.read(SettingsService.playNextCountdown);

      // A zero countdown (#1827) behaves like the PiP path above: no prompt,
      // straight into the next episode.
      if (autoPlayEnabled && (skipAutoPlayCountdown || countdownSeconds == 0)) {
        _logVideoCompleted('action=presentNext autoplay');
        unawaited(_playNext());
        return;
      }

      _logVideoCompleted(serverStopped ? 'action=presentNext prompt serverStopped' : 'action=presentNext prompt');
      _chromeController.setSuppressed(widget.iptvVodUrl != null);
      _setPlayerState(() {
        _episode.showPlayNextDialog = true;
        _episode.autoPlayCountdown.value = autoPlayEnabled ? countdownSeconds : -1;
      });

      // Auto-focus Play Next button on TV when dialog appears (only in keyboard/TV mode)
      if (isKeyboardMode) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _playNextConfirmFocusNode.requestFocus();
          }
        });
      }

      if (autoPlayEnabled) {
        _startAutoPlayTimer();
      }
    } else if (navigationAction == CompletionNavigationAction.exit && !_episode.completionLatch.triggered) {
      _logVideoCompleted('action=exit');
      _episode.completionLatch.latch();
      unawaited(_handleBackButton());
    } else {
      _logVideoCompleted('action=${navigationAction.name} latched');
    }
  }

  /// The completion chain used to run silently; one line per accepted EOF
  /// names what the screen decided, for field diagnosis of items that never
  /// advance or exit.
  void _logVideoCompleted(String branch) {
    final state = player?.state;
    appLogger.i(
      'Video completed: $branch '
      '(position=${state?.position.inMilliseconds}ms duration=${state?.duration.inMilliseconds}ms)',
    );
  }

  void _startAutoPlayTimer() {
    if (!_canNavigateMediaItems()) return;
    _episode.autoPlayTimer?.cancel();
    _episode.autoPlayTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      // Nobody can answer the prompt from the background on a platform that
      // pauses there, or from behind the resume profile picker, and advancing
      // would start the next episode behind the viewer's back; the countdown
      // holds until they return.
      if (_playNextPromptOutOfSight()) return;
      final nextCountdown = _episode.autoPlayCountdown.value - 1;
      _episode.autoPlayCountdown.value = nextCountdown;
      if (nextCountdown <= 0) {
        timer.cancel();
        if (widget.iptvVodUrl != null && _episode.iptvAutoAdvanceAfterCompletion) {
          final decision = iptvNextEpisodeActionOnCountdownExpired(
            naturalCompletionReached: _episode.iptvNaturalCompletionReached,
          );
          if (decision == IptvNextEpisodePolicyAction.advance) {
            _episode.iptvAutoAdvanceAfterCompletion = false;
            _chromeController.setSuppressed(false);
            _playNext();
          } else {
            _chromeController.setSuppressed(false);
            // The early IPTV prompt is only a heads-up. Hide it now, but keep
            // the current stream playing until its own completion event.
            _unfocusPlayNextPrompt();
            _setPlayerState(() {
              _episode.showPlayNextDialog = false;
              _episode.autoPlayCountdown.value = -1;
            });
            appLogger.i('IPTV next-episode countdown expired; waiting for natural EOF');
          }
        } else {
          _playNext();
        }
      }
    });
  }

  /// Whether the Play Next prompt is out of the viewer's sight: the resume
  /// profile picker covers the player, or the app is in the background on a
  /// platform that pauses playback there ([shouldPauseVideoForBackground]).
  /// PiP stays visible, and its own path advances without a prompt.
  bool _playNextPromptOutOfSight() {
    if (_playbackHeldForProfileSelection) return true;
    if (PipService().isPipActive.value) return false;
    final isAutomotive = PlatformDetector.isAutomotive();
    final state = WidgetsBinding.instance.lifecycleState;
    final backgrounded =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        // A car reports its background transition as inactive (see
        // didChangeAppLifecycleState).
        (isAutomotive && state == AppLifecycleState.inactive);
    return backgrounded &&
        shouldPauseVideoForBackground(
          isHandheld: PlatformDetector.isMobile(context),
          isTv: PlatformDetector.isTV(),
          isAutomotive: isAutomotive,
        );
  }

  /// Re-present the Play Next prompt after an EOF-driven advance failed on a
  /// transient server blip (#1867).
  ///
  /// The failed reload rolled back to the finished episode's last frame, so
  /// without a prompt the screen parks black until the device sleeps — while
  /// a retry seconds later typically succeeds (skipping manually did exactly
  /// that). [playNextRetryPresentation] owns the decision: only EOF-driven
  /// advances that failed with [PlaybackFailureReason.serverUnavailable]
  /// qualify, the auto-play countdown re-fires [_playNext] up to
  /// [maxPlayNextTransientRetries] times, and after that (with auto-play
  /// off, or in a Watch Together session) the prompt waits for a manual
  /// retry.
  void _presentPlayNextRetryPrompt({required bool wasAtCompletion}) async {
    if (!mounted || !_canNavigateMediaItems()) return;
    if (_episode.isLoadingNext || _episode.showPlayNextDialog || _showStillWatchingPrompt) return;

    // Capture keyboard mode before the async gap, same as _onVideoCompleted.
    final isKeyboardMode = PlatformDetector.isTV() && InputModeTracker.isKeyboardMode(context, listen: false);
    final settings = await SettingsService.getInstance();
    if (!mounted || _episode.isLoadingNext || _episode.showPlayNextDialog) return;

    final presentation = playNextRetryPresentation(
      wasAtCompletion: wasAtCompletion,
      failureReason: _episode.lastReloadFailureReason,
      hasNext: _episode.next != null,
      autoPlayEnabled: settings.read(SettingsService.autoPlayNextEpisode),
      inWatchTogetherSession: _watchTogetherRoom() != null,
      autoRetriesUsed: _episode.playNextTransientRetryCount,
    );
    if (presentation == PlayNextRetryPresentation.none) return;

    // The failed reload's rollback reset the latch; re-latch so a duplicate
    // EOF signal from the parked stream cannot stack a second prompt on top.
    if (!_episode.completionLatch.triggered) _episode.completionLatch.latch();

    final countdown = presentation == PlayNextRetryPresentation.countdown;
    if (countdown) _episode.playNextTransientRetryCount++;

    _chromeController.setSuppressed(widget.iptvVodUrl != null);
    _setPlayerState(() {
      _episode.showPlayNextDialog = true;
      // Deliberately not [SettingsService.playNextCountdown]: this countdown
      // spaces transient-failure retries (see completion_latch.dart), so a
      // user preference of 0 must not collapse it into a hot retry loop.
      _episode.autoPlayCountdown.value = countdown ? 5 : -1;
    });

    if (isKeyboardMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _playNextConfirmFocusNode.requestFocus();
      });
    }

    if (countdown) _startAutoPlayTimer();
  }

  /// Put the Play Next prompt back after a reload of the same item cleared it
  /// (TV background suspend restore), resuming its countdown where it held;
  /// a countdown of -1 means auto-play was off and the prompt waits.
  Future<void> _restorePlayNextPrompt({required int countdown}) async {
    if (!mounted || !_canNavigateMediaItems()) return;
    if (_episode.isLoadingNext || _episode.showPlayNextDialog || _showStillWatchingPrompt) return;

    // The restored stream sits at the finished episode's end; its EOF must
    // not raise a second prompt while this one is being put back.
    if (!_episode.completionLatch.triggered) _episode.completionLatch.latch();

    // The reload dropped the adjacent episodes and re-resolves them in the
    // background; the prompt needs its target now.
    if (_episode.next == null) {
      final metadata = _currentMetadata;
      await _loadAdjacentEpisodes(metadata: metadata);
      if (!mounted || _currentMetadata != metadata) return;
    }
    if (_episode.isLoadingNext || _episode.showPlayNextDialog || _showStillWatchingPrompt) return;
    if (_episode.next == null) {
      // Nothing to advance to after all: hand the parked end back to the
      // ordinary completion flow, which retries or exits.
      _episode.completionLatch.reset();
      return;
    }

    final remaining = countdown == 0 ? 1 : countdown;
    _chromeController.setSuppressed(widget.iptvVodUrl != null);
    _setPlayerState(() {
      _episode.showPlayNextDialog = true;
      _episode.autoPlayCountdown.value = remaining;
    });

    if (PlatformDetector.isTV() && InputModeTracker.isKeyboardMode(context, listen: false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _playNextConfirmFocusNode.requestFocus();
      });
    }

    if (remaining > 0) _startAutoPlayTimer();
  }

  void _cancelAutoPlay() {
    if (_shuttingDown) return;
    _episode.autoPlayTimer?.cancel();
    _episode.autoPlayTimer = null;
    _unfocusPlayNextPrompt();
    if (widget.iptvVodUrl != null) {
      if (_episode.iptvNextEpisodeDismissed) return;
      _episode.iptvNextEpisodeDismissed = true;
      // Keep suppression through the current remote key dispatch. Otherwise
      // the same OK/Back event can bubble to the player surface after the
      // prompt unmounts and immediately raise the OSD again.
      // Cancel/Back dismisses the early prompt and opts out of autoplay for
      // this episode. Keep the player and current stream untouched.
      _episode.iptvAutoAdvanceAfterCompletion = false;
      _episode.iptvNaturalCompletionReached = false;
      _setPlayerState(() {
        _episode.showPlayNextDialog = false;
        _episode.autoPlayCountdown.value = -1;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_episode.showPlayNextDialog) _chromeController.setSuppressed(false);
      });
      return;
    }
    _progressTracker?.resumeAfterStoppedReport();
    // Plex retains its existing dismiss-only behavior.
    _setPlayerState(() {
      _episode.showPlayNextDialog = false;
    });
  }

  void _dismissPlaybackPromptForBack() {
    if (_episode.showPlayNextDialog) {
      _cancelAutoPlay();
      return;
    }
    if (_showStillWatchingPrompt) {
      _dismissStillWatching();
    }
  }

  /// Re-arm the end-of-video latch so Play Next can fire again. Callers
  /// decide *when* it is safe to re-arm (media reloaded, or playback moved
  /// back out of the end region); the latch itself refuses while a prompt
  /// or countdown is active.
  void _rearmCompletionLatch() {
    _episode.completionLatch.rearmIfClear(
      promptVisible: _episode.showPlayNextDialog,
      countdownActive: _episode.autoPlayTimer?.isActive == true,
    );
  }

  void _showStillWatchingDialog() {
    // Don't show if auto-play dialog is already visible
    if (_episode.showPlayNextDialog) return;

    final isKeyboardMode = PlatformDetector.isTV() && InputModeTracker.isKeyboardMode(context, listen: false);

    _setPlayerState(() {
      _showStillWatchingPrompt = true;
      _stillWatchingCountdown.value = 30;
    });

    if (isKeyboardMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _stillWatchingContinueFocusNode.requestFocus();
      });
    }

    _stillWatchingTimer?.cancel();
    _stillWatchingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final nextCountdown = _stillWatchingCountdown.value - 1;
      _stillWatchingCountdown.value = nextCountdown;
      if (nextCountdown <= 0) {
        timer.cancel();
        _onStillWatchingTimeout();
      }
    });
  }

  void _onStillWatchingTimeout() {
    _unfocusStillWatchingPrompt();
    final currentPlayer = player;
    if (currentPlayer != null) {
      _dispatchPlaybackIntent(_pauseWithPlaybackIntent(currentPlayer), source: 'Still watching');
    }
    _setPlayerState(() {
      _showStillWatchingPrompt = false;
    });
  }

  void _onStillWatchingContinue() {
    _stillWatchingTimer?.cancel();
    _unfocusStillWatchingPrompt();
    SleepTimerService().restartTimer();
    _setPlayerState(() {
      _showStillWatchingPrompt = false;
    });
  }

  void _onStillWatchingPause() {
    _stillWatchingTimer?.cancel();
    _unfocusStillWatchingPrompt();
    final currentPlayer = player;
    if (currentPlayer != null) {
      _dispatchPlaybackIntent(_pauseWithPlaybackIntent(currentPlayer), source: 'Still watching');
    }
    _setPlayerState(() {
      _showStillWatchingPrompt = false;
    });
  }

  void _dismissStillWatching() {
    _stillWatchingTimer?.cancel();
    if (_showStillWatchingPrompt) {
      _unfocusStillWatchingPrompt();
      // Back or a next-episode action on the visible prompt is the same
      // "still watching" acknowledgement as Continue: re-arm the sleep timer.
      // Guarded on prompt visibility — ordinary navigation also dismisses
      // here and must leave an armed timer untouched.
      SleepTimerService().restartTimer();
      _setPlayerState(() {
        _showStillWatchingPrompt = false;
      });
    }
  }

  void _unfocusPlayNextPrompt() {
    _playNextCancelFocusNode.unfocus();
    _playNextConfirmFocusNode.unfocus();
  }

  void _unfocusStillWatchingPrompt() {
    _stillWatchingPauseFocusNode.unfocus();
    _stillWatchingContinueFocusNode.unfocus();
  }
}
