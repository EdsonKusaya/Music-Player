import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const MusicPlayerApp());

const _libraryChannel = MethodChannel('music_player/library');
const _changeChannel = EventChannel('music_player/library_changes');
const _accent = Color(0xFFB7F36B);

class MusicPlayerApp extends StatelessWidget {
  const MusicPlayerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Music Player',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: const Color(0xFF10110F),
          colorScheme: ColorScheme.fromSeed(
            seedColor: _accent,
            brightness: Brightness.dark,
            surface: const Color(0xFF191B18),
          ),
          useMaterial3: true,
        ),
        home: const PlayerPage(),
      );
}

class Track {
  const Track({
    required this.id,
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    required this.dateAddedMs,
  });

  final String id;
  final String path;
  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final int dateAddedMs;

  factory Track.fromMap(Map<Object?, Object?> map) => Track(
        id: map['id']?.toString() ?? map['path']?.toString() ?? '',
        path: map['path']?.toString() ?? '',
        title: map['title']?.toString().trim().isNotEmpty == true
            ? map['title'].toString()
            : (map['displayName']?.toString() ?? 'Unknown track'),
        artist: map['artist']?.toString() ?? 'Unknown artist',
        album: map['album']?.toString() ?? 'Unknown album',
        durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
        dateAddedMs: (map['dateAddedMs'] as num?)?.toInt() ?? 0,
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
  const PlayerPage({super.key});

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  final AudioPlayer _player = AudioPlayer();
  final List<Track> _tracks = [];
  final List<MusicPlaylist> _playlists = [];
  final Set<String> _favorites = {};
  final Set<String> _selectedPlaylists = {};
  final Map<String, int> _playCounts = {};
  final Map<String, int> _recentPlays = {};
  List<Track> _queue = [];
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
    _loadSavedState();
    _requestAccessAndScan();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _changeSubscription?.cancel();
    _indexSubscription?.cancel();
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
    if (!mounted) return;
    setState(() {
      _favorites.addAll(savedFavorites);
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
          ..addAll(tracks);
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
        children: _queue.map((track) => AudioSource.uri(Uri.file(track.path))).toList(),
      );
      await _player.setAudioSource(source, initialIndex: safeIndex);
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
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 18),
      leading: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: isCurrent ? _accent.withValues(alpha: 0.15) : const Color(0xFF222520),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(
          isCurrent ? Icons.equalizer_rounded : Icons.music_note_rounded,
          color: isCurrent ? _accent : const Color(0xFFAEB1A8),
        ),
      ),
      title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        detail ?? (track.artist + '  ·  ' + _durationLabel(track.durationMs)),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Color(0xFFA4A79F)),
      ),
      trailing: IconButton(
        tooltip: isFavorite ? 'Remove from favorites' : 'Add to favorites',
        onPressed: () => _toggleFavorite(track),
        icon: Icon(
          isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          color: isFavorite ? const Color(0xFFFF8A9A) : const Color(0xFFA4A79F),
        ),
      ),
      onTap: () => _playTracks(_tracks, startIndex: _tracks.indexOf(track)),
    );
  }

  Widget _emptyState(String title, String description, {VoidCallback? action}) =>
      Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.library_music_outlined, size: 44, color: Color(0xFFA4A79F)),
              const SizedBox(height: 14),
              Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(description, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFA4A79F))),
              if (action != null) ...[
                const SizedBox(height: 16),
                FilledButton(onPressed: action, child: const Text('Try again')),
              ],
            ],
          ),
        ),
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
    return RefreshIndicator(
      color: _accent,
      onRefresh: () => _scanLibrary(),
      child: ListView.builder(
        itemCount: _tracks.length,
        itemBuilder: (context, index) => _trackTile(_tracks[index]),
      ),
    );
  }

  Widget _playlistsTab() {
    final combined = _combinedSelectedPlaylists();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _selectedPlaylists.isEmpty
                      ? _playlists.length.toString() + ' playlists'
                      : _selectedPlaylists.length.toString() + ' selected to combine',
                  style: const TextStyle(color: Color(0xFFA4A79F)),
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
          child: _playlists.isEmpty
              ? _emptyState('Make your first playlist', 'Choose songs from your library, then combine several playlists into one queue.')
              : ListView.builder(
                  itemCount: _playlists.length,
                  itemBuilder: (context, index) {
                    final playlist = _playlists[index];
                    final selected = _selectedPlaylists.contains(playlist.id);
                    final songs = _tracksForPlaylist(playlist);
                    return ListTile(
                      leading: Checkbox(
                        value: selected,
                        onChanged: (value) => setState(() {
                          if (value == true) {
                            _selectedPlaylists.add(playlist.id);
                          } else {
                            _selectedPlaylists.remove(playlist.id);
                          }
                        }),
                      ),
                      title: Text(playlist.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(songs.length.toString() + ' tracks'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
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
    final favorites = _tracks.where((track) => _favorites.contains(track.id)).toList();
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
                  _tracks.where((track) => _recentPlays.containsKey(track.id)).toList()
                    ..sort((a, b) => (_recentPlays[b.id] ?? 0).compareTo(_recentPlays[a.id] ?? 0)),
                  (track) => DateTime.fromMillisecondsSinceEpoch(_recentPlays[track.id] ?? 0).toLocal().toString().substring(0, 16),
                ),
                _historyList(
                  _tracks.where((track) => (_playCounts[track.id] ?? 0) > 0).toList()
                    ..sort((a, b) => (_playCounts[b.id] ?? 0).compareTo(_playCounts[a.id] ?? 0)),
                  (track) => (_playCounts[track.id] ?? 0).toString() + ' plays',
                ),
                _historyList(
                  _tracks.toList()..sort((a, b) => b.dateAddedMs.compareTo(a.dateAddedMs)),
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
      color: const Color(0xFF20231D),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
        child: Row(
          children: [
            const Icon(Icons.graphic_eq_rounded, color: _accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Color(0xFFA4A79F))),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    const titles = ['Tracks', 'Playlists', 'Favorites', 'Activity'];
    final pages = [_tracksTab(), _playlistsTab(), _favoritesTab(), _activityTab()];
    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tab], style: const TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          if (_tab == 0)
            IconButton(
              tooltip: 'Refresh music library',
              onPressed: _loading ? null : () => _scanLibrary(),
              icon: const Icon(Icons.refresh_rounded),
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
          Expanded(child: pages[_tab]),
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
        ],
      ),
    );
  }
}
