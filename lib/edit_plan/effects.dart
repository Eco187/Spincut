/// Effect categories a clip can carry.
///
/// Speed is not a second axis to stack against motion: it *is* motion, the
/// rate each pass plays at. Keeping them as separate categories would let a
/// clip hold a forward-only sequence and a "hero" ramp at once, with no rule
/// for which wins. So one category holds one option, and an option carries a
/// whole sequence — `1:2:1` and slow→fast→slow are both single picks.
enum EffectCategory { motion }

/// One pass over part of the trimmed range: which way it runs and how fast.
///
/// A pass covers a slice of the selection rather than always the whole thing,
/// because a speed ramp that replays the entire clip at each rate is not a ramp —
/// it is the same footage repeated. `slow→fast` means "the first half slowly, the
/// second half quickly", so the slices have to tile the selection exactly once.
class EffectPass {
  const EffectPass({
    this.reverse = false,
    this.speedFactor = 1.0,
    this.sliceStart = 0.0,
    this.sliceEnd = 1.0,
  });

  /// Constants so the catalogue can build sequences without repeating defaults.
  static const EffectPass forward = EffectPass();
  static const EffectPass back = EffectPass(reverse: true);

  final bool reverse;

  /// Output duration divisor for this pass. Slowing down lengthens it.
  final double speedFactor;

  /// Fraction of the trimmed selection this pass begins at, inclusive.
  final double sliceStart;

  /// Fraction of the trimmed selection this pass ends at, exclusive.
  final double sliceEnd;

  String get directionLabel => reverse ? 'R' : 'F';

  /// The shorthand a user writes: `F`, `R`, `S`, `N`, `X`.
  static String shortLabel(double speedFactor) {
    if (speedFactor < 1.0) return 'S';
    if (speedFactor > 1.0) return 'X';
    return 'N';
  }

  @override
  bool operator ==(Object other) =>
      other is EffectPass &&
      other.reverse == reverse &&
      other.speedFactor == speedFactor &&
      other.sliceStart == sliceStart &&
      other.sliceEnd == sliceEnd;

  @override
  int get hashCode => Object.hash(reverse, speedFactor, sliceStart, sliceEnd);

  Map<String, dynamic> toJson() => {
    'reverse': reverse,
    'speedFactor': speedFactor,
    'sliceStart': sliceStart,
    'sliceEnd': sliceEnd,
  };

  factory EffectPass.fromJson(Map<String, dynamic> json) => EffectPass(
    reverse: json['reverse'] as bool? ?? false,
    speedFactor: _positive(json['speedFactor'], 1.0),
    sliceStart: _fraction(json['sliceStart'], 0.0),
    sliceEnd: _fraction(json['sliceEnd'], 1.0),
  );

  static double _positive(Object? value, double fallback) {
    final parsed = (value as num?)?.toDouble();
    return parsed != null && parsed.isFinite && parsed > 0 ? parsed : fallback;
  }

  static double _fraction(Object? value, double fallback) {
    final parsed = (value as num?)?.toDouble();
    return parsed != null && parsed.isFinite
        ? parsed.clamp(0.0, 1.0).toDouble()
        : fallback;
  }

  @override
  String toString() => '$directionLabel@$speedFactor[$sliceStart..$sliceEnd]';
}

/// One selectable entry in an effect catalogue.
///
/// Effects are described by data instead of hardcoded switch statements so a
/// future server feed can ship the catalogue without a client release; only the
/// `id`s that the renderer knows how to build are accepted.
class EffectOption {
  const EffectOption({
    required this.id,
    required this.label,
    required this.category,
    required this.passes,
  });

  final String id;
  final String label;
  final EffectCategory category;

  /// The selection played back in order. Never empty in the built-in catalogue.
  final List<EffectPass> passes;

  /// Shorthand for the sequence: `F R` for a boomerang, `F·S F·X F·S` once the
  /// passes differ in rate. Direction alone would make "Hero" look identical to
  /// three forwards, so speed letters appear only where they mean something.
  String get pattern {
    final varied = passes.any((p) => p.speedFactor != 1.0);
    return passes
        .map(
          (p) =>
              p.directionLabel +
              (varied ? EffectPass.shortLabel(p.speedFactor) : ''),
        )
        .join(' ');
  }

  /// Times the selection appears in the output, before speed.
  int get passCount => passes.length;

  /// How many legs play backwards. The renderer reverses each one in bounded
  /// windows, so this only counts the legs that need extra processes.
  int get reverseLegs => passes.where((p) => p.reverse).length;

  bool get isMotion => category == EffectCategory.motion;

  @override
  bool operator ==(Object other) =>
      other is EffectOption &&
      other.id == id &&
      other.category == category &&
      _samePasses(other.passes, passes);

  @override
  int get hashCode => Object.hash(id, category, Object.hashAll(passes));

  static bool _samePasses(List<EffectPass> a, List<EffectPass> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

const kForward = EffectOption(
  id: 'forward',
  label: 'Forward',
  category: EffectCategory.motion,
  passes: [EffectPass.forward],
);

const kReverse = EffectOption(
  id: 'reverse',
  label: 'Reverse',
  category: EffectCategory.motion,
  passes: [EffectPass.back],
);

const kBoomerang = EffectOption(
  id: 'boomerang',
  label: 'Boomerang',
  category: EffectCategory.motion,
  passes: [EffectPass.forward, EffectPass.back],
);

/// Boomerang twice — the "1:2:1" spin: out, back, out, back.
const kTriple = EffectOption(
  id: 'triple',
  label: 'Triple',
  category: EffectCategory.motion,
  passes: [
    EffectPass.forward,
    EffectPass.back,
    EffectPass.forward,
    EffectPass.back,
  ],
);

/// Forward, then a reversed pass, then forward again.
const kHalfBack = EffectOption(
  id: 'half-back',
  label: 'Half Back',
  category: EffectCategory.motion,
  passes: [EffectPass.forward, EffectPass.back, EffectPass.forward],
);

/// Slow → fast → slow across three passes: the classic "hero mode" ramp.
///
/// The selection is split 30 / 40 / 30 rather than evenly, so the fast middle
/// carries the bulk of the action and both slowed ends hold the emphasis beats.
const kHero = EffectOption(
  id: 'hero',
  label: 'Hero',
  category: EffectCategory.motion,
  passes: [
    EffectPass(speedFactor: 0.6, sliceEnd: 0.3),
    EffectPass(speedFactor: 1.5, sliceStart: 0.3, sliceEnd: 0.7),
    EffectPass(speedFactor: 0.6, sliceStart: 0.7),
  ],
);

/// Half the clip slowed, the other half sped up.
const kSlowFast = EffectOption(
  id: 'slow-fast',
  label: 'Slow-Fast',
  category: EffectCategory.motion,
  passes: [
    EffectPass(speedFactor: 0.6, sliceEnd: 0.5),
    EffectPass(speedFactor: 1.5, sliceStart: 0.5),
  ],
);

const kSlowMotion = EffectOption(
  id: 'slow',
  label: 'Slow-mo',
  category: EffectCategory.motion,
  passes: [EffectPass(speedFactor: 0.6)],
);

const kFastMotion = EffectOption(
  id: 'fast',
  label: 'Speed up',
  category: EffectCategory.motion,
  passes: [EffectPass(speedFactor: 1.5)],
);

/// A boomerang whose return leg runs in slow motion.
const kBoomerangSlow = EffectOption(
  id: 'boomerang-slow',
  label: 'Boomerang Slow',
  category: EffectCategory.motion,
  passes: [EffectPass.forward, EffectPass(reverse: true, speedFactor: 0.6)],
);

/// The built-in catalogue. Kept as data so it can be replaced wholesale by a
/// remote feed later.
const kDefaultEffectCatalog = <EffectOption>[
  kBoomerang,
  kForward,
  kReverse,
  kTriple,
  kHalfBack,
  kHero,
  kSlowFast,
  kBoomerangSlow,
  kSlowMotion,
  kFastMotion,
];

/// A named motion sequence an event can save and offer to every guest.
class MotionTemplate {
  const MotionTemplate({
    required this.id,
    required this.name,
    required this.option,
  });

  final String id;
  final String name;
  final EffectOption option;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'option': {
      'id': option.id,
      'label': option.label,
      'passes': option.passes.map((pass) => pass.toJson()).toList(),
    },
  };

  factory MotionTemplate.fromJson(Map<String, dynamic> json) {
    final optionJson = json['option'];
    final selection = EffectSelection.fromJson({
      EffectCategory.motion.name: optionJson is Map<String, dynamic>
          ? optionJson
          : json,
    });
    final fallbackId = json['id'] as String? ?? 'saved-motion';
    final name = (json['name'] as String?)?.trim();
    return MotionTemplate(
      id: fallbackId.isEmpty ? 'saved-motion' : fallbackId,
      name: name == null || name.isEmpty ? 'Saved motion' : name,
      option: selection[EffectCategory.motion] ?? kBoomerang,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MotionTemplate &&
      other.id == id &&
      other.name == name &&
      other.option == option;

  @override
  int get hashCode => Object.hash(id, name, option);
}

/// The chosen effect. Empty means "the renderer's default motion".
class EffectSelection {
  const EffectSelection([
    this._byCategory = const <EffectCategory, EffectOption>{},
  ]);

  final Map<EffectCategory, EffectOption> _byCategory;

  static const EffectSelection none = EffectSelection(
    <EffectCategory, EffectOption>{},
  );

  factory EffectSelection.of(Iterable<EffectOption> options) {
    final map = <EffectCategory, EffectOption>{};
    for (final option in options) {
      map[option.category] = option;
    }
    return EffectSelection(map);
  }

  EffectOption? operator [](EffectCategory category) => _byCategory[category];

  /// The raw picks, for building an updated selection without losing entries.
  Map<EffectCategory, EffectOption> get byCategory =>
      Map.unmodifiable(_byCategory);

  /// The chosen sequence, or a plain boomerang when nothing was picked.
  List<EffectPass> get passes =>
      (_byCategory[EffectCategory.motion] ?? kBoomerang).passes;

  int get passCount => passes.length;

  int get reverseLegs => passes.where((p) => p.reverse).length;

  /// True when every pass plays forwards at 1x, so the renderer can skip the
  /// split/concat graph entirely.
  bool get isPlainForward =>
      passCount == 1 &&
      !passes.first.reverse &&
      passes.first.speedFactor == 1.0;

  /// The average rate across passes. Only meaningful for validation and rough
  /// display; per-pass factors are what the renderer actually applies.
  double get speedFactor {
    var total = 0.0;
    for (final pass in passes) {
      total += pass.speedFactor;
    }
    return total / passCount;
  }

  List<EffectOption> get chosen => _byCategory.values.toList(growable: false);

  bool get isEmpty => _byCategory.isEmpty;

  Map<String, dynamic> toJson() => {
    for (final entry in _byCategory.entries)
      entry.key.name: {
        'id': entry.value.id,
        'label': entry.value.label,
        'passes': entry.value.passes.map((p) => p.toJson()).toList(),
      },
  };

  factory EffectSelection.fromJson(Map<String, dynamic>? json) {
    final selection = <EffectCategory, EffectOption>{};
    for (final entry in (json ?? const {}).entries) {
      final matchingCategories = EffectCategory.values.where(
        (value) => value.name == entry.key,
      );
      final category = matchingCategories.isEmpty
          ? null
          : matchingCategories.first;
      if (category == null || entry.value is! Map) continue;
      final value = Map<String, dynamic>.from(entry.value as Map);
      final passes = value['passes'];
      final parsedPasses = passes is List
          ? passes
                .whereType<Map>()
                .map((p) => EffectPass.fromJson(Map<String, dynamic>.from(p)))
                .toList(growable: false)
          : const <EffectPass>[];
      if (parsedPasses.isEmpty) continue;
      final id = value['id'] as String? ?? 'saved';
      final builtInMatches = kDefaultEffectCatalog.where((o) => o.id == id);
      final builtIn = builtInMatches.isEmpty ? null : builtInMatches.first;
      selection[category] =
          builtIn ??
          EffectOption(
            id: id,
            label: value['label'] as String? ?? 'Saved motion',
            category: category,
            passes: parsedPasses,
          );
    }
    return EffectSelection(selection);
  }

  @override
  bool operator ==(Object other) =>
      other is EffectSelection &&
      other._byCategory.length == _byCategory.length &&
      other._byCategory.entries.every(
        (e) => _byCategory[e.key]?.id == e.value.id,
      );

  @override
  int get hashCode => Object.hashAllUnordered(
    _byCategory.entries.map((e) => Object.hash(e.key, e.value.id)),
  );
}
