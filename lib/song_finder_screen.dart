import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

const _finderAccent = Color(0xFFF59E0B);
const _audDTestToken = 'test';
const _audDTokenStorageKey = 'audd_api_token';

class SongFinderScreen extends StatefulWidget {
  const SongFinderScreen({super.key});

  @override
  State<SongFinderScreen> createState() => _SongFinderScreenState();
}

class _SongFinderScreenState extends State<SongFinderScreen> {
  final _recorder = AudioRecorder();
  final _secureStorage = const FlutterSecureStorage();
  final _tokenController = TextEditingController();
  Timer? _timer;
  int _secondsLeft = 10;
  bool _loadingToken = true;
  bool _listening = false;
  bool _identifying = false;
  bool _tokenSaved = false;
  String? _message;
  Map<String, dynamic>? _result;

  @override
  void initState() {
    super.initState();
    unawaited(_loadToken());
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_recorder.dispose());
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _loadToken() async {
    final token = await _secureStorage.read(key: _audDTokenStorageKey);
    if (!mounted) return;
    _tokenController.text = token ?? '';
    setState(() {
      _tokenSaved = token != null && token.isNotEmpty;
      _loadingToken = false;
    });
  }

  Future<void> _saveToken() async {
    final token = _tokenController.text.trim();
    if (token.isEmpty) {
      await _secureStorage.delete(key: _audDTokenStorageKey);
      if (mounted) {
        setState(() {
          _tokenSaved = false;
          _message = 'Using AudD’s shared test token (up to 10 requests a day).';
        });
      }
      return;
    }
    await _secureStorage.write(key: _audDTokenStorageKey, value: token);
    if (mounted) {
      setState(() {
        _tokenSaved = true;
        _message = 'Your AudD token is saved securely on this phone.';
      });
    }
  }

  Future<void> _startListening() async {
    if (_listening || _identifying) return;
    try {
      if (!await _recorder.hasPermission()) {
        setState(() => _message = 'Allow microphone access to identify nearby music.');
        return;
      }
      final directory = await getTemporaryDirectory();
      final path = '${directory.path}/cadence-song-sample-${DateTime.now().millisecondsSinceEpoch}.wav';
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
          autoGain: false,
          echoCancel: false,
          noiseSuppress: false,
        ),
        path: path,
      );
      if (!mounted) return;
      setState(() {
        _secondsLeft = 10;
        _listening = true;
        _message = 'Listening… keep your phone near the music.';
        _result = null;
      });
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (_secondsLeft <= 1) {
          _timer?.cancel();
          unawaited(_finishListening());
        } else if (mounted) {
          setState(() => _secondsLeft -= 1);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not start recording. Check microphone permission and try again.');
    }
  }

  Future<void> _finishListening() async {
    if (!_listening) return;
    _timer?.cancel();
    String? path;
    try {
      path = await _recorder.stop();
    } catch (_) {
      path = null;
    }
    if (!mounted) return;
    setState(() {
      _listening = false;
      _identifying = true;
      _message = 'Checking the recording with AudD…';
    });
    if (path == null || !await File(path).exists()) {
      if (mounted) setState(() {
        _identifying = false;
        _message = 'The recording could not be saved. Please try again.';
      });
      return;
    }
    try {
      final result = await _recognize(path);
      if (!mounted) return;
      setState(() {
        _result = result;
        _identifying = false;
        _message = result == null
            ? 'No match found. Try moving closer to the music and listen again.'
            : 'Song identified.';
      });
    } catch (error) {
      if (mounted) setState(() {
        _identifying = false;
        _message = error is StateError ? error.message : 'Could not reach AudD. Check your internet connection and try again.';
      });
    } finally {
      try {
        await File(path).delete();
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>?> _recognize(String path) async {
    final token = _tokenController.text.trim().isEmpty ? _audDTestToken : _tokenController.text.trim();
    final boundary = 'CadenceForm${DateTime.now().microsecondsSinceEpoch}';
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse('https://api.audd.io/'));
      request.headers.set(HttpHeaders.contentTypeHeader, 'multipart/form-data; boundary=$boundary');

      void addField(String name, String value) {
        request.write('--$boundary\\r\\n');
        request.write('Content-Disposition: form-data; name="$name"\\r\\n\\r\\n');
        request.write('$value\\r\\n');
      }

      addField('api_token', token);
      addField('return', 'apple_music,spotify');
      final audioFile = File(path);
      request.write('--$boundary\\r\\n');
      request.write('Content-Disposition: form-data; name="file"; filename="cadence-sample.wav"\\r\\n');
      request.write('Content-Type: audio/wav\\r\\n\\r\\n');
      request.add(await audioFile.readAsBytes());
      request.write('\\r\\n--$boundary--\\r\\n');

      final response = await request.close().timeout(const Duration(seconds: 30));
      final body = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('AudD returned an error (${response.statusCode}). Try again in a moment.');
      }
      final payload = jsonDecode(body) as Map<String, dynamic>;
      if (payload['status'] != 'success') {
        final error = payload['error'];
        final errorText = error is Map<String, dynamic> ? error['error_message'] : null;
        if (errorText is String && errorText.isNotEmpty) throw StateError(errorText);
        throw StateError('AudD could not process this recording. Check your token and try again.');
      }
      final result = payload['result'];
      return result is Map<String, dynamic> ? result : null;
    } finally {
      client.close(force: true);
    }
  }

  Widget _resultCard() {
    final result = _result;
    if (result == null) return const SizedBox.shrink();
    final artist = result['artist'] as String? ?? 'Unknown artist';
    final title = result['title'] as String? ?? 'Unknown song';
    final album = result['album'] as String?;
    final releaseDate = result['release_date'] as String?;
    final songLink = result['song_link'] as String?;
    return Card(
      color: const Color(0xFF191C24),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.check_circle_rounded, color: _finderAccent, size: 30),
            const SizedBox(height: 12),
            Text(title, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(artist, style: const TextStyle(fontSize: 16, color: Color(0xFFCACBD1))),
            if (album != null && album.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Album: $album'),
            ],
            if (releaseDate != null && releaseDate.isNotEmpty) Text('Released: $releaseDate'),
            if (songLink != null && songLink.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('Song link', style: TextStyle(color: Color(0xFF989CA8), fontSize: 12)),
              SelectableText(songLink, style: const TextStyle(color: _finderAccent)),
            ],
            _serviceLink(result['spotify'], 'Spotify'),
            _serviceLink(result['apple_music'], 'Apple Music'),
          ],
        ),
      ),
    );
  }

  Widget _serviceLink(dynamic data, String label) {
    if (data is! Map<String, dynamic>) return const SizedBox.shrink();
    final url = data['url'] as String? ?? data['link'] as String?;
    if (url == null || url.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SelectableText('$label: $url', style: const TextStyle(color: _finderAccent)),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Identify a song')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Container(
              height: 190,
              decoration: BoxDecoration(
                color: const Color(0xFF191C24),
                borderRadius: BorderRadius.circular(28),
                gradient: const RadialGradient(
                  colors: [Color(0x33F59E0B), Color(0x00191C24)],
                  radius: 0.9,
                ),
              ),
              child: Center(
                child: Icon(
                  _listening ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
                  size: _listening ? 76 : 64,
                  color: _finderAccent,
                ),
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'What’s that song?',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            const Text(
              'Hold your phone near the music. Cadence records a short sample and sends it to AudD to find a match.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF989CA8), height: 1.5),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _identifying ? null : (_listening ? _finishListening : _startListening),
              icon: Icon(_listening ? Icons.stop_rounded : Icons.graphic_eq_rounded),
              label: Text(_listening ? 'Stop and identify  ·  $_secondsLeft s' : (_identifying ? 'Identifying…' : 'Identify nearby music')),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
                backgroundColor: _finderAccent,
                foregroundColor: const Color(0xFF0C0D10),
              ),
            ),
            if (_message != null) ...[
              const SizedBox(height: 14),
              Text(_message!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFCACBD1))),
            ],
            if (_identifying) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(color: _finderAccent),
            ],
            const SizedBox(height: 14),
            _resultCard(),
            const SizedBox(height: 16),
            Card(
              color: const Color(0xFF151820),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Recognition service', style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(
                      _tokenSaved
                          ? 'Using your saved AudD token.'
                          : 'Using AudD’s shared test token, limited to 10 requests per day.',
                      style: const TextStyle(color: Color(0xFF989CA8), fontSize: 12, height: 1.4),
                    ),
                    const SizedBox(height: 12),
                    if (_loadingToken)
                      const LinearProgressIndicator()
                    else ...[
                      TextField(
                        controller: _tokenController,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(
                          labelText: 'Personal AudD API token (optional)',
                          hintText: 'Paste your token here',
                          prefixIcon: Icon(Icons.key_rounded),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonal(
                              onPressed: _saveToken,
                              child: Text(_tokenSaved ? 'Update saved token' : 'Save token securely'),
                            ),
                          ),
                          if (_tokenSaved) ...[
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: 'Remove saved token',
                              onPressed: () async {
                                _tokenController.clear();
                                await _saveToken();
                              },
                              icon: const Icon(Icons.delete_outline_rounded),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      const SelectableText(
                        'Get a token at dashboard.audd.io',
                        style: TextStyle(color: Color(0xFF989CA8), fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      );
}
