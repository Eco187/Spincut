import 'dart:ui' show Color;

/// A decorative border drawn around the finished frame.
///
/// The renderer pads the video with [color] and draws a hairline at the inner
/// edge, so the frame is part of the encoded pixels rather than an overlay —
/// it survives WhatsApp delivery untouched.
class FrameStyle {
  const FrameStyle({
    required this.id,
    required this.label,
    required this.colorHex,
    this.thicknessRatio = 0.045,
    this.outline = true,
  });

  final String id;
  final String label;

  /// `#RRGGBB`, shown in the picker and converted to FFmpeg's `0xRRGGBB` at
  /// render time.
  final String colorHex;

  /// Border width as a fraction of the shorter output edge.
  final double thicknessRatio;

  /// Whether a contrasting hairline separates the frame from the footage.
  final bool outline;

  static const FrameStyle none = FrameStyle(
    id: 'none',
    label: 'None',
    colorHex: '#000000',
  );

  /// The shipped catalogue. Data, like the effect list, so a remote feed can
  /// replace it without a client release.
  static const List<FrameStyle> presets = [
    none,
    FrameStyle(id: 'white', label: 'White', colorHex: '#FFFFFF'),
    FrameStyle(id: 'black', label: 'Black', colorHex: '#141414'),
    FrameStyle(id: 'gold', label: 'Gold', colorHex: '#D9A441'),
    FrameStyle(id: 'neon', label: 'Neon', colorHex: '#B8F36B'),
    FrameStyle(id: 'rose', label: 'Rose', colorHex: '#E25C78'),
  ];

  bool get isNone => id == 'none';

  int get rgbInt {
    final value = int.tryParse(colorHex.replaceFirst('#', ''), radix: 16);
    if (value == null) throw FormatException('Bad frame colour: $colorHex');
    return value;
  }

  Color get color => Color(0xFF000000 | rgbInt);

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'colorHex': colorHex,
    'thicknessRatio': thicknessRatio,
    'outline': outline,
  };

  static FrameStyle fromJson(Map<String, dynamic>? json) {
    if (json == null) return none;
    final id = json['id'] as String? ?? 'none';
    final matches = presets.where((style) => style.id == id);
    final preset = matches.isEmpty ? null : matches.first;
    if (preset != null) return preset;
    return FrameStyle(
      id: id,
      label: json['label'] as String? ?? 'Saved frame',
      colorHex: json['colorHex'] as String? ?? '#000000',
      thicknessRatio: (json['thicknessRatio'] as num?)?.toDouble() ?? 0.045,
      outline: json['outline'] as bool? ?? true,
    );
  }

  /// Luminance on a 0..1 scale, used to pick a legible hairline for the frame.
  double get luminance {
    final rgb = rgbInt;
    return (0.2126 * ((rgb >> 16) & 0xFF) +
            0.7152 * ((rgb >> 8) & 0xFF) +
            0.0722 * (rgb & 0xFF)) /
        255;
  }

  @override
  bool operator ==(Object other) =>
      other is FrameStyle &&
      other.id == id &&
      other.colorHex == colorHex &&
      other.thicknessRatio == thicknessRatio &&
      other.outline == outline;

  @override
  int get hashCode => Object.hash(id, colorHex, thicknessRatio, outline);
}

/// Where an [OverlayStyle] sits when no manual offset is being used.
///
/// An anchor rather than raw numbers because a booth operator picks "logo top
/// right" in seconds, and because the renderer and the preview then share one
/// definition of that corner instead of each inventing their own.
enum OverlayAnchor {
  topLeft,
  topCenter,
  topRight,
  centerLeft,
  center,
  centerRight,
  bottomLeft,
  bottomCenter,
  bottomRight;

  static OverlayAnchor fromName(String? name) => OverlayAnchor.values
      .firstWhere((anchor) => anchor.name == name, orElse: () => topLeft);

  /// Short label for a chip, e.g. `TOP-RIGHT`, `MIDDLE`.
  String get label => switch (this) {
    topLeft => 'TOP-LEFT',
    topCenter => 'TOP',
    topRight => 'TOP-RIGHT',
    centerLeft => 'LEFT',
    center => 'MIDDLE',
    centerRight => 'RIGHT',
    bottomLeft => 'BTM-LEFT',
    bottomCenter => 'BOTTOM',
    bottomRight => 'BTM-RIGHT',
  };
}

/// A still image laid over the finished spin — a logo, event mark or decoration.
///
/// This is what "frame" usually means on a photo-booth app: every clip recorded
/// under an event carries the same branding without anyone re-picking it. Unlike
/// [FrameStyle], which paints a solid border into the pixels around the footage,
/// this composites a picture on top of it. The two are independent layers.
///
/// Position is an anchor plus an offset *inside the space the image does not
/// occupy*, so both fractions stay 0..1 at every output size and cannot push the
/// overlay off-canvas: x 0 with [OverlayAnchor.topRight] is flush to the right
/// edge, x 1 is flush to the left.
class OverlayStyle {
  const OverlayStyle({
    required this.sourcePath,
    this.anchor = OverlayAnchor.topRight,
    this.xOffset = 0.04,
    this.yOffset = 0.04,
    this.widthScale = 0.22,
    this.opacity = 1.0,
    this.aspect = _fallbackAspect,
  });

  /// Absolute path inside app-private storage, the same way a song is imported —
  /// so moving the original in Downloads cannot break the rest of the night.
  final String sourcePath;

  final OverlayAnchor anchor;

  /// Horizontal inset within the free space, 0..1.
  final double xOffset;

  /// Vertical inset within the free space, 0..1.
  final double yOffset;

  /// Width as a fraction of the output width. Height follows [aspect], so a
  /// logo is never squashed.
  final double widthScale;

  /// 0..1; lets a watermark sit behind the action instead of blocking it.
  final double opacity;

  /// Natural width divided by height, read from the file when it is picked.
  ///
  /// Carried as data rather than looked up at render time so a plan stays
  /// comparable, serialisable and reproducible — and so the encoder cannot end
  /// up placing the box with a different shape than the preview drew.
  final double aspect;

  /// Square until the file has actually been measured.
  static const double _fallbackAspect = 1.0;

  /// The default overlay: no image at all.
  static const OverlayStyle none = OverlayStyle(sourcePath: '');

  bool get isNone => sourcePath.isEmpty;

  /// Pixels per edge of the box the image can move inside, and the size the
  /// image itself is drawn at. All frame maths reduces to these four numbers so
  /// the encoder and the on-screen preview agree exactly.
  ({int boxW, int boxH, int imgW, int imgH}) geometry(int outW, int outH) {
    final imgW = (outW * widthScale).round().clamp(0, outW).toInt();
    // Even dimensions keep every later crop and pad on a whole-pixel boundary.
    final imgH = imgW == 0 ? 0 : ((imgW / aspect).round() & ~1);
    return (boxW: outW - imgW, boxH: outH - imgH, imgW: imgW, imgH: imgH);
  }

  /// Top-left pixel of the drawn image for the given output size.
  ({int x, int y}) position(int outW, int outH) {
    final g = geometry(outW, outH);
    final horizontal = switch (anchor) {
      OverlayAnchor.topLeft ||
      OverlayAnchor.centerLeft ||
      OverlayAnchor.bottomLeft => (g.boxW * xOffset).round(),
      // The middle column uses no inset: the image is centred, and a slider
      // that only moved it sideways would fight the anchor.
      OverlayAnchor.topCenter ||
      OverlayAnchor.center ||
      OverlayAnchor.bottomCenter => (g.boxW / 2).round(),
      OverlayAnchor.topRight ||
      OverlayAnchor.centerRight ||
      OverlayAnchor.bottomRight => (g.boxW * (1 - xOffset)).round(),
    };
    final vertical = switch (anchor) {
      OverlayAnchor.topLeft ||
      OverlayAnchor.topCenter ||
      OverlayAnchor.topRight => (g.boxH * yOffset).round(),
      OverlayAnchor.centerLeft ||
      OverlayAnchor.center ||
      OverlayAnchor.centerRight => (g.boxH / 2).round(),
      OverlayAnchor.bottomLeft ||
      OverlayAnchor.bottomCenter ||
      OverlayAnchor.bottomRight => (g.boxH * (1 - yOffset)).round(),
    };
    return (x: horizontal, y: vertical);
  }

  OverlayStyle moveTo(int x, int y, int outW, int outH) {
    final g = geometry(outW, outH);
    final boxW = (outW - g.imgW).clamp(0, outW);
    final boxH = (outH - g.imgH).clamp(0, outH);
    final left = x.clamp(0, boxW);
    final top = y.clamp(0, boxH);
    final fx = boxW == 0 ? 0.5 : left / boxW;
    final fy = boxH == 0 ? 0.5 : top / boxH;
    final anchor = switch ((fx < 1 / 3, fx > 2 / 3, fy < 1 / 3, fy > 2 / 3)) {
      (true, false, true, false) => OverlayAnchor.topLeft,
      (false, false, true, false) => OverlayAnchor.topCenter,
      (false, true, true, false) => OverlayAnchor.topRight,
      (true, false, false, false) => OverlayAnchor.centerLeft,
      (false, false, false, false) => OverlayAnchor.center,
      (false, true, false, false) => OverlayAnchor.centerRight,
      (true, false, false, true) => OverlayAnchor.bottomLeft,
      (false, false, false, true) => OverlayAnchor.bottomCenter,
      (false, true, false, true) => OverlayAnchor.bottomRight,
      _ => OverlayAnchor.center,
    };
    final horizontal = switch (anchor) {
      OverlayAnchor.topLeft ||
      OverlayAnchor.centerLeft ||
      OverlayAnchor.bottomLeft => fx,
      OverlayAnchor.topCenter ||
      OverlayAnchor.center ||
      OverlayAnchor.bottomCenter => 0.5,
      OverlayAnchor.topRight ||
      OverlayAnchor.centerRight ||
      OverlayAnchor.bottomRight => 1 - fx,
    };
    final vertical = switch (anchor) {
      OverlayAnchor.topLeft ||
      OverlayAnchor.topCenter ||
      OverlayAnchor.topRight => fy,
      OverlayAnchor.centerLeft ||
      OverlayAnchor.center ||
      OverlayAnchor.centerRight => 0.5,
      OverlayAnchor.bottomLeft ||
      OverlayAnchor.bottomCenter ||
      OverlayAnchor.bottomRight => 1 - fy,
    };
    return copyWith(
      anchor: anchor,
      xOffset: horizontal.clamp(0.0, 1.0).toDouble(),
      yOffset: vertical.clamp(0.0, 1.0).toDouble(),
    );
  }

  OverlayStyle copyWith({
    String? sourcePath,
    OverlayAnchor? anchor,
    double? xOffset,
    double? yOffset,
    double? widthScale,
    double? opacity,
    double? aspect,
  }) => OverlayStyle(
    sourcePath: sourcePath ?? this.sourcePath,
    anchor: anchor ?? this.anchor,
    xOffset: xOffset ?? this.xOffset,
    yOffset: yOffset ?? this.yOffset,
    widthScale: widthScale ?? this.widthScale,
    opacity: opacity ?? this.opacity,
    aspect: aspect ?? this.aspect,
  );

  Map<String, dynamic> toJson() => {
    'sourcePath': sourcePath,
    'anchor': anchor.name,
    'xOffset': xOffset,
    'yOffset': yOffset,
    'widthScale': widthScale,
    'opacity': opacity,
    'aspect': aspect,
  };

  /// Absent or malformed JSON reads as no overlay rather than throwing: a stale
  /// record must not stop the booth from opening.
  static OverlayStyle fromJson(Map<String, dynamic>? json) {
    final path = json?['sourcePath'] as String? ?? '';
    if (path.isEmpty) return none;
    return OverlayStyle(
      sourcePath: path,
      anchor: OverlayAnchor.fromName(json?['anchor'] as String?),
      xOffset: _unit(json?['xOffset'], 0.04),
      yOffset: _unit(json?['yOffset'], 0.04),
      widthScale: _unit(json?['widthScale'], 0.22),
      opacity: _unit(json?['opacity'], 1.0),
      aspect: (json?['aspect'] as num?)?.toDouble() ?? _fallbackAspect,
    );
  }

  static double _unit(Object? value, double fallback) {
    final parsed = (value as num?)?.toDouble();
    if (parsed == null || !parsed.isFinite) return fallback;
    return parsed.clamp(0.0, 1.0).toDouble();
  }

  @override
  bool operator ==(Object other) =>
      other is OverlayStyle &&
      other.sourcePath == sourcePath &&
      other.anchor == anchor &&
      other.xOffset == xOffset &&
      other.yOffset == yOffset &&
      other.widthScale == widthScale &&
      other.opacity == opacity &&
      other.aspect == aspect;

  @override
  int get hashCode => Object.hash(
    sourcePath,
    anchor,
    xOffset,
    yOffset,
    widthScale,
    opacity,
    aspect,
  );
}

/// A reusable event-level music edit. The active edit is copied into every new
/// clip, while earlier clips keep the setup they were recorded with.
class MusicTrimPreset {
  const MusicTrimPreset({
    required this.id,
    required this.label,
    required this.startMs,
    required this.endMs,
    this.volume = 1.0,
    this.loop = true,
    this.fadeInMs = 0,
    this.fadeOutMs = 0,
  });

  final String id;
  final String label;
  final int startMs;
  final int endMs;
  final double volume;
  final bool loop;
  final int fadeInMs;
  final int fadeOutMs;

  MusicTrimPreset copyWith({
    String? label,
    int? startMs,
    int? endMs,
    double? volume,
    bool? loop,
    int? fadeInMs,
    int? fadeOutMs,
  }) => MusicTrimPreset(
    id: id,
    label: label ?? this.label,
    startMs: startMs ?? this.startMs,
    endMs: endMs ?? this.endMs,
    volume: volume ?? this.volume,
    loop: loop ?? this.loop,
    fadeInMs: fadeInMs ?? this.fadeInMs,
    fadeOutMs: fadeOutMs ?? this.fadeOutMs,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'startMs': startMs,
    'endMs': endMs,
    'volume': volume,
    'loop': loop,
    'fadeInMs': fadeInMs,
    'fadeOutMs': fadeOutMs,
  };

  factory MusicTrimPreset.fromJson(Map<String, dynamic> json) =>
      MusicTrimPreset(
        id: json['id'] as String? ?? '',
        label: json['label'] as String? ?? 'Trim',
        startMs: (json['startMs'] as num?)?.toInt() ?? 0,
        endMs: (json['endMs'] as num?)?.toInt() ?? 15000,
        volume: (json['volume'] as num?)?.toDouble() ?? 1.0,
        loop: json['loop'] as bool? ?? true,
        fadeInMs: (json['fadeInMs'] as num?)?.toInt() ?? 0,
        fadeOutMs: (json['fadeOutMs'] as num?)?.toInt() ?? 0,
      );

  @override
  bool operator ==(Object other) =>
      other is MusicTrimPreset &&
      other.id == id &&
      other.label == label &&
      other.startMs == startMs &&
      other.endMs == endMs &&
      other.volume == volume &&
      other.loop == loop &&
      other.fadeInMs == fadeInMs &&
      other.fadeOutMs == fadeOutMs;

  @override
  int get hashCode =>
      Object.hash(id, label, startMs, endMs, volume, loop, fadeInMs, fadeOutMs);
}

/// Music placed under the spin.
///
/// Times are milliseconds inside the music file itself: [trimStartMs] skips the
/// intro, [trimEndMs] selects where the section ends. With [loop] the selection
/// repeats until the video runs out; without it the remaining time is silent.
class AudioTrack {
  const AudioTrack({
    required this.sourcePath,
    required this.trimStartMs,
    required this.trimEndMs,
    this.volume = 1.0,
    this.loop = true,
    this.fadeInMs = 0,
    this.fadeOutMs = 0,
    this.credit = '',
    this.license = '',
    this.sourceUrl = '',
    this.sourceLabel = '',
  });

  final String sourcePath;
  final int trimStartMs;
  final int trimEndMs;
  final double volume;
  final bool loop;
  final int fadeInMs;
  final int fadeOutMs;
  final String credit;
  final String license;
  final String sourceUrl;
  final String sourceLabel;

  int get selectionDurationMs => trimEndMs - trimStartMs;

  AudioTrack copyWith({
    String? sourcePath,
    int? trimStartMs,
    int? trimEndMs,
    double? volume,
    bool? loop,
    int? fadeInMs,
    int? fadeOutMs,
    String? credit,
    String? license,
    String? sourceUrl,
    String? sourceLabel,
  }) {
    return AudioTrack(
      sourcePath: sourcePath ?? this.sourcePath,
      trimStartMs: trimStartMs ?? this.trimStartMs,
      trimEndMs: trimEndMs ?? this.trimEndMs,
      volume: volume ?? this.volume,
      loop: loop ?? this.loop,
      fadeInMs: fadeInMs ?? this.fadeInMs,
      fadeOutMs: fadeOutMs ?? this.fadeOutMs,
      credit: credit ?? this.credit,
      license: license ?? this.license,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      sourceLabel: sourceLabel ?? this.sourceLabel,
    );
  }

  Map<String, dynamic> toJson() => {
    'sourcePath': sourcePath,
    'trimStartMs': trimStartMs,
    'trimEndMs': trimEndMs,
    'volume': volume,
    'loop': loop,
    'fadeInMs': fadeInMs,
    'fadeOutMs': fadeOutMs,
    'credit': credit,
    'license': license,
    'sourceUrl': sourceUrl,
    'sourceLabel': sourceLabel,
  };

  factory AudioTrack.fromJson(Map<String, dynamic> json) => AudioTrack(
    sourcePath: json['sourcePath'] as String? ?? '',
    trimStartMs: (json['trimStartMs'] as num?)?.toInt() ?? 0,
    trimEndMs: (json['trimEndMs'] as num?)?.toInt() ?? 15000,
    volume: (json['volume'] as num?)?.toDouble() ?? 1.0,
    loop: json['loop'] as bool? ?? true,
    fadeInMs: (json['fadeInMs'] as num?)?.toInt() ?? 0,
    fadeOutMs: (json['fadeOutMs'] as num?)?.toInt() ?? 0,
    credit: json['credit'] as String? ?? '',
    license: json['license'] as String? ?? '',
    sourceUrl: json['sourceUrl'] as String? ?? '',
    sourceLabel: json['sourceLabel'] as String? ?? '',
  );

  @override
  bool operator ==(Object other) =>
      other is AudioTrack &&
      other.sourcePath == sourcePath &&
      other.trimStartMs == trimStartMs &&
      other.trimEndMs == trimEndMs &&
      other.volume == volume &&
      other.loop == loop &&
      other.fadeInMs == fadeInMs &&
      other.fadeOutMs == fadeOutMs &&
      other.credit == credit &&
      other.license == license &&
      other.sourceUrl == sourceUrl &&
      other.sourceLabel == sourceLabel;

  @override
  int get hashCode => Object.hash(
    sourcePath,
    trimStartMs,
    trimEndMs,
    volume,
    loop,
    fadeInMs,
    fadeOutMs,
    credit,
    license,
    sourceUrl,
    sourceLabel,
  );
}
