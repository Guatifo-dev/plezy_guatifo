/// Decision at the two boundaries of the early IPTV next-episode prompt.
/// The prompt countdown is independent of the current stream's remaining time.
enum IptvNextEpisodePolicyAction { hidePromptAndWait, waitForCountdown, advance, keepCurrentEpisode }

/// The early IPTV prompt can appear once per visit to the final 30s window.
/// Leaving that window by seeking backwards makes it eligible again.
bool shouldPresentIptvNextEpisodePrompt({
  required bool alreadyPresentedInWindow,
  required bool dismissed,
}) =>
    !alreadyPresentedInWindow && !dismissed;

/// Re-arm the prompt after the playhead leaves the final 30s window.
bool shouldRearmIptvNextEpisodePrompt({
  required int positionMs,
  required int durationMs,
}) =>
    durationMs > 0 && positionMs < durationMs - 30000;

/// When the prompt countdown expires, only advance immediately if the current
/// episode has already reached its natural end.
IptvNextEpisodePolicyAction iptvNextEpisodeActionOnCountdownExpired({
  required bool naturalCompletionReached,
}) =>
    naturalCompletionReached
        ? IptvNextEpisodePolicyAction.advance
        : IptvNextEpisodePolicyAction.hidePromptAndWait;

/// When the episode reaches EOF first, allow a still-running visible countdown
/// to finish; otherwise the next episode can start now.
IptvNextEpisodePolicyAction iptvNextEpisodeActionOnNaturalCompletion({
  required bool countdownActive,
  bool dismissed = false,
}) {
  if (dismissed) return IptvNextEpisodePolicyAction.keepCurrentEpisode;
  return countdownActive
      ? IptvNextEpisodePolicyAction.waitForCountdown
      : IptvNextEpisodePolicyAction.advance;
}
