class Track {
  const Track({
    required this.id,
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumId,
    required this.durationMs,
    required this.dateAddedMs,
  });

  final String id;
  final String path;
  final String title;
  final String artist;
  final String album;
  final String albumId;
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
        albumId: map['albumId']?.toString() ?? '',
        durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
        dateAddedMs: (map['dateAddedMs'] as num?)?.toInt() ?? 0,
      );

  Map<String, Object> toJson() => {
        'id': id,
        'path': path,
        'title': title,
        'artist': artist,
        'album': album,
        'albumId': albumId,
        'durationMs': durationMs,
        'dateAddedMs': dateAddedMs,
      };

  factory Track.fromJson(Map<String, dynamic> json) => Track(
        id: json['id'] as String? ?? '',
        path: json['path'] as String? ?? '',
        title: json['title'] as String? ?? 'Untitled song',
        artist: json['artist'] as String? ?? 'Unknown artist',
        album: json['album'] as String? ?? 'Created songs',
        albumId: json['albumId'] as String? ?? '',
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        dateAddedMs: (json['dateAddedMs'] as num?)?.toInt() ?? 0,
      );
}
