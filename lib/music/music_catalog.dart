import 'online_music.dart';

/// A ready-to-use royalty-free track shown in the music library.
///
/// The point of this list is that nobody has to search: open MUSIC, see a
/// wall of party-ready songs, tap play to hear one, tap USE to take it. Every
/// entry is freely licensed (Creative Commons Attribution) and already has a
/// stable public download URL, so "loading" is just a download rather than a
/// hunt through a search engine.
///
/// Attribution is not optional under CC BY. The credit is carried through
/// [OnlineTrack.credit] and stored on the event, so the finished spin always
/// knows who made the song.
class BuiltInTrack {
  const BuiltInTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.genre,
    required this.mood,
    required this.downloadUrl,
    required this.sourceUrl,
    this.license = 'CC BY 3.0',
    this.licenseUrl = 'https://creativecommons.org/licenses/by/3.0/',
  });

  final String id;
  final String title;
  final String artist;
  final String genre;
  final String mood;
  final String downloadUrl;
  final String sourceUrl;
  final String license;
  final String licenseUrl;

  /// One line for the library card, e.g. "Dance · CC BY 3.0".
  String get subtitle => '$genre · $license';

  String get credit => '$artist · $license';

  String get mimeType =>
      downloadUrl.endsWith('.ogg') || downloadUrl.endsWith('.oga')
      ? 'audio/ogg'
      : 'audio/mpeg';

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return title.toLowerCase().contains(q) ||
        artist.toLowerCase().contains(q) ||
        genre.toLowerCase().contains(q) ||
        mood.toLowerCase().contains(q);
  }

  OnlineTrack toOnlineTrack() => OnlineTrack(
    id: id,
    title: title,
    artist: artist,
    downloadUrl: downloadUrl,
    sourceUrl: sourceUrl,
    license: license,
    licenseUrl: licenseUrl,
    credit: credit,
    mimeType: mimeType,
  );
}

/// Curated, party-first royalty-free library.
///
/// All tracks are by Kevin MacLeod (incompetech.com), released under
/// Creative Commons Attribution 3.0 and mirrored on Wikimedia Commons, which
/// gives us a direct, hotlinkable file URL. The ordering is deliberate: the
/// first screenful is the music an event booth actually reaches for.
const List<BuiltInTrack> kBuiltInTracks = [
  BuiltInTrack(
    id: 'sunflower-dance-party',
    title: 'Sunflower Dance Party',
    artist: 'Kevin MacLeod',
    genre: 'Dance',
    mood: 'Upbeat',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/f/f5/'
        'Sunflower_Dance_Party_%28ISRC_USUAN1500003%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Sunflower_Dance_Party_(ISRC_USUAN1500003).mp3',
  ),
  BuiltInTrack(
    id: 'who-likes-to-party',
    title: 'Who Likes to Party',
    artist: 'Kevin MacLeod',
    genre: 'Party',
    mood: 'Energy',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/d/dd/'
        'Who_Likes_to_Party_%28ISRC_USUAN1200075%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Who_Likes_to_Party_(ISRC_USUAN1200075).mp3',
  ),
  BuiltInTrack(
    id: 'enter-the-party',
    title: 'Enter the Party',
    artist: 'Kevin MacLeod',
    genre: 'Party',
    mood: 'Energy',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/2/22/'
        'Enter_the_Party_%28ISRC_USUAN1100240%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Enter_the_Party_(ISRC_USUAN1100240).mp3',
  ),
  BuiltInTrack(
    id: 'beach-party',
    title: 'Beach Party',
    artist: 'Kevin MacLeod',
    genre: 'Party',
    mood: 'Summer',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/7/72/'
        'Beach_Party_%28ISRC_USUAN1100613%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Beach_Party_(ISRC_USUAN1100613).mp3',
  ),
  BuiltInTrack(
    id: 'upbeat-forever',
    title: 'Upbeat Forever',
    artist: 'Kevin MacLeod',
    genre: 'Upbeat',
    mood: 'Happy',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/1/18/'
        'Upbeat_Forever_%28ISRC_USUAN1500063%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Upbeat_Forever_(ISRC_USUAN1500063).mp3',
  ),
  BuiltInTrack(
    id: 'funky-chunk',
    title: 'Funky Chunk',
    artist: 'Kevin MacLeod',
    genre: 'Funk',
    mood: 'Groove',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/a/a2/'
        'Funky_Chunk_%28ISRC_USUAN1500054%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Funky_Chunk_(ISRC_USUAN1500054).mp3',
  ),
  BuiltInTrack(
    id: 'flutey-funk',
    title: 'Flutey Funk',
    artist: 'Kevin MacLeod',
    genre: 'Funk',
    mood: 'Groove',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/0/04/'
        'Flutey_Funk_%28ISRC_USUAN1100519%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Flutey_Funk_(ISRC_USUAN1100519).mp3',
  ),
  BuiltInTrack(
    id: 'hep-cats',
    title: 'Hep Cats',
    artist: 'Kevin MacLeod',
    genre: 'Swing',
    mood: 'Jazzy',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/7/7b/'
        'Hep_Cats_%28ISRC_USUAN1500022%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Hep_Cats_(ISRC_USUAN1500022).mp3',
  ),
  BuiltInTrack(
    id: 'wepa',
    title: 'Wepa',
    artist: 'Kevin MacLeod',
    genre: 'Latin',
    mood: 'Party',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/e/ec/'
        'Wepa_%28ISRC_USUAN1700020%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Wepa_(ISRC_USUAN1700020).mp3',
  ),
  BuiltInTrack(
    id: 'master-of-the-feast',
    title: 'Master of the Feast',
    artist: 'Kevin MacLeod',
    genre: 'Celebration',
    mood: 'Big',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/0/06/'
        'Master_of_the_Feast_%28ISRC_USUAN1400019%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Master_of_the_Feast_(ISRC_USUAN1400019).mp3',
  ),
  BuiltInTrack(
    id: 'beachfront-celebration',
    title: 'Beachfront Celebration',
    artist: 'Kevin MacLeod',
    genre: 'Celebration',
    mood: 'Big',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/a/a8/'
        'Beachfront_Celebration_%28ISRC_USUAN1200022%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Beachfront_Celebration_(ISRC_USUAN1200022).mp3',
  ),
  BuiltInTrack(
    id: 'aitech',
    title: 'Aitech',
    artist: 'Kevin MacLeod',
    genre: 'Electronic',
    mood: 'Club',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/3/3b/'
        'Aitech_%28ISRC_USUAN1100336%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Aitech_(ISRC_USUAN1100336).mp3',
  ),
  BuiltInTrack(
    id: 'basic-implosion',
    title: 'Basic Implosion',
    artist: 'Kevin MacLeod',
    genre: 'Electronic',
    mood: 'Club',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/c/c9/'
        'Basic_Implosion_%28ISRC_USUAN1600032%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Basic_Implosion_(ISRC_USUAN1600032).mp3',
  ),
  BuiltInTrack(
    id: 'pixel-peeker-polka',
    title: 'Pixel Peeker Polka',
    artist: 'Kevin MacLeod',
    genre: 'Polka',
    mood: 'Fun',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/f/f6/'
        'Kevin_MacLeod_-_Pixel_Peeker_Polka_-_faster.ogg',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Kevin_MacLeod_-_Pixel_Peeker_Polka_-_faster.ogg',
  ),
  BuiltInTrack(
    id: 'hot-swing',
    title: 'Hot Swing',
    artist: 'Kevin MacLeod',
    genre: 'Swing',
    mood: 'Jazzy',
    downloadUrl:
        'https://upload.wikimedia.org/wikipedia/commons/f/f6/'
        'Hot_Swing_%28ISRC_USUAN1100202%29.mp3',
    sourceUrl:
        'https://commons.wikimedia.org/wiki/'
        'File:Hot_Swing_(ISRC_USUAN1100202).mp3',
  ),
];
