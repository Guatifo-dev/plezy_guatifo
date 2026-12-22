/// Decision at the two boundaries of the early IPTV next-episode prompt.
/// The prompt countdown is independent of the current stream's remaining time.
enum IptvNextEpisodePolicyAction { hidePromptAndWait, waitForCountdown, advance, keepCurrentEpisode }

/// The early IPTV prompt is a one-shot notice for the lifetime of an episode.
/// Countdown expiry, seeking and completion-latch rearming must not show it again.
bool shouldPresentIptvNextEpisodePrompt({
  required bool alreadyPresented,
  required bool dismissed,
}) =>
    !alreadyPresented && !dismissed;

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
