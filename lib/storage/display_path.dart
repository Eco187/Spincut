/// The last path segment, whichever separator the string actually uses.
///
/// `path.split('/').last` silently returns the whole Windows path because those
/// strings contain no forward slash at all, so a booth screen would show a guest
/// their full private directory instead of a file name. Backslashes count too —
/// an imported song lands under a native Windows temp dir on desktop builds.
final RegExp _separator = RegExp(r'[\\/]');

String displayName(String path) {
  final match = _separator.allMatches(path).lastOrNull;
  return match == null ? path : path.substring(match.start + 1);
}
