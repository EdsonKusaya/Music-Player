import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

class CadenceAudioHandler extends BaseAudioHandler with SeekHandler {
  CadenceAudioHandler(this.player) {
    _playbackSubscription = player.playbackEventStream.listen(_broadcastState);
    _sequenceSubscription = player.sequenceStateStream.listen(_broadcastQueue);
  }

  final AudioPlayer player;
  late final StreamSubscription<PlaybackEvent> _playbackSubscription;
  late final StreamSubscription<SequenceState?> _sequenceSubscription;

  MediaItem _itemFromSource(IndexedAudioSource source, int index) {
    final tag = source.tag;
    if (tag is MediaItem) return tag;
    return MediaItem(id: index.toString(), title: 'Unknown track');
  }

  void _broadcastQueue(SequenceState? state) {
    if (state == null) return;
    final items = state.sequence
        .asMap()
        .entries
        .map((entry) => _itemFromSource(entry.value, entry.key))
        .toList();
    queue.add(items);
    final currentIndex = state.currentIndex;
    if (currentIndex != null && currentIndex >= 0 && currentIndex < items.length) {
      mediaItem.add(items[currentIndex]);
    }
  }

  void _broadcastState(PlaybackEvent event) {
    final currentIndex = event.currentIndex;
    final hasPrevious = currentIndex != null && currentIndex > 0;
    final hasNext = currentIndex != null && currentIndex < player.sequence.length - 1;
    playbackState.add(PlaybackState(
      controls: [
        if (hasPrevious) MediaControl.skipToPrevious,
        player.playing ? MediaControl.pause : MediaControl.play,
        if (hasNext) MediaControl.skipToNext,
      ],
      systemActions: const {MediaAction.seek, MediaAction.seekForward, MediaAction.seekBackward},
      androidCompactActionIndices: hasPrevious && hasNext ? const [0, 1, 2] : const [0],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[player.processingState]!,
      playing: player.playing,
      updatePosition: player.position,
      bufferedPosition: player.bufferedPosition,
      speed: player.speed,
      queueIndex: currentIndex,
    ));
  }

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> stop() async {
    await player.stop();
    await super.stop();
  }

  @override
  Future<void> skipToNext() async {
    if (player.hasNext) await player.seekToNext();
  }

  @override
  Future<void> skipToPrevious() async {
    if (player.hasPrevious) await player.seekToPrevious();
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index >= 0 && index < player.sequence.length) {
      await player.seek(Duration.zero, index: index);
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) {
    final mode = switch (repeatMode) {
      AudioServiceRepeatMode.one => LoopMode.one,
      AudioServiceRepeatMode.all || AudioServiceRepeatMode.group => LoopMode.all,
      _ => LoopMode.off,
    };
    return player.setLoopMode(mode);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final enabled = shuffleMode == AudioServiceShuffleMode.all ||
        shuffleMode == AudioServiceShuffleMode.group;
    await player.setShuffleModeEnabled(enabled);
    if (enabled) await player.shuffle();
  }

  @override
  Future<void> setSpeed(double speed) => player.setSpeed(speed);

  @override
  Future<void> onTaskRemoved() async {
    await player.stop();
    await super.onTaskRemoved();
  }

  Future<void> dispose() async {
    await _playbackSubscription.cancel();
    await _sequenceSubscription.cancel();
  }
}
