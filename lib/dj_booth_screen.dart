import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import 'models/track.dart';

const _boothAccent = Color(0xFFF59E0B);

class DjBoothScreen extends StatefulWidget {
  const DjBoothScreen({required this.tracks, super.key});

  final List<Track> tracks;

  @override
  State<DjBoothScreen> createState() => _DjBoothScreenState();
}

class _DjBoothScreenState extends State<DjBoothScreen> {
  final AudioPlayer _deckA = AudioPlayer();
  final AudioPlayer _deckB = AudioPlayer();
  Track? _trackA;
  Track? _trackB;
  double _crossfader = 0.5;
  double _masterVolume = 0.8;
  double _tempoA = 1;
  double _tempoB = 1;

  @override
  void initState() {
    super.initState();
    _applyDeckVolumes();
  }

  @override
  void dispose() {
    _deckA.dispose();
    _deckB.dispose();
    super.dispose();
  }

  AudioPlayer _playerFor(String deck) => deck == 'A' ? _deckA : _deckB;

  Future<void> _loadTrack(String deck, Track track) async {
    final player = _playerFor(deck);
    try {
      await player.setAudioSource(AudioSource.uri(Uri.file(track.path)));
      await player.setSpeed(deck == 'A' ? _tempoA : _tempoB);
      if (!mounted) return;
      setState(() {
        if (deck == 'A') {
          _trackA = track;
        } else {
          _trackB = track;
        }
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load ${track.title}.')),
      );
    }
  }

  Future<void> _applyDeckVolumes() async {
    await _deckA.setVolume(_masterVolume * (1 - _crossfader));
    await _deckB.setVolume(_masterVolume * _crossfader);
  }

  Future<void> _setCrossfader(double value) async {
    setState(() => _crossfader = value);
    await _applyDeckVolumes();
  }

  Future<void> _setMasterVolume(double value) async {
    setState(() => _masterVolume = value);
    await _applyDeckVolumes();
  }

  Future<void> _setTempo(String deck, double value) async {
    setState(() {
      if (deck == 'A') {
        _tempoA = value;
      } else {
        _tempoB = value;
      }
    });
    await _playerFor(deck).setSpeed(value);
  }

  Future<void> _cue(String deck) async {
    final player = _playerFor(deck);
    await player.pause();
    await player.seek(Duration.zero);
  }

  Widget _deckCard(String deck, AudioPlayer player, Track? selectedTrack) {
    final isDeckA = deck == 'A';
    final tempo = isDeckA ? _tempoA : _tempoB;
    return Card(
      color: const Color(0xFF151820),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0x1FF59E0B),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: Text(deck, style: const TextStyle(color: _boothAccent, fontWeight: FontWeight.w800, fontSize: 18)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('DECK $deck', style: const TextStyle(letterSpacing: 1.5, fontWeight: FontWeight.w700)),
                ),
                StreamBuilder<PlayerState>(
                  stream: player.playerStateStream,
                  initialData: player.playerState,
                  builder: (context, snapshot) {
                    final playing = snapshot.data?.playing ?? false;
                    return Text(
                      playing ? 'PLAYING' : 'READY',
                      style: TextStyle(
                        color: playing ? _boothAccent : const Color(0xFF989CA8),
                        fontSize: 10,
                        letterSpacing: 1.2,
                        fontWeight: FontWeight.w700,
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              value: selectedTrack?.id,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Load a track',
                prefixIcon: Icon(Icons.library_music_rounded),
              ),
              items: widget.tracks
                  .map((track) => DropdownMenuItem<String>(
                        value: track.id,
                        child: Text(
                          '${track.title}  ·  ${track.artist}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ))
                  .toList(),
              onChanged: widget.tracks.isEmpty
                  ? null
                  : (id) {
                      if (id == null) return;
                      final track = widget.tracks.firstWhere((item) => item.id == id);
                      _loadTrack(deck, track);
                    },
            ),
            const SizedBox(height: 12),
            if (selectedTrack == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('Choose a track from your library to load this deck.', style: TextStyle(color: Color(0xFF989CA8))),
              )
            else
              Text(
                selectedTrack.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            StreamBuilder<Duration?>(
              stream: player.durationStream,
              initialData: player.duration,
              builder: (context, durationSnapshot) => StreamBuilder<Duration>(
                stream: player.positionStream,
                initialData: player.position,
                builder: (context, positionSnapshot) {
                  final duration = durationSnapshot.data ?? Duration.zero;
                  final position = positionSnapshot.data ?? Duration.zero;
                  final max = duration.inMilliseconds.toDouble();
                  final value = position.inMilliseconds.toDouble().clamp(0.0, max > 0 ? max : 1.0);
                  return Column(
                    children: [
                      Slider(
                        value: value,
                        min: 0,
                        max: max > 0 ? max : 1,
                        activeColor: _boothAccent,
                        onChanged: selectedTrack == null || max <= 0
                            ? null
                            : (next) => player.seek(Duration(milliseconds: next.round())),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(_formatDuration(position), style: const TextStyle(color: Color(0xFF989CA8), fontSize: 12)),
                            Text(_formatDuration(duration), style: const TextStyle(color: Color(0xFF989CA8), fontSize: 12)),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton.filledTonal(
                  tooltip: 'Cue deck $deck to the start',
                  onPressed: selectedTrack == null ? null : () => _cue(deck),
                  icon: const Icon(Icons.replay_rounded),
                ),
                const SizedBox(width: 18),
                StreamBuilder<PlayerState>(
                  stream: player.playerStateStream,
                  initialData: player.playerState,
                  builder: (context, snapshot) {
                    final playing = snapshot.data?.playing ?? false;
                    return IconButton.filled(
                      tooltip: playing ? 'Pause deck $deck' : 'Play deck $deck',
                      onPressed: selectedTrack == null
                          ? null
                          : () async {
                              if (playing) {
                                await player.pause();
                              } else {
                                if (player.processingState == ProcessingState.completed) {
                                  await player.seek(Duration.zero);
                                }
                                await player.play();
                              }
                            },
                      icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                      style: IconButton.styleFrom(
                        backgroundColor: _boothAccent,
                        foregroundColor: const Color(0xFF0C0D10),
                        minimumSize: const Size(56, 56),
                      ),
                    );
                  },
                ),
                const SizedBox(width: 18),
                IconButton.filledTonal(
                  tooltip: 'Stop deck $deck',
                  onPressed: selectedTrack == null
                      ? null
                      : () async {
                          await player.pause();
                          await player.seek(Duration.zero);
                        },
                  icon: const Icon(Icons.stop_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.speed_rounded, color: Color(0xFF989CA8)),
                const SizedBox(width: 8),
                Expanded(
                  child: Slider(
                    value: tempo,
                    min: 0.8,
                    max: 1.2,
                    divisions: 40,
                    activeColor: _boothAccent,
                    onChanged: (value) => _setTempo(deck, value),
                  ),
                ),
                SizedBox(
                  width: 52,
                  child: Text('${((tempo - 1) * 100).toStringAsFixed(0)}%',
                      textAlign: TextAlign.end, style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const Center(
              child: Text('Tempo adjustment', style: TextStyle(fontSize: 11, color: Color(0xFF989CA8))),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('DJ booth'),
          actions: [
            IconButton(
              tooltip: 'Stop both decks',
              onPressed: () async {
                await _deckA.stop();
                await _deckB.stop();
              },
              icon: const Icon(Icons.stop_circle_outlined),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              Card(
                color: const Color(0xFF191C24),
                child: const ListTile(
                  leading: Icon(Icons.graphic_eq_rounded, color: _boothAccent),
                  title: Text('Mix two tracks live'),
                  subtitle: Text('Load a song on each deck, set their tempo, then blend with the crossfader.'),
                ),
              ),
              const SizedBox(height: 12),
              _deckCard('A', _deckA, _trackA),
              const SizedBox(height: 12),
              _deckCard('B', _deckB, _trackB),
              const SizedBox(height: 18),
              Card(
                color: const Color(0xFF151820),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                  child: Column(
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.tune_rounded, color: _boothAccent),
                          SizedBox(width: 10),
                          Text('MIXER', style: TextStyle(letterSpacing: 1.5, fontWeight: FontWeight.w700)),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Icon(Icons.volume_down_rounded, color: Color(0xFF989CA8)),
                          Expanded(
                            child: Slider(
                              value: _masterVolume,
                              min: 0,
                              max: 1,
                              activeColor: _boothAccent,
                              onChanged: _setMasterVolume,
                            ),
                          ),
                          const Icon(Icons.volume_up_rounded, color: Color(0xFF989CA8)),
                        ],
                      ),
                      const Text('MASTER VOLUME', style: TextStyle(fontSize: 10, letterSpacing: 1.3, color: Color(0xFF989CA8))),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          const Text('A', style: TextStyle(color: _boothAccent, fontWeight: FontWeight.w800)),
                          Expanded(
                            child: Slider(
                              value: _crossfader,
                              min: 0,
                              max: 1,
                              activeColor: _boothAccent,
                              onChanged: _setCrossfader,
                            ),
                          ),
                          const Text('B', style: TextStyle(color: _boothAccent, fontWeight: FontWeight.w800)),
                        ],
                      ),
                      const Text('CROSSFADER', style: TextStyle(fontSize: 10, letterSpacing: 1.3, color: Color(0xFF989CA8))),
                    ],
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'For the cleanest mix, use headphones and prepare the next track before bringing its deck into the mix.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF989CA8), fontSize: 12, height: 1.45),
                ),
              ),
            ],
          ),
        ),
      );
}
