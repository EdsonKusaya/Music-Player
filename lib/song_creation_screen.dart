import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/track.dart';

const _createAccent = Color(0xFFF59E0B);

class SongProject {
  const SongProject({required this.id, required this.title, required this.lyrics, required this.backingId, required this.updatedAt});
  final String id;
  final String title;
  final String lyrics;
  final String? backingId;
  final int updatedAt;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'lyrics': lyrics, 'backingId': backingId, 'updatedAt': updatedAt};
  factory SongProject.fromJson(Map<String, dynamic> json) => SongProject(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? 'Untitled song',
        lyrics: json['lyrics'] as String? ?? '',
        backingId: json['backingId'] as String?,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

class SongCreationScreen extends StatefulWidget {
  const SongCreationScreen({
    required this.libraryTracks,
    required this.player,
    required this.onStartTrack,
    required this.onCreatedTrack,
    required this.onCreatedTracksLoaded,
    super.key,
  });
  final List<Track> libraryTracks;
  final AudioPlayer player;
  final ValueChanged<Track> onStartTrack;
  final ValueChanged<Track> onCreatedTrack;
  final ValueChanged<List<Track>> onCreatedTracksLoaded;

  @override
  State<SongCreationScreen> createState() => _SongCreationScreenState();
}

class _SongCreationScreenState extends State<SongCreationScreen> {
  static const _apiKeyStorage = 'gemini_api_key';
  static const _songsStorage = 'cadence_created_songs';
  static const _projectsStorage = 'cadence_song_projects';

  final _secureStorage = const FlutterSecureStorage();
  final _recorder = AudioRecorder();
  final _aiTitle = TextEditingController();
  final _aiStyle = TextEditingController();
  final _aiLyrics = TextEditingController();
  final _draftTitle = TextEditingController();
  final _draftLyrics = TextEditingController();
  final List<Track> _created = [];
  final List<SongProject> _projects = [];
  String? _apiKey;
  String? _backingId;
  String? _editingId;
  String _length = 'full';
  bool _instrumental = false;
  bool _generating = false;
  bool _recording = false;
  bool _mixing = false;
  String? _status;
  Duration _recordingDuration = Duration.zero;
  Timer? _timer;
  double _backingVolume = 0.85;
  double _vocalVolume = 1.0;

  Track? _findTrack(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final track in widget.libraryTracks) {
      if (track.id == id) return track;
    }
    return null;
  }

  Track? get _backing => _findTrack(_backingId);

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_recorder.dispose());
    _aiTitle.dispose();
    _aiStyle.dispose();
    _aiLyrics.dispose();
    _draftTitle.dispose();
    _draftLyrics.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final songList = jsonDecode(prefs.getString(_songsStorage) ?? '[]') as List<dynamic>;
    final saved = <Track>[];
    for (final item in songList) {
      final track = Track.fromJson(item as Map<String, dynamic>);
      if (track.path.isNotEmpty && await File(track.path).exists()) saved.add(track);
    }
    final projectList = jsonDecode(prefs.getString(_projectsStorage) ?? '[]') as List<dynamic>;
    final projects = projectList.map((item) => SongProject.fromJson(item as Map<String, dynamic>)).toList();
    final key = await _secureStorage.read(key: _apiKeyStorage);
    if (!mounted) return;
    setState(() {
      _created.addAll(saved);
      _projects.addAll(projects);
      _apiKey = key;
    });
    widget.onCreatedTracksLoaded(saved);
    if (saved.length != songList.length) await _saveSongs();
  }

  Future<void> _saveSongs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_songsStorage, jsonEncode(_created.map((track) => track.toJson()).toList()));
  }

  Future<void> _saveProjects() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_projectsStorage, jsonEncode(_projects.map((project) => project.toJson()).toList()));
  }

  Future<void> _configureKey() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ApiKeyPage(initialValue: _apiKey),
      ),
    );
    if (result == 'remove') {
      await _secureStorage.delete(key: _apiKeyStorage);
      if (mounted) setState(() => _apiKey = null);
    } else if (result != null && result.isNotEmpty) {
      await _secureStorage.write(key: _apiKeyStorage, value: result);
      if (mounted) setState(() => _apiKey = result);
    }
  }

  String _makePrompt() {
    final title = _aiTitle.text.trim().isEmpty ? 'an original song' : 'a song titled "${_aiTitle.text.trim()}"';
    final style = _aiStyle.text.trim().isEmpty ? 'warm, melodic contemporary pop' : _aiStyle.text.trim();
    final length = _length == 'full' ? 'a complete song around two minutes long' : 'a 30-second preview';
    final words = _instrumental
        ? 'Instrumental only, with no vocals.'
        : _aiLyrics.text.trim().isEmpty
            ? 'Write original lyrics and sing them clearly.'
            : 'Sing these lyrics and preserve the words and section labels as closely as possible:\n\n${_aiLyrics.text.trim()}';
    return 'Create $length, $title. Musical style: $style. $words Use a coherent melody and polished arrangement.';
  }

  Future<void> _generate() async {
    if (_generating) return;
    if (_apiKey == null || _apiKey!.isEmpty) {
      await _configureKey();
      if (_apiKey == null || _apiKey!.isEmpty) return;
    }
    final cost = _length == 'full' ? r'$0.08' : r'$0.04';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Generate song?'),
        content: Text('Google currently lists this at about $cost per generation. Your style prompt and lyrics will be sent to Google.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Generate')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _generating = true;
      _status = 'Creating your song. This may take a few minutes.';
    });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
    try {
      final request = await client.postUrl(Uri.parse('https://generativelanguage.googleapis.com/v1beta/interactions'));
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.headers.set('Api-Revision', '2026-05-20');
      request.headers.set('x-goog-api-key', _apiKey!);
      request.write(jsonEncode({
        'model': _length == 'full' ? 'lyria-3.5' : 'lyria-3-clip-preview',
        'input': _makePrompt(),
      }));
      final response = await request.close().timeout(const Duration(minutes: 10));
      final bodyText = await utf8.decoder.bind(response).join().timeout(const Duration(minutes: 10));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        String errorText = 'Google returned error ${response.statusCode}. Check your key and try again.';
        try {
          final error = (jsonDecode(bodyText) as Map<String, dynamic>)['error'];
          if (error is Map<String, dynamic> && error['message'] is String) errorText = error['message'] as String;
        } catch (_) {}
        throw StateError(errorText);
      }
      final payload = jsonDecode(bodyText) as Map<String, dynamic>;
      String? audioData;
      final textBlocks = <String>[];
      final outputAudio = payload['output_audio'];
      if (outputAudio is Map<String, dynamic> && outputAudio['data'] is String) audioData = outputAudio['data'] as String;
      if (payload['output_text'] is String) textBlocks.add(payload['output_text'] as String);
      final steps = payload['steps'];
      if (steps is List<dynamic>) {
        for (final step in steps) {
          if (step is! Map<String, dynamic> || step['type'] != 'model_output') continue;
          final contents = step['content'];
          if (contents is! List<dynamic>) continue;
          for (final block in contents) {
            if (block is! Map<String, dynamic>) continue;
            if (block['type'] == 'audio' && block['data'] is String) audioData = block['data'] as String;
            if (block['type'] == 'text' && block['text'] is String) textBlocks.add(block['text'] as String);
          }
        }
      }
      if (audioData == null || audioData.isEmpty) throw StateError('Google did not return an audio file. Try again.');
      final root = await getApplicationDocumentsDirectory();
      final folder = Directory('${root.path}/Cadence creations');
      await folder.create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final title = _aiTitle.text.trim().isEmpty ? 'AI song $stamp' : _aiTitle.text.trim();
      final file = File('${folder.path}/cadence-$stamp.mp3');
      await file.writeAsBytes(base64Decode(audioData), flush: true);
      final lyrics = _aiLyrics.text.trim().isNotEmpty ? _aiLyrics.text.trim() : textBlocks.join('\n\n').trim();
      final track = Track(
        id: 'created-$stamp',
        path: file.path,
        title: title,
        artist: 'Made with Cadence',
        album: 'My Creations',
        albumId: '',
        durationMs: 0,
        dateAddedMs: stamp,
      );
      if (!mounted) return;
      setState(() {
        _created.insert(0, track);
        _aiLyrics.text = lyrics;
        _status = 'Your song is ready in My creations.';
      });
      await _saveSongs();
      widget.onCreatedTrack(track);
    } on TimeoutException {
      if (mounted) setState(() => _status = 'Generation timed out. Check your connection and try again.');
    } on StateError catch (error) {
      if (mounted) setState(() => _status = error.message);
    } catch (_) {
      if (mounted) setState(() => _status = 'Could not create the song. Check your connection and API key.');
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _generating = false);
    }
  }

  Widget _label(String value) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(value.toUpperCase(), style: const TextStyle(color: Color(0xFF989CA8), fontSize: 11, letterSpacing: 1.5, fontWeight: FontWeight.w700)),
      );

  Widget _aiTab() => ListView(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
        children: [
          Card(
            color: const Color(0xFF191C24),
            child: ListTile(
              leading: const CircleAvatar(backgroundColor: Color(0x1FF59E0B), child: Icon(Icons.auto_awesome_rounded, color: _createAccent)),
              title: const Text('Turn an idea into a song', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Generate vocals and music, or make a preview.', style: TextStyle(fontSize: 12)),
              trailing: IconButton(
                tooltip: _apiKey == null ? 'Connect AI music' : 'AI music connected',
                onPressed: _configureKey,
                icon: Icon(_apiKey == null ? Icons.key_rounded : Icons.verified_rounded, color: _apiKey == null ? const Color(0xFF989CA8) : _createAccent),
              ),
            ),
          ),
          _label('Your idea'),
          TextField(controller: _aiTitle, decoration: const InputDecoration(labelText: 'Song title', prefixIcon: Icon(Icons.title_rounded))),
          const SizedBox(height: 12),
          TextField(controller: _aiStyle, maxLines: 2, decoration: const InputDecoration(labelText: 'Style, mood and sound', hintText: 'e.g. hopeful Afro-pop, warm guitar, relaxed 96 BPM', prefixIcon: Icon(Icons.graphic_eq_rounded))),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: const Text('Instrumental only'),
            subtitle: const Text('Turn off to make a song with vocals.', style: TextStyle(fontSize: 12, color: Color(0xFF989CA8))),
            value: _instrumental,
            onChanged: (value) => setState(() => _instrumental = value),
          ),
          if (!_instrumental)
            TextField(
              controller: _aiLyrics,
              minLines: 5,
              maxLines: 10,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Lyrics (optional)', hintText: 'Write your own lyrics, or leave blank for AI-written lyrics.', alignLabelWithHint: true),
            ),
          _label('Length'),
          Wrap(
            spacing: 10,
            children: [
              ChoiceChip(label: const Text('Full song · about 2 min'), selected: _length == 'full', onSelected: (_) => setState(() => _length = 'full')),
              ChoiceChip(label: const Text('30-second preview'), selected: _length == 'preview', onSelected: (_) => setState(() => _length = 'preview')),
            ],
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _generating ? null : _generate,
            icon: _generating ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome_rounded),
            label: Text(_generating ? 'Creating song…' : 'Generate song  ·  ${_length == 'full' ? r'$0.08' : r'$0.04'}'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: _createAccent, foregroundColor: const Color(0xFF0C0D10)),
          ),
          if (_status != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_status!)),
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('Your key is encrypted on this phone. Prompts and lyrics are sent to Google for generation. Google charges per generated song.',
                style: TextStyle(fontSize: 11, height: 1.45, color: Color(0xFF7E8492))),
          ),
        ],
      );

  Future<void> _saveProject() async {
    if (_draftTitle.text.trim().isEmpty) {
      setState(() => _status = 'Add a title before saving your song draft.');
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final project = SongProject(
      id: _editingId ?? 'project-$now',
      title: _draftTitle.text.trim(),
      lyrics: _draftLyrics.text,
      backingId: _backingId,
      updatedAt: now,
    );
    setState(() {
      final index = _projects.indexWhere((item) => item.id == project.id);
      if (index < 0) {
        _projects.insert(0, project);
      } else {
        _projects[index] = project;
      }
      _editingId = project.id;
      _status = 'Draft saved on this phone.';
    });
    await _saveProjects();
  }

  void _openProject(SongProject project) {
    setState(() {
      _editingId = project.id;
      _draftTitle.text = project.title;
      _draftLyrics.text = project.lyrics;
      _backingId = project.backingId;
      _status = 'Draft opened.';
    });
  }

  Future<void> _removeProject(SongProject project) async {
    setState(() {
      _projects.removeWhere((item) => item.id == project.id);
      if (_editingId == project.id) {
        _editingId = null;
        _draftTitle.clear();
        _draftLyrics.clear();
      }
    });
    await _saveProjects();
  }

  Widget _studioTab() {
    final selected = widget.libraryTracks.any((track) => track.id == _backingId) ? _backingId! : '';
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
      children: [
        Card(
          color: const Color(0xFF191C24),
          child: const ListTile(
            leading: Icon(Icons.mic_rounded, color: _createAccent),
            title: Text('Write, record and mix your own song', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('Choose a backing track, write lyrics and record vocals.', style: TextStyle(fontSize: 12)),
          ),
        ),
        _label('Song draft'),
        TextField(controller: _draftTitle, decoration: const InputDecoration(labelText: 'Song title', prefixIcon: Icon(Icons.title_rounded))),
        const SizedBox(height: 12),
        TextField(controller: _draftLyrics, minLines: 5, maxLines: 10, decoration: const InputDecoration(labelText: 'Lyrics', hintText: 'Write your verses and chorus…', alignLabelWithHint: true)),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: selected,
          decoration: const InputDecoration(labelText: 'Backing track from your library', prefixIcon: Icon(Icons.library_music_rounded)),
          items: [
            const DropdownMenuItem<String>(value: '', child: Text('Choose a backing track')),
            ...widget.libraryTracks.map((track) => DropdownMenuItem<String>(value: track.id, child: Text(track.title, overflow: TextOverflow.ellipsis))),
          ],
          onChanged: (value) => setState(() => _backingId = value == null || value.isEmpty ? null : value),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Use headphones while recording to reduce backing-track sound in your microphone.', style: TextStyle(color: Color(0xFF989CA8), fontSize: 12)),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: OutlinedButton.icon(onPressed: _backing == null || _recording || _mixing ? null : () => widget.onStartTrack(_backing!), icon: const Icon(Icons.play_arrow_rounded), label: const Text('Preview'))),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                onPressed: _backing == null || _mixing ? null : (_recording ? _finishTake : _startTake),
                icon: Icon(_recording ? Icons.stop_rounded : Icons.fiber_manual_record_rounded),
                label: Text(_recording ? 'Stop  ·  ${_time(_recordingDuration)}' : 'Record vocals'),
                style: FilledButton.styleFrom(backgroundColor: _recording ? const Color(0xFFDC2626) : _createAccent, foregroundColor: const Color(0xFF0C0D10)),
              ),
            ),
          ],
        ),
        if (_recording || _mixing) ...[
          const SizedBox(height: 12),
          Text('Backing ${(_backingVolume * 100).round()}%  ·  Vocals ${(_vocalVolume * 100).round()}%', style: const TextStyle(fontSize: 12, color: Color(0xFF989CA8))),
          Slider(value: _backingVolume, onChanged: (value) => setState(() => _backingVolume = value)),
          Slider(value: _vocalVolume, min: 0, max: 1.5, onChanged: (value) => setState(() => _vocalVolume = value)),
        ],
        if (_mixing) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator(color: _createAccent)),
        if (_status != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_status!)),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(onPressed: _saveProject, icon: const Icon(Icons.save_outlined), label: const Text('Save lyric draft')),
        _label('Saved drafts'),
        if (_projects.isEmpty)
          const Text('Your lyric and backing-track projects will appear here.', style: TextStyle(color: Color(0xFF989CA8), fontSize: 12))
        else
          ..._projects.map((project) {
            final backing = _findTrack(project.backingId);
            return Card(
              color: const Color(0xFF13151B),
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(Icons.edit_note_rounded, color: _createAccent),
                title: Text(project.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(backing?.title ?? (project.backingId == null ? 'Lyrics draft' : 'Backing track unavailable')),
                onTap: () => _openProject(project),
                trailing: IconButton(tooltip: 'Delete draft', onPressed: () => _removeProject(project), icon: const Icon(Icons.delete_outline_rounded)),
              ),
            );
          }),
      ],
    );
  }

  String _time(Duration duration) => '${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}';

  Future<void> _startTake() async {
    final backing = _backing;
    if (backing == null) {
      setState(() => _status = 'Choose a backing track before recording.');
      return;
    }
    try {
      if (!await _recorder.hasPermission()) {
        setState(() => _status = 'Microphone permission is needed to record vocals.');
        return;
      }
      final root = await getApplicationDocumentsDirectory();
      final folder = Directory('${root.path}/Cadence takes');
      await folder.create(recursive: true);
      final path = '${folder.path}/take-${DateTime.now().millisecondsSinceEpoch}.wav';
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 48000, numChannels: 1, autoGain: false, echoCancel: false, noiseSuppress: false),
        path: path,
      );
      widget.onStartTrack(backing);
      _recordingDuration = Duration.zero;
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _recordingDuration += const Duration(seconds: 1));
      });
      if (mounted) setState(() => _recording = true);
    } catch (_) {
      if (mounted) setState(() => _status = 'Could not start recording. Check microphone permission and try again.');
    }
  }

  String _pathArg(String value) => '"${value.replaceAll('"', r'\"')}"';

  Future<void> _finishTake() async {
    _timer?.cancel();
    final takePath = await _recorder.stop();
    await widget.player.pause();
    final backing = _backing;
    if (!mounted) return;
    if (takePath == null || backing == null) {
      setState(() {
        _recording = false;
        _status = 'The recording could not be saved. Please try again.';
      });
      return;
    }
    setState(() {
      _recording = false;
      _mixing = true;
      _status = 'Mixing your vocals with the backing track…';
    });
    try {
      final root = await getApplicationDocumentsDirectory();
      final folder = Directory('${root.path}/Cadence creations');
      await folder.create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final title = _draftTitle.text.trim().isEmpty ? 'My song $stamp' : _draftTitle.text.trim();
      final output = '${folder.path}/cadence-mix-$stamp.mp3';
      final filter = '[0:a]volume=$_backingVolume[bed];[1:a]volume=$_vocalVolume[vox];[bed][vox]amix=inputs=2:duration=longest:normalize=0,alimiter=limit=0.95[out]';
      final command = '-i ${_pathArg(backing.path)} -i ${_pathArg(takePath)} -filter_complex "$filter" -map "[out]" -shortest -c:a libmp3lame -b:a 320k -ar 48000 -y ${_pathArg(output)}';
      final session = await FFmpegKit.execute(command);
      final returnCode = await session.getReturnCode();
      if (!ReturnCode.isSuccess(returnCode) || !await File(output).exists()) {
        throw StateError('Mixdown failed. Try another backing track or record a longer take.');
      }
      final track = Track(
        id: 'created-$stamp',
        path: output,
        title: title,
        artist: 'Recorded with Cadence',
        album: 'My Creations',
        albumId: '',
        durationMs: 0,
        dateAddedMs: stamp,
      );
      final project = SongProject(id: _editingId ?? 'project-$stamp', title: title, lyrics: _draftLyrics.text, backingId: backing.id, updatedAt: stamp);
      if (!mounted) return;
      setState(() {
        _created.insert(0, track);
        final index = _projects.indexWhere((item) => item.id == project.id);
        if (index < 0) {
          _projects.insert(0, project);
        } else {
          _projects[index] = project;
        }
        _editingId = project.id;
        _draftTitle.text = title;
        _mixing = false;
        _status = 'Your mixed song is ready in My creations.';
      });
      await _saveSongs();
      await _saveProjects();
      widget.onCreatedTrack(track);
      try {
        await File(takePath).delete();
      } catch (_) {}
    } catch (error) {
      if (mounted) setState(() {
        _mixing = false;
        _status = error is StateError ? error.message : 'Mixdown failed. Please try again.';
      });
    }
  }

  Widget _creationsTab() => ListView(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
        children: [
          const Text('Generated and recorded songs are saved on this phone.', style: TextStyle(color: Color(0xFF989CA8), fontSize: 13)),
          const SizedBox(height: 12),
          if (_created.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(child: Text('Your songs will appear here.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF989CA8)))),
            ),
          ..._created.map((track) => Card(
                color: const Color(0xFF13151B),
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const CircleAvatar(backgroundColor: Color(0x1FF59E0B), child: Icon(Icons.music_note_rounded, color: _createAccent)),
                  title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(track.artist),
                  trailing: IconButton(tooltip: 'Play ${track.title}', onPressed: () => widget.onStartTrack(track), icon: const Icon(Icons.play_circle_fill_rounded, color: _createAccent, size: 32)),
                  onTap: () => widget.onStartTrack(track),
                ),
              )),
        ],
      );

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 3,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
              child: Row(
                children: [
                  Container(width: 40, height: 40, decoration: BoxDecoration(color: const Color(0x1FF59E0B), borderRadius: BorderRadius.circular(13)), child: const Icon(Icons.auto_awesome_rounded, color: _createAccent)),
                  const SizedBox(width: 11),
                  const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Create music', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                    SizedBox(height: 2),
                    Text('Write it, record it, or let AI help.', style: TextStyle(fontSize: 12, color: Color(0xFF989CA8))),
                  ])),
                ],
              ),
            ),
            const TabBar(isScrollable: true, tabs: [Tab(text: 'AI song'), Tab(text: 'Songwriter studio'), Tab(text: 'My creations')]),
            Expanded(child: TabBarView(children: [_aiTab(), _studioTab(), _creationsTab()])),
          ],
        ),
      );
}

class ApiKeyPage extends StatefulWidget {
  const ApiKeyPage({required this.initialValue, super.key});

  final String? initialValue;

  @override
  State<ApiKeyPage> createState() => _ApiKeyPageState();
}

class _ApiKeyPageState extends State<ApiKeyPage> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Connect Gemini music')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text(
                'Add your Google AI Studio API key to generate music. It will be encrypted and saved on this phone.',
                style: TextStyle(height: 1.5),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _controller,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Google AI Studio API key',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.key_rounded),
                ),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
                child: const Text('Save on this phone'),
              ),
              if (widget.initialValue != null) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.of(context).pop('remove'),
                  child: const Text('Remove saved key'),
                ),
              ],
            ],
          ),
        ),
      );
}
