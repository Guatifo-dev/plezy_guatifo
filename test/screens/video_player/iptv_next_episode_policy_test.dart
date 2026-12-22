import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/screens/video_player/iptv_next_episode_policy.dart';

void main() {
  group('IPTV next-episode prompt timing', () {
    test('countdown expiry before EOF hides the prompt and waits for natural completion', () {
      expect(
        iptvNextEpisodeActionOnCountdownExpired(naturalCompletionReached: false),
        IptvNextEpisodePolicyAction.hidePromptAndWait,
      );
    });

    test('countdown expiry after EOF advances immediately', () {
      expect(
        iptvNextEpisodeActionOnCountdownExpired(naturalCompletionReached: true),
        IptvNextEpisodePolicyAction.advance,
      );
    });

    test('natural completion stays on the current episode after prompt dismissal', () {
      expect(
        iptvNextEpisodeActionOnNaturalCompletion(countdownActive: false, dismissed: true),
        IptvNextEpisodePolicyAction.keepCurrentEpisode,
      );
    });

    test('natural completion waits while the visible countdown is still active', () {
      expect(
        iptvNextEpisodeActionOnNaturalCompletion(countdownActive: true),
        IptvNextEpisodePolicyAction.waitForCountdown,
      );
    });

    test('natural completion advances when there is no active countdown', () {
      expect(
        iptvNextEpisodeActionOnNaturalCompletion(countdownActive: false),
        IptvNextEpisodePolicyAction.advance,
      );
    });
  });
}
