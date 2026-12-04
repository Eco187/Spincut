/// A song that has been saved to the phone and is ready to trim.
///
/// This is the hand-off between the music screen and the event: once a track
/// exists here with a [localPath], the editor can probe it, audition a window
/// and put it under a spin.
class OnlineTrack {
  const OnlineTrack({
    required this.id,
    required this.title,
    required this.downloadUrl,
    required this.sourceUrl,
    this.artist = '',
    this.license = '',
    this.licenseUrl = '',
    this.credit = '',
    this.mimeType = '',
    this.localPath = '',
  });

  final String id;
  final String title;
  final String downloadUrl;
  final String sourceUrl;
  final String artist;
  final String license;
  final String licenseUrl;
  final String credit;
  final String mimeType;
  final String localPath;

  String get displayArtist => artist.isEmpty ? 'Unknown artist' : artist;

  OnlineTrack copyWith({String? localPath}) => OnlineTrack(
    id: id,
    title: title,
    downloadUrl: downloadUrl,
    sourceUrl: sourceUrl,
    artist: artist,
    license: license,
    licenseUrl: licenseUrl,
    credit: credit,
    mimeType: mimeType,
    localPath: localPath ?? this.localPath,
  );
}

/// A music failure with a message that can be shown to the host as-is.
class OnlineMusicException implements Exception {
  const OnlineMusicException(this.message);

  final String message;

  @override
  String toString() => message;
}
