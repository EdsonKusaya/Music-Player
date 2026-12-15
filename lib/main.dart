import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/track.dart';
import 'song_creation_screen.dart';
import 'dj_booth_screen.dart';
import 'song_finder_screen.dart';
import 'cadence_audio_handler.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final equalizer = AndroidEqualizer();
  final loudnessEnhancer = AndroidLoudnessEnhancer();
  final player = AudioPlayer(
    audioPipeline: AudioPipeline(androidAudioEffects: [equalizer, loudnessEnhancer]),
  );
  await AudioService.init(
    builder: () => CadenceAudioHandler(player),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.cadence.music_player.audio',
      androidNotificationChannelName: 'Cadence music playback',
      androidNotificationChannelDescription: 'Playback controls for music in Cadence',
      androidNotificationOngoing: true,
    ),
  );
  runApp(MusicPlayerApp(player: player, equalizer: equalizer, loudnessEnhancer: loudnessEnhancer));
}

const _libraryChannel = MethodChannel('music_player/library');
const _changeChannel = EventChannel('music_player/library_changes');
const _accent = Color(0xFFF59E0B);

class MusicPlayerApp extends StatelessWidget {
  const MusicPlayerApp({
    required this.player,
    required this.equalizer,
    required this.loudnessEnhancer,
    super.key,
  });

  final AudioPlayer player;
  final AndroidEqualizer equalizer;
  final AndroidLoudnessEnhancer loudnessEnhancer;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Cadence',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: const Color(0xFF0C0D10),
          appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xFF0C0D10),
            surfaceTintColor: Colors.transparent,
            elevation: 0,
          ),
          navigationBarTheme: const NavigationBarThemeData(
            backgroundColor: Color(0xFF111318),
            indicatorColor: Color(0x33F59E0B),
            elevation: 0,
            height: 72,
          ),
          sliderTheme: const SliderThemeData(
            activeTrackColor: _accent,
            inactiveTrackColor: Color(0xFF383B44),
            thumbColor: Color(0xFFF4F3EE),
            overlayColor: Color(0x33F59E0B),
          ),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: const Color(0xFF151820),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Color(0x1AFFFFFF)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Color(0x1AFFFFFF)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: _accent),
            ),
          ),
          colorScheme: ColorScheme.fromSeed(
            seedColor: _accent,
            brightness: Brightness.dark,
            surface: const Color(0xFF151820),
          ),
          useMaterial3: true,
          textTheme: ThemeData.dark().textTheme.apply(
            bodyColor: const Color(0xFFF4F3EE),
            displayColor: const Color(0xFFF4F3EE),
          ),
        ),
        home: PlayerPage(player: player, equalizer: equalizer, loudnessEnhancer: loudnessEnhancer),
      );
}

class MusicPlaylist {
  const MusicPlaylist({
    required this.id,
    required this.name,
    required this.trackIds,
  });

  final String id;
  final String name;
  final List<String> trackIds;

  Map<String, Object> toJson() => {
        'id': id,
        'name': name,
        'trackIds': trackIds,
      };

  factory MusicPlaylist.fromJson(Map<String, dynamic> json) => MusicPlaylist(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? 'Playlist',
        trackIds: (json['trackIds'] as List<dynamic>? ?? const [])
            .map((value) => value.toString())
            .toList(),
      );
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({required this.player, required this.equalizer, required this.loudnessEnhancer, super.key});

  final AudioPlayer player;
  final AndroidEqualizer equalizer;
  final AndroidLoudnessEnhancer loudnessEnhancer;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  AudioPlayer get _player => widget.player;
  AndroidEqualizer get _equalizer => widget.equalizer;
  AndroidLoudnessEnhancer get _loudnessEnhancer => widget.loudnessEnhancer;
  final List<Track> _tracks = [];
  final List<Track> _createdTracks = [];
  final List<MusicPlaylist> _playlists = [];
  final Set<String> _favorites = {};
  final Set<String> _selectedPlaylists = {};
  final Map<String, int> _playCounts = {};
  final Map<String, int> _recentPlays = {};
  final Map<String, Future<Uint8List?>> _artworkCache = {};
  final TextEditingController _searchController = TextEditingController();
  List<Track> _queue = [];
  AndroidEqualizerParameters? _equalizerParameters;
  List<double> _bandGains = [];
  bool _soundReady = false;
  bool _equalizerEnabled = true;
  bool _loudnessEnabled = false;
  bool _skipSilenceEnabled = false;
  double _loudnessGain = 3;
  double _appVolume = 1;
  double _playbackSpeed = 1;
  String _equalizerPreset = 'Flat';
  bool _searchOpen = false;
  String _searchQuery = '';
  StreamSubscription<int?>? _indexSubscription;
  StreamSubscription<dynamic>? _changeSubscription;
  Timer? _refreshTimer;
  int _tab = 0;
  int _currentIndex = 0;
  bool _loading = true;
  bool _hasPermission = false;
  String? _message;
  String? _lastRecordedTrackId;

  Track? get _currentTrack =>
      _queue.isEmpty ? null : _queue[_currentIndex.clamp(0, _queue.length - 1)];

  List<Track> get _visibleTracks {
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) return _tracks;
    return _tracks.where((track) =>
      track.title.toLowerCase().contains(query) ||
      track.artist.toLowerCase().contains(query) ||
      track.album.toLowerCase().contains(query)
    ).toList();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _indexSubscription = _player.currentIndexStream.listen(_onQueueIndex);
    _changeSubscription = _changeChannel.receiveBroadcastStream().listen((_) {
      _refreshTimer?.cancel();
      _refreshTimer = Timer(const Duration(milliseconds: 500), () {
        _scanLibrary(silent: true);
      });
    });
    _loadSavedState().then((_) {
      if (mounted) _requestAccessAndScan();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _changeSubscription?.cancel();
    _indexSubscription?.cancel();
    _searchController.dispose();
    _player.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _hasPermission) {
      _scanLibrary(silent: true);
    }
  }

  Future<void> _loadSavedState() async {
    final prefs = await SharedPreferences.getInstance();
    final savedFavorites = prefs.getStringList('favorites') ?? const <String>[];
    final rawCounts = prefs.getString('playCounts');
    final rawRecent = prefs.getString('recentPlays');
    final rawPlaylists = prefs.getString('playlists');
    final rawBandGains = prefs.getString('equalizerGains');
    if (!mounted) return;
    setState(() {
      _favorites.addAll(savedFavorites);
      _equalizerEnabled = prefs.getBool('equalizerEnabled') ?? true;
      _loudnessEnabled = prefs.getBool('loudnessEnabled') ?? false;
      _skipSilenceEnabled = prefs.getBool('skipSilenceEnabled') ?? false;
      _loudnessGain = prefs.getDouble('loudnessGain') ?? 3;
      _appVolume = prefs.getDouble('appVolume') ?? 1;
      _playbackSpeed = prefs.getDouble('playbackSpeed') ?? 1;
      _equalizerPreset = prefs.getString('equalizerPreset') ?? 'Flat';
      if (rawBandGains != null) {
        _bandGains = (jsonDecode(rawBandGains) as List<dynamic>)
            .map((value) => (value as num).toDouble()).toList();
      }
      if (rawCounts != null) {
        final decoded = jsonDecode(rawCounts) as Map<String, dynamic>;
        _playCounts.addAll(decoded.map((key, value) => MapEntry(key, (value as num).toInt())));
      }
      if (rawRecent != null) {
        final decoded = jsonDecode(rawRecent) as Map<String, dynamic>;
        _recentPlays.addAll(decoded.map((key, value) => MapEntry(key, (value as num).toInt())));
      }
      if (rawPlaylists != null) {
        final decoded = jsonDecode(rawPlaylists) as List<dynamic>;
        _playlists.addAll(decoded.map((item) => MusicPlaylist.fromJson(item as Map<String, dynamic>)));
      }
    });
  }

  Future<void> _requestAccessAndScan() async {
    try {
      final granted = await _libraryChannel.invokeMethod<bool>('requestPermission') ?? false;
      if (!mounted) return;
      setState(() => _hasPermission = granted);
      if (granted) {
        await _scanLibrary();
      } else {
        setState(() {
          _loading = false;
          _message = 'Allow audio access to build your music library.';
        });
      }
    } on PlatformException {
      if (mounted) {
        setState(() {
          _loading = false;
          _message = 'Audio library access is available on Android phones.';
        });
      }
    }
  }

  Future<void> _scanLibrary({bool silent = false}) async {
    if (!_hasPermission) return;
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final response = await _libraryChannel.invokeMethod<List<dynamic>>('scan');
      final tracks = (response ?? const <dynamic>[])
          .whereType<Map<Object?, Object?>>()
          .map(Track.fromMap)
          .where((track) => track.path.isNotEmpty)
          .toList();
      if (!mounted) return;
      setState(() {
        _tracks
          ..clear()
          ..addAll(tracks)
          ..addAll(_createdTracks);
        _loading = false;
        _message = tracks.isEmpty ? 'No audio tracks found on this device yet.' : null;
      });
      if (_queue.isNotEmpty) {
        final available = tracks.map((track) => track.id).toSet();
        _queue = _queue.where((track) => available.contains(track.id)).toList();
        if (_queue.isEmpty) {
          await _player.stop();
          if (mounted) setState(() => _currentIndex = 0);
        }
      }
    } on PlatformException {
      if (mounted) {
        setState(() {
          _loading = false;
          _message = 'Could not scan this device. Try refreshing the library.';
        });
      }
    }
  }

  Future<void> _saveFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('favorites', _favorites.toList());
  }

  Future<void> _saveHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('playCounts', jsonEncode(_playCounts));
    await prefs.setString('recentPlays', jsonEncode(_recentPlays));
  }

  Future<void> _saveSoundSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('equalizerEnabled', _equalizerEnabled);
    await prefs.setBool('loudnessEnabled', _loudnessEnabled);
    await prefs.setBool('skipSilenceEnabled', _skipSilenceEnabled);
    await prefs.setDouble('loudnessGain', _loudnessGain);
    await prefs.setDouble('appVolume', _appVolume);
    await prefs.setDouble('playbackSpeed', _playbackSpeed);
    await prefs.setString('equalizerPreset', _equalizerPreset);
    await prefs.setString('equalizerGains', jsonEncode(_bandGains));
  }

  Future<void> _prepareSoundSettings() async {
    if (_soundReady) return;
    try {
      final parameters = await _equalizer.parameters;
      final savedGains = _bandGains;
      final gains = List<double>.generate(
        parameters.bands.length,
        (index) => index < savedGains.length
            ? savedGains[index].clamp(parameters.minDecibels, parameters.maxDecibels).toDouble()
            : 0,
      );
      await _equalizer.setEnabled(_equalizerEnabled);
      for (var index = 0; index < parameters.bands.length; index++) {
        await parameters.bands[index].setGain(gains[index]);
      }
      await _loudnessEnhancer.setTargetGain(_loudnessGain);
      await _loudnessEnhancer.setEnabled(_loudnessEnabled);
      await _player.setVolume(_appVolume);
      await _player.setSpeed(_playbackSpeed);
      await _player.setSkipSilenceEnabled(_skipSilenceEnabled);
      _equalizerParameters = parameters;
      _bandGains = gains;
      _soundReady = true;
      if (mounted) setState(() {});
    } catch (_) {
      // The playback engine reports unavailable effects on unsupported devices.
    }
  }

  Future<void> _setEqualizerEnabled(bool enabled) async {
    setState(() => _equalizerEnabled = enabled);
    await _equalizer.setEnabled(enabled);
    await _saveSoundSettings();
  }

  Future<void> _setLoudnessEnabled(bool enabled) async {
    setState(() => _loudnessEnabled = enabled);
    await _loudnessEnhancer.setEnabled(enabled);
    await _saveSoundSettings();
  }

  Future<void> _setLoudnessGain(double gain) async {
    setState(() => _loudnessGain = gain);
    await _loudnessEnhancer.setTargetGain(gain);
    await _saveSoundSettings();
  }

  Future<void> _setBandGain(int index, double gain) async {
    final parameters = _equalizerParameters;
    if (parameters == null || index >= parameters.bands.length) return;
    final next = gain.clamp(parameters.minDecibels, parameters.maxDecibels).toDouble();
    setState(() {
      _bandGains[index] = next;
      _equalizerPreset = 'Custom';
    });
    await parameters.bands[index].setGain(next);
    await _saveSoundSettings();
  }

  Future<void> _applyEqualizerPreset(String preset) async {
    final parameters = _equalizerParameters;
    if (parameters == null) return;
    final gains = parameters.bands.map((band) {
      final hz = band.centerFrequency;
      switch (preset) {
        case 'Bass':
          return hz < 250 ? 5.0 : (hz < 600 ? 2.5 : 0.0);
        case 'Vocal':
          return hz < 180 ? -2.0 : (hz < 800 ? 0.0 : (hz < 3500 ? 3.0 : 1.0));
        case 'Treble':
          return hz > 5000 ? 4.0 : (hz > 2500 ? 2.0 : 0.0);
        case 'Acoustic':
          return hz < 180 ? 2.0 : (hz < 1000 ? 1.0 : 2.0);
        default:
          return 0.0;
      }
    }).map((gain) => gain.clamp(parameters.minDecibels, parameters.maxDecibels).toDouble()).toList();
    setState(() {
      _equalizerPreset = preset;
      _bandGains = gains;
    });
    for (var index = 0; index < parameters.bands.length; index++) {
      await parameters.bands[index].setGain(gains[index]);
    }
    await _saveSoundSettings();
  }

  Future<void> _setVolume(double value) async {
    setState(() => _appVolume = value);
    await _player.setVolume(value);
    await _saveSoundSettings();
  }

  Future<void> _setPlaybackSpeed(double value) async {
    setState(() => _playbackSpeed = value);
    await _player.setSpeed(value);
    await _saveSoundSettings();
  }

  Future<void> _setSkipSilence(bool enabled) async {
    setState(() => _skipSilenceEnabled = enabled);
    await _player.setSkipSilenceEnabled(enabled);
    await _saveSoundSettings();
  }

  Future<Uint8List?> _loadArtwork(String albumId) async {
    try {
      return await _libraryChannel.invokeMethod<Uint8List>(
        'loadArtwork',
        {'albumId': albumId},
      );
    } catch (_) {
      return null;
    }
  }

  Widget _artwork(Track track, [double size = 46]) {
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFF1B1E26),
        borderRadius: BorderRadius.circular(size > 100 ? 24 : 14),
      ),
      child: Icon(
        Icons.music_note_rounded,
        size: size > 100 ? 72 : 24,
        color: const Color(0xFF989CA8),
      ),
    );
    if (track.albumId.isEmpty || track.albumId == '-1') return fallback;
    final image = _artworkCache.putIfAbsent(track.albumId, () => _loadArtwork(track.albumId));
    return ClipRRect(
      borderRadius: BorderRadius.circular(size > 100 ? 24 : 14),
      child: SizedBox(
        width: size,
        height: size,
        child: FutureBuilder<Uint8List?>(
          future: image,
          builder: (context, snapshot) => snapshot.data == null
              ? fallback
              : Image.memory(snapshot.data!, fit: BoxFit.cover),
        ),
      ),
    );
  }

  Future<void> _openSettings() async {
    if (_queue.isNotEmpty) await _prepareSoundSettings();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AudioSettingsScreen(
        equalizerParameters: _equalizerParameters,
        bandGains: List<double>.of(_bandGains),
        equalizerEnabled: _equalizerEnabled,
        loudnessEnabled: _loudnessEnabled,
        loudnessGain: _loudnessGain,
        appVolume: _appVolume,
        playbackSpeed: _playbackSpeed,
        skipSilenceEnabled: _skipSilenceEnabled,
        preset: _equalizerPreset,
        onEqualizerEnabled: _setEqualizerEnabled,
        onLoudnessEnabled: _setLoudnessEnabled,
        onLoudnessGain: _setLoudnessGain,
        onBandGain: _setBandGain,
        onPreset: _applyEqualizerPreset,
        onVolume: _setVolume,
        onPlaybackSpeed: _setPlaybackSpeed,
        onSkipSilence: _setSkipSilence,
      ),
    ));
  }

  Future<void> _openNowPlaying() async {
    if (_queue.isEmpty) return;
    await _prepareSoundSettings();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => NowPlayingScreen(
        player: _player,
        queue: List<Track>.of(_queue),
        artworkBuilder: _artwork,
        isFavorite: (track) => _favorites.contains(track.id),
        onFavorite: _toggleFavorite,
        onOpenSettings: _openSettings,
        onVolume: _setVolume,
      ),
    ));
  }

  Future<void> _openSongFinder() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => const SongFinderScreen(),
    ));
  }

  Future<void> _openDjBooth() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => DjBoothScreen(tracks: List<Track>.unmodifiable(_tracks)),
    ));
  }

  Future<void> _savePlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'playlists',
      jsonEncode(_playlists.map((playlist) => playlist.toJson()).toList()),
    );
  }

  void _onQueueIndex(int? index) {
    if (index == null || index < 0 || index >= _queue.length) return;
    if (mounted) setState(() => _currentIndex = index);
    final track = _queue[index];
    if (_player.playing && track.id != _lastRecordedTrackId) {
      _lastRecordedTrackId = track.id;
      _recordPlayed(track);
    }
  }

  Future<void> _recordPlayed(Track track) async {
    setState(() {
      _playCounts[track.id] = (_playCounts[track.id] ?? 0) + 1;
      _recentPlays[track.id] = DateTime.now().millisecondsSinceEpoch;
    });
    await _saveHistory();
  }

  Future<void> _playTracks(List<Track> tracks, {int startIndex = 0}) async {
    if (tracks.isEmpty) return;
    final safeIndex = startIndex.clamp(0, tracks.length - 1);
    try {
      _lastRecordedTrackId = null;
      _queue = List<Track>.of(tracks);
      setState(() {
        _currentIndex = safeIndex;
        _message = null;
      });
      final source = ConcatenatingAudioSource(
        children: _queue.map((track) => AudioSource.uri(
          Uri.file(track.path),
          tag: MediaItem(
            id: track.id,
            title: track.title,
            artist: track.artist,
            album: track.album,
            duration: track.durationMs > 0 ? Duration(milliseconds: track.durationMs) : null,
          ),
        )).toList(),
      );
      await _player.setAudioSource(source, initialIndex: safeIndex);
      await _prepareSoundSettings();
      await _player.play();
      final playing = _currentTrack;
      if (playing != null && playing.id != _lastRecordedTrackId) {
        _lastRecordedTrackId = playing.id;
        await _recordPlayed(playing);
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'This track could not be played.');
    }
  }

  Future<void> _togglePlayback() async {
    if (_queue.isEmpty) return;
    if (_player.playing) {
      await _player.pause();
    } else {
      if (_player.processingState == ProcessingState.completed) {
        await _player.seek(Duration.zero, index: _currentIndex);
      }
      await _player.play();
      final track = _currentTrack;
      if (track != null && track.id != _lastRecordedTrackId) {
        _lastRecordedTrackId = track.id;
        await _recordPlayed(track);
      }
    }
    if (mounted) setState(() {});
  }

  void _toggleFavorite(Track track) {
    setState(() {
      if (!_favorites.add(track.id)) _favorites.remove(track.id);
    });
    _saveFavorites();
  }

  List<Track> _tracksForPlaylist(MusicPlaylist playlist) {
    final byId = {for (final track in _tracks) track.id: track};
    return playlist.trackIds.map((id) => byId[id]).whereType<Track>().toList();
  }

  Future<void> _createPlaylist() async {
    final nameController = TextEditingController();
    final selected = <String>{};
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Create playlist'),
          content: SizedBox(
            width: 420,
            height: 420,
            child: Column(
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Playlist name',
                    hintText: 'Evening mix',
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: _tracks.isEmpty
                      ? const Center(child: Text('Scan your library first.'))
                      : ListView.builder(
                          itemCount: _tracks.length,
                          itemBuilder: (context, index) {
                            final track = _tracks[index];
                            return CheckboxListTile(
                              dense: true,
                              value: selected.contains(track.id),
                              title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                              onChanged: (checked) => setDialogState(() {
                                if (checked == true) {
                                  selected.add(track.id);
                                } else {
                                  selected.remove(track.id);
                                }
                              }),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (nameController.text.trim().isNotEmpty && selected.isNotEmpty) {
                  Navigator.pop(dialogContext, nameController.text.trim());
                }
              },
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    final trimmedName = name?.trim() ?? '';
    if (trimmedName.isNotEmpty && selected.isNotEmpty) {
      setState(() {
        _playlists.add(MusicPlaylist(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          name: trimmedName,
          trackIds: _tracks.where((track) => selected.contains(track.id)).map((track) => track.id).toList(),
        ));
      });
      await _savePlaylists();
    }
    nameController.dispose();
  }

  Future<void> _editPlaylist(MusicPlaylist playlist) async {
    final nameController = TextEditingController(text: playlist.name);
    final selected = playlist.trackIds.toSet();
    var deletePlaylist = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.82,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Playlist name'),
                  ),
                  const SizedBox(height: 8),
                  const Text('Songs'),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _tracks.length,
                      itemBuilder: (context, index) {
                        final track = _tracks[index];
                        return CheckboxListTile(
                          dense: true,
                          value: selected.contains(track.id),
                          title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                          onChanged: (checked) => setSheetState(() {
                            if (checked == true) {
                              selected.add(track.id);
                            } else {
                              selected.remove(track.id);
                            }
                          }),
                        );
                      },
                    ),
                  ),
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: () {
                          deletePlaylist = true;
                          Navigator.pop(sheetContext);
                        },
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: const Text('Delete'),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () => Navigator.pop(sheetContext, 'save'),
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (deletePlaylist) {
      setState(() {
        _playlists.removeWhere((item) => item.id == playlist.id);
        _selectedPlaylists.remove(playlist.id);
      });
      await _savePlaylists();
      return;
    }
    final index = _playlists.indexWhere((item) => item.id == playlist.id);
    if (index >= 0 && nameController.text.trim().isNotEmpty) {
      setState(() {
        _playlists[index] = MusicPlaylist(
          id: playlist.id,
          name: nameController.text.trim(),
          trackIds: _tracks.where((track) => selected.contains(track.id)).map((track) => track.id).toList(),
        );
      });
      await _savePlaylists();
    }
    nameController.dispose();
  }

  List<Track> _combinedSelectedPlaylists() {
    final combined = <Track>[];
    final seen = <String>{};
    for (final playlist in _playlists.where((item) => _selectedPlaylists.contains(item.id))) {
      for (final track in _tracksForPlaylist(playlist)) {
        if (seen.add(track.id)) combined.add(track);
      }
    }
    return combined;
  }

  String _durationLabel(int milliseconds) {
    final duration = Duration(milliseconds: milliseconds);
    final minutes = duration.inMinutes.toString();
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return minutes + ':' + seconds;
  }

  Widget _trackTile(Track track, {String? detail}) {
    final isFavorite = _favorites.contains(track.id);
    final isCurrent = _currentTrack?.id == track.id;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      decoration: BoxDecoration(
        color: isCurrent ? const Color(0xFF191C24) : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isCurrent ? const Color(0x59F59E0B) : const Color(0x00000000)),
      ),
      child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      leading: _artwork(track),
      title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        detail ?? (track.artist + '  ·  ' + _durationLabel(track.durationMs)),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Color(0xFF989CA8)),
      ),
      trailing: IconButton(
        tooltip: isFavorite ? 'Remove from favorites' : 'Add to favorites',
        onPressed: () => _toggleFavorite(track),
        icon: Icon(
          isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          color: isFavorite ? const Color(0xFFF59E0B) : const Color(0xFF989CA8),
        ),
      ),
      onTap: () => _playTracks(_tracks, startIndex: _tracks.indexOf(track)),
    ));
  }

  Widget _emptyState(String title, String description, {VoidCallback? action}) =>
      Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.library_music_outlined, size: 44, color: Color(0xFF989CA8)),
              const SizedBox(height: 14),
              Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(description, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF989CA8))),
              if (action != null) ...[
                const SizedBox(height: 16),
                FilledButton(onPressed: action, child: const Text('Try again')),
              ],
            ],
          ),
        ),
      );

  void _restoreCreatedTracks(List<Track> tracks) {
    setState(() {
      _createdTracks
        ..clear()
        ..addAll(tracks);
      for (final track in tracks) {
        if (!_tracks.any((item) => item.id == track.id)) _tracks.add(track);
      }
    });
  }

  void _addCreatedTrack(Track track) {
    setState(() {
      _createdTracks.removeWhere((item) => item.id == track.id);
      _createdTracks.insert(0, track);
      if (!_tracks.any((item) => item.id == track.id)) _tracks.insert(0, track);
    });
  }

  void _playStudioTrack(Track track) {
    final index = _tracks.indexWhere((item) => item.id == track.id);
    unawaited(_playTracks(index < 0 ? [track] : _tracks, startIndex: index < 0 ? 0 : index));
  }

  Widget _createTab() => SongCreationScreen(
        libraryTracks: List<Track>.unmodifiable(_tracks),
        player: _player,
        onStartTrack: _playStudioTrack,
        onCreatedTrack: _addCreatedTrack,
        onCreatedTracksLoaded: _restoreCreatedTracks,
      );

  Widget _tracksTab() {
    if (!_hasPermission) {
      return _emptyState('Your music library', 'Allow audio access so the player can find songs on your phone.', action: _requestAccessAndScan);
    }
    if (_loading && _tracks.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: _accent));
    }
    if (_tracks.isEmpty) {
      return _emptyState(_message ?? 'No tracks found', 'New audio files added to your phone will appear here automatically.', action: () => _scanLibrary());
    }
    if (_visibleTracks.isEmpty) {
      return _emptyState('No matches', 'Try a different song, artist, or album search.');
    }
    return RefreshIndicator(
      color: _accent,
      onRefresh: () => _scanLibrary(),
      child: ListView.builder(
        itemCount: _visibleTracks.length,
        itemBuilder: (context, index) => _trackTile(_visibleTracks[index]),
      ),
    );
  }

  Widget _playlistArtwork(MusicPlaylist playlist, [double size = 58]) {
    final songs = _tracksForPlaylist(playlist);
    if (songs.isEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0xFF1B1E26),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0x1AFFFFFF)),
        ),
        child: const Icon(Icons.queue_music_rounded, color: _accent),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox.square(
        dimension: size,
        child: GridView.count(
          crossAxisCount: 2,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(2),
          mainAxisSpacing: 2,
          crossAxisSpacing: 2,
          children: List.generate(4, (index) => index < songs.length
              ? _artwork(songs[index], (size - 6) / 2)
              : Container(color: const Color(0xFF1B1E26))),
        ),
      ),
    );
  }

  Widget _playlistsTab() {
    final combined = _combinedSelectedPlaylists();
    final visiblePlaylists = _playlists.where((playlist) =>
      playlist.name.toLowerCase().contains(_searchQuery.trim().toLowerCase())
    ).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _selectedPlaylists.isEmpty
                      ? visiblePlaylists.length.toString() + ' playlists'
                      : _selectedPlaylists.length.toString() + ' selected to combine',
                  style: const TextStyle(color: Color(0xFF989CA8)),
                ),
              ),
              if (_selectedPlaylists.isNotEmpty)
                FilledButton.tonalIcon(
                  onPressed: combined.isEmpty ? null : () => _playTracks(combined),
                  icon: const Icon(Icons.queue_music_rounded),
                  label: const Text('Play combined'),
                ),
              IconButton(
                tooltip: 'Create playlist',
                onPressed: _tracks.isEmpty ? null : _createPlaylist,
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
        ),
        Expanded(
          child: visiblePlaylists.isEmpty
              ? _emptyState(_playlists.isEmpty ? 'Make your first playlist' : 'No matching playlists', 'Choose songs from your library, then combine several playlists into one queue.')
              : ListView.builder(
                  itemCount: visiblePlaylists.length,
                  itemBuilder: (context, index) {
                    final playlist = visiblePlaylists[index];
                    final selected = _selectedPlaylists.contains(playlist.id);
                    final songs = _tracksForPlaylist(playlist);
                    return ListTile(
                      leading: _playlistArtwork(playlist),
                      title: Text(playlist.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(songs.length.toString() + ' tracks'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Checkbox(
                            value: selected,
                            onChanged: (value) => setState(() {
                              if (value == true) {
                                _selectedPlaylists.add(playlist.id);
                              } else {
                                _selectedPlaylists.remove(playlist.id);
                              }
                            }),
                          ),
                          IconButton(
                            tooltip: 'Play ' + playlist.name,
                            onPressed: songs.isEmpty ? null : () => _playTracks(songs),
                            icon: const Icon(Icons.play_circle_outline_rounded),
                          ),
                          IconButton(
                            tooltip: 'Edit ' + playlist.name,
                            onPressed: () => _editPlaylist(playlist),
                            icon: const Icon(Icons.more_vert_rounded),
                          ),
                        ],
                      ),
                      onTap: () => setState(() {
                        if (selected) {
                          _selectedPlaylists.remove(playlist.id);
                        } else {
                          _selectedPlaylists.add(playlist.id);
                        }
                      }),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _favoritesTab() {
    final favorites = _visibleTracks.where((track) => _favorites.contains(track.id)).toList();
    return favorites.isEmpty
        ? _emptyState('No favorites yet', 'Tap the heart beside any track to keep it here.')
        : ListView.builder(
            itemCount: favorites.length,
            itemBuilder: (context, index) => _trackTile(favorites[index]),
          );
  }

  Widget _activityTab() {
    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'Recently played'),
              Tab(text: 'Most played'),
              Tab(text: 'Recently added'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _historyList(
                  _visibleTracks.where((track) => _recentPlays.containsKey(track.id)).toList()
                    ..sort((a, b) => (_recentPlays[b.id] ?? 0).compareTo(_recentPlays[a.id] ?? 0)),
                  (track) => DateTime.fromMillisecondsSinceEpoch(_recentPlays[track.id] ?? 0).toLocal().toString().substring(0, 16),
                ),
                _historyList(
                  _visibleTracks.where((track) => (_playCounts[track.id] ?? 0) > 0).toList()
                    ..sort((a, b) => (_playCounts[b.id] ?? 0).compareTo(_playCounts[a.id] ?? 0)),
                  (track) => (_playCounts[track.id] ?? 0).toString() + ' plays',
                ),
                _historyList(
                  _visibleTracks.toList()..sort((a, b) => b.dateAddedMs.compareTo(a.dateAddedMs)),
                  (track) => 'Added ' + DateTime.fromMillisecondsSinceEpoch(track.dateAddedMs).toLocal().toString().substring(0, 10),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _historyList(List<Track> tracks, String Function(Track) detail) =>
      tracks.isEmpty
          ? _emptyState('Nothing to show yet', 'Your library activity will appear here as you listen and add music.')
          : ListView.builder(
              itemCount: tracks.length,
              itemBuilder: (context, index) => _trackTile(tracks[index], detail: detail(tracks[index])),
            );

  Widget _currentPlayer() {
    final track = _currentTrack;
    if (track == null) return const SizedBox.shrink();
    return Material(
      color: const Color(0xFF151820),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: Color(0x14FFFFFF)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _openNowPlaying,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
          child: Row(
          children: [
            _artwork(track, 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Color(0xFF989CA8))),
                ],
              ),
            ),
            IconButton(
              tooltip: _player.playing ? 'Pause' : 'Play',
              onPressed: _togglePlayback,
              icon: Icon(_player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
            ),
            IconButton(
              tooltip: 'Next track',
              onPressed: _queue.length < 2 ? null : () => _player.seekToNext(),
              icon: const Icon(Icons.skip_next_rounded),
            ),
          ],
        ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const titles = ['Tracks', 'Playlists', 'Favorites', 'Activity', 'Create'];
    final pages = [_tracksTab(), _playlistsTab(), _favoritesTab(), _activityTab(), _createTab()];
    return Scaffold(
      appBar: AppBar(
        title: _searchOpen
            ? TextField(
                controller: _searchController,
                autofocus: true,
                onChanged: (value) => setState(() => _searchQuery = value),
                decoration: const InputDecoration(
                  hintText: 'Search songs, artists, albums',
                  border: InputBorder.none,
                ),
              )
            : Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0x1FF59E0B),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.graphic_eq_rounded, color: _accent, size: 21),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text('CADENCE', style: TextStyle(fontSize: 10, letterSpacing: 1.5, color: Color(0xFF989CA8), height: 1.2)),
                      Text(titles[_tab], style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18, height: 1.25)),
                    ],
                  ),
                ],
              ),
        actions: [
          IconButton(
            tooltip: _searchOpen ? 'Close search' : 'Search music',
            onPressed: () => setState(() {
              _searchOpen = !_searchOpen;
              if (!_searchOpen) {
                _searchQuery = '';
                _searchController.clear();
              }
            }),
            icon: Icon(_searchOpen ? Icons.close_rounded : Icons.search_rounded),
          ),
          if (_tab == 0 && !_searchOpen)
            IconButton(
              tooltip: 'Refresh music library',
              onPressed: _loading ? null : () => _scanLibrary(),
              icon: const Icon(Icons.refresh_rounded),
            ),
          IconButton(
            tooltip: 'Identify a song',
            onPressed: _openSongFinder,
            icon: const Icon(Icons.graphic_eq_rounded),
          ),
          IconButton(
            tooltip: 'Open DJ booth',
            onPressed: _openDjBooth,
            icon: const Icon(Icons.album_rounded),
          ),
          IconButton(
            tooltip: 'Sound settings',
            onPressed: _openSettings,
            icon: const Icon(Icons.tune_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_message != null && _hasPermission)
            MaterialBanner(
              content: Text(_message!),
              leading: const Icon(Icons.info_outline_rounded),
              actions: [
                TextButton(onPressed: () => _scanLibrary(), child: const Text('Refresh')),
              ],
            ),
          Expanded(child: IndexedStack(index: _tab, children: pages)),
          _currentPlayer(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.library_music_outlined), label: 'Tracks'),
          NavigationDestination(icon: Icon(Icons.queue_music_rounded), label: 'Playlists'),
          NavigationDestination(icon: Icon(Icons.favorite_border_rounded), label: 'Favorites'),
          NavigationDestination(icon: Icon(Icons.history_rounded), label: 'Activity'),
          NavigationDestination(icon: Icon(Icons.auto_awesome_rounded), label: 'Create'),
        ],
      ),
    );
  }
}

String _formatTime(Duration? duration) {
  if (duration == null || duration.isNegative) return '0:00';
  final minutes = duration.inMinutes.toString();
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  return minutes + ':' + seconds;
}

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({
    required this.player,
    required this.queue,
    required this.artworkBuilder,
    required this.isFavorite,
    required this.onFavorite,
    required this.onOpenSettings,
    required this.onVolume,
    super.key,
  });

  final AudioPlayer player;
  final List<Track> queue;
  final Widget Function(Track, [double]) artworkBuilder;
  final bool Function(Track) isFavorite;
  final void Function(Track) onFavorite;
  final VoidCallback onOpenSettings;
  final ValueChanged<double> onVolume;

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  final Map<String, bool> _favoriteOverrides = {};
  Duration? _scrubPosition;

  Widget _playerButton({
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
    double size = 32,
  }) =>
      IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: size),
      );

  Future<void> _showQueue(int currentIndex) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF151820),
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.65,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(18),
                child: Text('Playing queue',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: widget.queue.length,
                  itemBuilder: (context, index) {
                    final track = widget.queue[index];
                    final selected = index == currentIndex;
                    return ListTile(
                      leading: widget.artworkBuilder(track),
                      title: Text(track.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(track.artist,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: selected
                          ? const Icon(Icons.graphic_eq_rounded, color: _accent)
                          : null,
                      onTap: () async {
                        Navigator.pop(sheetContext);
                        await widget.player.seek(Duration.zero, index: index);
                        await widget.player.play();
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showSleepTimer() async {
    final minutes = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: const Color(0xFF151820),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('Sleep timer')),
            for (final value in [15, 30, 45, 60])
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text(value.toString() + ' minutes'),
                onTap: () => Navigator.pop(context, value),
              ),
          ],
        ),
      ),
    );
    if (minutes == null) return;
    Timer(Duration(minutes: minutes), widget.player.pause);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Playback will pause in ' + minutes.toString() + ' minutes.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<int?>(
        stream: widget.player.currentIndexStream,
        initialData: widget.player.currentIndex,
        builder: (context, indexSnapshot) {
          final index = (indexSnapshot.data ?? 0).clamp(0, widget.queue.length - 1);
          final track = widget.queue[index];
          final favorite = _favoriteOverrides[track.id] ?? widget.isFavorite(track);
          return Scaffold(
            appBar: AppBar(
              title: const Text('Now playing'),
              actions: [
                IconButton(
                  tooltip: 'Sleep timer',
                  onPressed: _showSleepTimer,
                  icon: const Icon(Icons.timer_outlined),
                ),
                IconButton(
                  tooltip: 'Sound settings',
                  onPressed: widget.onOpenSettings,
                  icon: const Icon(Icons.tune_rounded),
                ),
              ],
            ),
            body: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 10, 24, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 8),
                    Center(child: widget.artworkBuilder(track, 280)),
                    const SizedBox(height: 26),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(track.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 22, fontWeight: FontWeight.w700)),
                              const SizedBox(height: 5),
                              Text(track.artist + '  ·  ' + track.album,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Color(0xFF989CA8))),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: favorite ? 'Remove from favorites' : 'Add to favorites',
                          onPressed: () {
                            final next = !favorite;
                            setState(() => _favoriteOverrides[track.id] = next);
                            widget.onFavorite(track);
                          },
                          icon: Icon(
                            favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                            color: favorite ? const Color(0xFFF59E0B) : const Color(0xFF989CA8),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    StreamBuilder<Duration?>(
                      stream: widget.player.durationStream,
                      initialData: widget.player.duration,
                      builder: (context, durationSnapshot) {
                        final duration = durationSnapshot.data ?? Duration.zero;
                        return StreamBuilder<Duration>(
                          stream: widget.player.positionStream,
                          initialData: widget.player.position,
                          builder: (context, positionSnapshot) {
                            final position = _scrubPosition ?? positionSnapshot.data ?? Duration.zero;
                            final max = duration.inMilliseconds.toDouble();
                            final value = max <= 0
                                ? 0.0
                                : position.inMilliseconds.clamp(0, duration.inMilliseconds).toDouble();
                            return Column(
                              children: [
                                Slider(
                                  value: value,
                                  max: max <= 0 ? 1 : max,
                                  activeColor: _accent,
                                  inactiveColor: const Color(0xFF383B44),
                                  onChanged: max <= 0
                                      ? null
                                      : (next) => setState(() {
                                            _scrubPosition = Duration(milliseconds: next.round());
                                          }),
                                  onChangeEnd: max <= 0
                                      ? null
                                      : (next) async {
                                          await widget.player.seek(
                                            Duration(milliseconds: next.round()),
                                          );
                                          if (mounted) setState(() => _scrubPosition = null);
                                        },
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(_formatTime(position),
                                          style: const TextStyle(
                                              color: Color(0xFF989CA8), fontSize: 12)),
                                      Text(_formatTime(duration),
                                          style: const TextStyle(
                                              color: Color(0xFF989CA8), fontSize: 12)),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _playerButton(
                          tooltip: 'Previous track',
                          icon: Icons.skip_previous_rounded,
                          size: 34,
                          onPressed: widget.queue.length < 2
                              ? null
                              : () => widget.player.seekToPrevious(),
                        ),
                        const SizedBox(width: 20),
                        StreamBuilder<PlayerState>(
                          stream: widget.player.playerStateStream,
                          initialData: widget.player.playerState,
                          builder: (context, stateSnapshot) {
                            final playing = stateSnapshot.data?.playing ?? false;
                            return IconButton(
                              tooltip: playing ? 'Pause' : 'Play',
                              onPressed: () async {
                                if (playing) {
                                  await widget.player.pause();
                                } else {
                                  if (widget.player.processingState == ProcessingState.completed) {
                                    await widget.player.seek(Duration.zero, index: index);
                                  }
                                  await widget.player.play();
                                }
                              },
                              icon: Icon(
                                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                size: 38,
                                color: const Color(0xFF0C0D10),
                              ),
                              style: IconButton.styleFrom(
                                backgroundColor: _accent,
                                minimumSize: const Size(72, 72),
                              ),
                            );
                          },
                        ),
                        const SizedBox(width: 20),
                        _playerButton(
                          tooltip: 'Next track',
                          icon: Icons.skip_next_rounded,
                          size: 34,
                          onPressed: widget.queue.length < 2
                              ? null
                              : () => widget.player.seekToNext(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        StreamBuilder<bool>(
                          stream: widget.player.shuffleModeEnabledStream,
                          initialData: widget.player.shuffleModeEnabled,
                          builder: (context, snapshot) => IconButton(
                            tooltip: (snapshot.data ?? false) ? 'Turn shuffle off' : 'Turn shuffle on',
                            onPressed: () => widget.player.setShuffleModeEnabled(!(snapshot.data ?? false)),
                            icon: Icon(Icons.shuffle_rounded,
                                color: (snapshot.data ?? false) ? _accent : const Color(0xFF989CA8)),
                          ),
                        ),
                        StreamBuilder<LoopMode>(
                          stream: widget.player.loopModeStream,
                          initialData: widget.player.loopMode,
                          builder: (context, snapshot) {
                            final mode = snapshot.data ?? LoopMode.off;
                            final label = mode == LoopMode.one
                                ? 'Repeat one'
                                : (mode == LoopMode.all ? 'Repeat all' : 'Repeat off');
                            final icon = mode == LoopMode.one
                                ? Icons.repeat_one_rounded
                                : Icons.repeat_rounded;
                            return IconButton(
                              tooltip: label,
                              onPressed: () {
                                final next = mode == LoopMode.off
                                    ? LoopMode.all
                                    : (mode == LoopMode.all ? LoopMode.one : LoopMode.off);
                                widget.player.setLoopMode(next);
                              },
                              icon: Icon(icon, color: mode == LoopMode.off ? const Color(0xFF989CA8) : _accent),
                            );
                          },
                        ),
                        IconButton(
                          tooltip: 'Show playing queue',
                          onPressed: () => _showQueue(index),
                          icon: const Icon(Icons.queue_music_rounded),
                        ),
                        IconButton(
                          tooltip: 'Sleep timer',
                          onPressed: _showSleepTimer,
                          icon: const Icon(Icons.timer_outlined),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.volume_down_rounded, color: Color(0xFF989CA8)),
                        Expanded(
                          child: StreamBuilder<double>(
                            stream: widget.player.volumeStream,
                            initialData: widget.player.volume,
                            builder: (context, snapshot) => Slider(
                              value: (snapshot.data ?? 1).clamp(0.0, 1.0),
                              min: 0,
                              max: 1,
                              activeColor: _accent,
                              onChanged: widget.onVolume,
                            ),
                          ),
                        ),
                        const Icon(Icons.volume_up_rounded, color: Color(0xFF989CA8)),
                      ],
                    ),
                    Center(
                      child: TextButton.icon(
                        onPressed: () => _showQueue(index),
                        icon: const Icon(Icons.queue_music_rounded),
                        label: Text('Queue  ·  ' + (index + 1).toString() + ' of ' + widget.queue.length.toString()),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
}

class AudioSettingsScreen extends StatefulWidget {
  const AudioSettingsScreen({
    required this.equalizerParameters,
    required this.bandGains,
    required this.equalizerEnabled,
    required this.loudnessEnabled,
    required this.loudnessGain,
    required this.appVolume,
    required this.playbackSpeed,
    required this.skipSilenceEnabled,
    required this.preset,
    required this.onEqualizerEnabled,
    required this.onLoudnessEnabled,
    required this.onLoudnessGain,
    required this.onBandGain,
    required this.onPreset,
    required this.onVolume,
    required this.onPlaybackSpeed,
    required this.onSkipSilence,
    super.key,
  });

  final AndroidEqualizerParameters? equalizerParameters;
  final List<double> bandGains;
  final bool equalizerEnabled;
  final bool loudnessEnabled;
  final double loudnessGain;
  final double appVolume;
  final double playbackSpeed;
  final bool skipSilenceEnabled;
  final String preset;
  final ValueChanged<bool> onEqualizerEnabled;
  final ValueChanged<bool> onLoudnessEnabled;
  final ValueChanged<double> onLoudnessGain;
  final void Function(int, double) onBandGain;
  final ValueChanged<String> onPreset;
  final ValueChanged<double> onVolume;
  final ValueChanged<double> onPlaybackSpeed;
  final ValueChanged<bool> onSkipSilence;

  @override
  State<AudioSettingsScreen> createState() => _AudioSettingsScreenState();
}

class _AudioSettingsScreenState extends State<AudioSettingsScreen> {
  late List<double> _bandGains;
  late String _preset;
  late bool _equalizerEnabled;
  late bool _loudnessEnabled;
  late bool _skipSilenceEnabled;
  late double _loudnessGain;
  late double _appVolume;
  late double _playbackSpeed;

  @override
  void initState() {
    super.initState();
    _bandGains = List<double>.of(widget.bandGains);
    _preset = widget.preset;
    _equalizerEnabled = widget.equalizerEnabled;
    _loudnessEnabled = widget.loudnessEnabled;
    _skipSilenceEnabled = widget.skipSilenceEnabled;
    _loudnessGain = widget.loudnessGain;
    _appVolume = widget.appVolume;
    _playbackSpeed = widget.playbackSpeed;
  }

  String _frequencyLabel(double frequency) => frequency >= 1000
      ? (frequency / 1000).toStringAsFixed(frequency >= 10000 ? 0 : 1) + ' kHz'
      : frequency.round().toString() + ' Hz';

  void _selectPreset(String value) {
    final parameters = widget.equalizerParameters;
    if (parameters == null) return;
    final gains = parameters.bands.map((band) {
      final hz = band.centerFrequency;
      switch (value) {
        case 'Bass':
          return hz < 250 ? 5.0 : (hz < 600 ? 2.5 : 0.0);
        case 'Vocal':
          return hz < 180 ? -2.0 : (hz < 800 ? 0.0 : (hz < 3500 ? 3.0 : 1.0));
        case 'Treble':
          return hz > 5000 ? 4.0 : (hz > 2500 ? 2.0 : 0.0);
        case 'Acoustic':
          return hz < 180 ? 2.0 : (hz < 1000 ? 1.0 : 2.0);
        default:
          return 0.0;
      }
    }).map((gain) => gain.clamp(parameters.minDecibels, parameters.maxDecibels).toDouble()).toList();
    setState(() {
      _preset = value;
      _bandGains = gains;
    });
    widget.onPreset(value);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Sound settings')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            Card(
              child: const ListTile(
                leading: Icon(Icons.high_quality_outlined, color: _accent),
                title: Text('Original audio'),
                subtitle: Text('Local tracks play from the original file without app-level re-encoding. Final output depends on your Android device and audio route.'),
              ),
            ),
            const SizedBox(height: 18),
            const Text('EQUALIZER',
                style: TextStyle(fontSize: 11, letterSpacing: 1.6, color: Color(0xFF989CA8))),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Equalizer'),
              subtitle: const Text('Adjust the frequency bands for this player.'),
              value: _equalizerEnabled,
              onChanged: widget.equalizerParameters == null
                  ? null
                  : (value) {
                      setState(() => _equalizerEnabled = value);
                      widget.onEqualizerEnabled(value);
                    },
            ),
            if (widget.equalizerParameters == null)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Play a track once to load the equalizer provided by this Android device.'),
                ),
              )
            else ...[
              DropdownButtonFormField<String>(
                value: _preset,
                decoration: const InputDecoration(labelText: 'Preset'),
                items: const [
                  DropdownMenuItem(value: 'Flat', child: Text('Flat')),
                  DropdownMenuItem(value: 'Bass', child: Text('Bass')),
                  DropdownMenuItem(value: 'Vocal', child: Text('Vocal')),
                  DropdownMenuItem(value: 'Treble', child: Text('Treble')),
                  DropdownMenuItem(value: 'Acoustic', child: Text('Acoustic')),
                  DropdownMenuItem(value: 'Custom', child: Text('Custom')),
                ],
                onChanged: (value) {
                  if (value != null && value != 'Custom') _selectPreset(value);
                },
              ),
              const SizedBox(height: 8),
              for (var index = 0; index < widget.equalizerParameters!.bands.length; index++)
                _BandSlider(
                   label: _frequencyLabel(widget.equalizerParameters!.bands[index].centerFrequency),
                  value: index < _bandGains.length ? _bandGains[index] : 0,
                  min: widget.equalizerParameters!.minDecibels,
                  max: widget.equalizerParameters!.maxDecibels,
                  enabled: _equalizerEnabled,
                  onChanged: (value) {
                    setState(() {
                      _bandGains[index] = value;
                      _preset = 'Custom';
                    });
                    widget.onBandGain(index, value);
                  },
                ),
            ],
            const Divider(height: 34),
            const Text('OUTPUT',
                style: TextStyle(fontSize: 11, letterSpacing: 1.6, color: Color(0xFF989CA8))),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Loudness enhancement'),
              subtitle: const Text('Boost quieter tracks. High boost can distort some recordings.'),
              value: _loudnessEnabled,
              onChanged: (value) {
                setState(() => _loudnessEnabled = value);
                widget.onLoudnessEnabled(value);
              },
            ),
            _BandSlider(
              label: 'Boost  ·  ' + _loudnessGain.toStringAsFixed(1) + ' dB',
              value: _loudnessGain,
              min: 0,
              max: 6,
              enabled: _loudnessEnabled,
              onChanged: (value) {
                setState(() => _loudnessGain = value);
                widget.onLoudnessGain(value);
              },
            ),
            _BandSlider(
              label: 'Player volume  ·  ' + (_appVolume * 100).round().toString() + '%',
              value: _appVolume,
              min: 0,
              max: 1,
              enabled: true,
              onChanged: (value) {
                setState(() => _appVolume = value);
                widget.onVolume(value);
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Skip silence'),
              subtitle: const Text('Skip detected silence between speech or music segments.'),
              value: _skipSilenceEnabled,
              onChanged: (value) {
                setState(() => _skipSilenceEnabled = value);
                widget.onSkipSilence(value);
              },
            ),
            const Divider(height: 34),
            const Text('PLAYBACK',
                style: TextStyle(fontSize: 11, letterSpacing: 1.6, color: Color(0xFF989CA8))),
            _BandSlider(
              label: 'Speed  ·  ' + _playbackSpeed.toStringAsFixed(2) + '×',
              value: _playbackSpeed,
              min: 0.5,
              max: 2,
              enabled: true,
              onChanged: (value) {
                setState(() => _playbackSpeed = value);
                widget.onPlaybackSpeed(value);
              },
            ),
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Shuffle, repeat, seek, queue, and a sleep timer are available from the Now playing screen.',
                  style: TextStyle(color: Color(0xFF989CA8))),
            ),
          ],
        ),
      );
}

class _BandSlider extends StatelessWidget {
  const _BandSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          Slider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: max - min > 2 ? 20 : 30,
            activeColor: _accent,
            onChanged: enabled ? onChanged : null,
          ),
        ],
      );
}
