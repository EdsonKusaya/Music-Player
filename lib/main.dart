import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

void main() => runApp(const MusicPlayerApp());

class MusicPlayerApp extends StatelessWidget {
  const MusicPlayerApp({super.key});

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFFB7F36B);
    return MaterialApp(
      title: 'Music Player',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF10110F),
        colorScheme: ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.dark,
          surface: const Color(0xFF191B18),
        ),
        useMaterial3: true,
      ),
      home: const PlayerPage(),
    );
  }
}

class Track {
  const Track(this.path, this.title);
  final String path;
  final String title;
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key});

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  final AudioPlayer _player = AudioPlayer();
  final List<Track> _tracks = [];
  StreamSubscription<int?>? _indexSubscription;
  int _currentIndex = 0;
  bool _loading = false;
  String? _message;

  Track? get _currentTrack =>
      _tracks.isEmpty ? null : _tracks[_currentIndex.clamp(0, _tracks.length - 1)];

  @override
  void initState() {
    super.initState();
    _indexSubscription = _player.currentIndexStream.listen((index) {
      if (index != null && mounted) setState(() => _currentIndex = index);
    });
  }

  @override
  void dispose() {
    _indexSubscription?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _addTracks() async {
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      final selection = await FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowMultiple: true,
      );
      if (selection == null) return;
      final added = selection.files
          .where((file) => file.path != null)
          .map((file) => Track(file.path!, file.name))
          .toList();
      if (added.isEmpty) {
        setState(() => _message = 'Could not open those files. Please choose them again.');
        return;
      }
      final wasEmpty = _tracks.isEmpty;
      setState(() => _tracks.addAll(added));
      await _player.setAudioSources(
        _tracks.map((track) => AudioSource.uri(Uri.file(track.path))).toList(),
        initialIndex: wasEmpty ? 0 : _currentIndex,
      );
      if (wasEmpty) await _player.pause();
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not load those tracks. Try another audio file.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _playTrack(int index) async {
    if (_tracks.isEmpty) return;
    try {
      await _player.seek(Duration.zero, index: index);
      await _player.play();
    } catch (_) {
      if (mounted) setState(() => _message = 'This track could not be played.');
    }
  }

  String _timeLabel(Duration? duration) {
    if (duration == null || duration.isNegative) return '0:00';
    final minutes = duration.inMinutes.toString();
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return minutes + ':' + seconds;
  }

  @override
  Widget build(BuildContext context) {
    final track = _currentTrack;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 12),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: const Color(0xFFB7F36B),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.graphic_eq_rounded,
                        color: Color(0xFF10110F)),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('NOW PLAYING',
                            style: TextStyle(
                                fontSize: 11,
                                letterSpacing: 1.5,
                                color: Color(0xFFA4A79F))),
                        SizedBox(height: 3),
                        Text('Your music',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Add music',
                    onPressed: _loading ? null : _addTracks,
                    icon: const Icon(Icons.add_rounded),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFF222520),
                      minimumSize: const Size(46, 46),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      height: 280,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF30392A), Color(0xFF191B18), Color(0xFF25221D)],
                        ),
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Positioned(
                            top: 24,
                            left: 26,
                            child: Icon(Icons.circle, size: 18,
                                color: Colors.white.withValues(alpha: 0.12)),
                          ),
                          Positioned(
                            right: 24,
                            bottom: 22,
                            child: Icon(Icons.music_note_rounded,
                                size: 72,
                                color: Colors.white.withValues(alpha: 0.08)),
                          ),
                          Container(
                            width: 180,
                            height: 180,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF171915),
                              border: Border.all(
                                  color: const Color(0xFFB7F36B).withValues(alpha: 0.7),
                                  width: 1.5),
                              boxShadow: [
                                BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.35),
                                    blurRadius: 35,
                                    spreadRadius: 4),
                              ],
                            ),
                            child: Center(
                              child: Container(
                                width: 62,
                                height: 62,
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(0xFFB7F36B),
                                ),
                                child: const Icon(Icons.graphic_eq_rounded,
                                    color: Color(0xFF171915), size: 30),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 20,
                            bottom: 18,
                            child: Text(
                              _tracks.isEmpty
                                  ? 'YOUR LIBRARY'
                                  : _tracks.length.toString() + ' TRACKS IN QUEUE',
                              style: const TextStyle(
                                  fontSize: 10,
                                  letterSpacing: 1.8,
                                  color: Color(0xFFCED2C7)),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(track?.title ?? 'Pick a track to begin',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 21, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(track == null ? 'Your music, your moment' : 'From your device',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFFA4A79F))),
                    const SizedBox(height: 20),
                    StreamBuilder<Duration?>(
                      stream: _player.durationStream,
                      builder: (context, durationSnapshot) {
                        final duration = durationSnapshot.data ?? Duration.zero;
                        return StreamBuilder<Duration>(
                          stream: _player.positionStream,
                          builder: (context, positionSnapshot) {
                            final position = positionSnapshot.data ?? Duration.zero;
                            final max = duration.inMilliseconds.toDouble();
                            final value = max <= 0
                                ? 0.0
                                : position.inMilliseconds
                                    .clamp(0, duration.inMilliseconds)
                                    .toDouble();
                            return Column(
                              children: [
                                Slider(
                                  value: value,
                                  max: max <= 0 ? 1 : max,
                                  onChanged: track == null
                                      ? null
                                      : (next) => _player.seek(
                                          Duration(milliseconds: next.round())),
                                  activeColor: const Color(0xFFB7F36B),
                                  inactiveColor: const Color(0xFF3B3E38),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(_timeLabel(position),
                                          style: const TextStyle(
                                              color: Color(0xFFA4A79F), fontSize: 12)),
                                      Text(_timeLabel(duration),
                                          style: const TextStyle(
                                              color: Color(0xFFA4A79F), fontSize: 12)),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Previous track',
                          onPressed: _tracks.isEmpty
                              ? null
                              : () => _playTrack((_currentIndex - 1 + _tracks.length) % _tracks.length),
                          icon: const Icon(Icons.skip_previous_rounded, size: 32),
                        ),
                        const SizedBox(width: 18),
                        StreamBuilder<PlayerState>(
                          stream: _player.playerStateStream,
                          builder: (context, snapshot) {
                            final playing = snapshot.data?.playing ?? false;
                            return IconButton(
                              tooltip: playing ? 'Pause' : 'Play',
                              onPressed: track == null
                                  ? null
                                  : () async {
                                      if (playing) {
                                        await _player.pause();
                                      } else {
                                        await _player.play();
                                      }
                                    },
                              icon: Icon(
                                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                size: 34,
                                color: const Color(0xFF10110F),
                              ),
                              style: IconButton.styleFrom(
                                backgroundColor: const Color(0xFFB7F36B),
                                minimumSize: const Size(68, 68),
                              ),
                            );
                          },
                        ),
                        const SizedBox(width: 18),
                        IconButton(
                          tooltip: 'Next track',
                          onPressed: _tracks.isEmpty
                              ? null
                              : () => _playTrack((_currentIndex + 1) % _tracks.length),
                          icon: const Icon(Icons.skip_next_rounded, size: 32),
                        ),
                      ],
                    ),
                    const SizedBox(height: 26),
                    Row(
                      children: [
                        const Expanded(
                          child: Text('UP NEXT',
                              style: TextStyle(
                                  fontSize: 11,
                                  letterSpacing: 1.6,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFA4A79F))),
                        ),
                        TextButton.icon(
                          onPressed: _loading ? null : _addTracks,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Add songs'),
                        ),
                      ],
                    ),
                    if (_message != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(_message!,
                            style: const TextStyle(color: Color(0xFFFFB4AB))),
                      ),
                    if (_loading)
                      const Padding(
                        padding: EdgeInsets.all(18),
                        child: Center(
                          child: CircularProgressIndicator(
                              color: Color(0xFFB7F36B)),
                        ),
                      ),
                    if (_tracks.isEmpty && !_loading)
                      Container(
                        margin: const EdgeInsets.only(top: 8),
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: const Color(0xFF191B18),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: const Text(
                          'Add audio files from your phone to build a queue.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Color(0xFFA4A79F)),
                        ),
                      ),
                    ..._tracks.indexed.map((entry) {
                      final index = entry.$1;
                      final item = entry.$2;
                      final selected = index == _currentIndex;
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                        leading: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: selected
                                ? const Color(0xFFB7F36B).withValues(alpha: 0.14)
                                : const Color(0xFF222520),
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: Icon(
                            selected ? Icons.equalizer_rounded : Icons.music_note_rounded,
                            color: selected
                                ? const Color(0xFFB7F36B)
                                : const Color(0xFFADB0A8),
                          ),
                        ),
                        title: Text(item.title,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(selected ? 'Now playing' : 'On this device',
                            style: const TextStyle(color: Color(0xFFA4A79F))),
                        trailing: selected
                            ? const Icon(Icons.volume_up_rounded,
                                color: Color(0xFFB7F36B), size: 20)
                            : null,
                        onTap: () => _playTrack(index),
                      );
                    }),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
