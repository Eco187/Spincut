import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../edit_plan/edit_plan.dart';
import '../storage/clip_storage.dart';

/// What SpinCut can prove after a delivery attempt. Opening WhatsApp or a
/// chooser is a handoff, not confirmation that the guest received the video.
enum DeliveryResult { whatsAppOpened, chooserOpened, savedOnly, failed }

class DeliveryRecord {
  const DeliveryRecord({required this.result, required this.at});

  final DeliveryResult result;
  final DateTime at;

  Map<String, dynamic> toJson() => {
    'result': result.name,
    'at': at.toIso8601String(),
  };

  factory DeliveryRecord.fromJson(Map<String, dynamic> json) => DeliveryRecord(
    result: DeliveryResult.values.firstWhere(
      (result) => result.name == json['result'],
      orElse: () => DeliveryResult.failed,
    ),
    at: DateTime.tryParse(json['at'] as String? ?? '') ?? DateTime.now(),
  );

  @override
  bool operator ==(Object other) =>
      other is DeliveryRecord && other.result == result && other.at == at;

  @override
  int get hashCode => Object.hash(result, at);
}

/// One guest recording: who it belongs to and which clips came from it.
///
/// The 360-booth flow needs a way to attach a finished spin to the person in
/// front of the camera. A session is that link — a phone number collected
/// before recording, plus every clip and render produced under it.
class SpinSession {
  const SpinSession({
    required this.id,
    required this.createdAt,
    this.phone = '',
    this.name = '',
    this.effectLabel = '',
    this.clipPaths = const [],
    this.renderPaths = const [],
    this.renderPlans = const {},
    this.deliveries = const {},
  });

  final String id;
  final DateTime createdAt;

  /// Digits only, as typed or as read from the SIM.
  final String phone;
  final String name;

  /// Human-readable motion effect picked for this session, e.g. "Hero (F·S F·X F·S)".
  final String effectLabel;

  /// Source recordings captured under this session.
  final List<String> clipPaths;

  /// Finished spins rendered from [clipPaths].
  final List<String> renderPaths;

  /// Exact edit used for each finished file, keyed by its render path.
  final Map<String, EditPlan> renderPlans;

  /// Latest proven handoff outcome for each finished file.
  final Map<String, DeliveryRecord> deliveries;

  EditPlan? planForRender(String renderPath) => renderPlans[renderPath];

  DeliveryRecord? deliveryForRender(String renderPath) =>
      deliveries[renderPath];

  SpinSession copyWith({
    String? phone,
    String? name,
    String? effectLabel,
    List<String>? clipPaths,
    List<String>? renderPaths,
    Map<String, EditPlan>? renderPlans,
    Map<String, DeliveryRecord>? deliveries,
  }) => SpinSession(
    id: id,
    createdAt: createdAt,
    phone: phone ?? this.phone,
    name: name ?? this.name,
    effectLabel: effectLabel ?? this.effectLabel,
    clipPaths: clipPaths ?? this.clipPaths,
    renderPaths: renderPaths ?? this.renderPaths,
    renderPlans: renderPlans ?? this.renderPlans,
    deliveries: deliveries ?? this.deliveries,
  );

  /// Shortest label that still identifies the guest.
  String get displayLabel =>
      name.isNotEmpty ? name : (phone.isNotEmpty ? phone : 'Session');

  bool get hasPhone => phone.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'createdAt': createdAt.toIso8601String(),
    'phone': phone,
    'name': name,
    'effectLabel': effectLabel,
    'clipPaths': List<String>.from(clipPaths),
    'renderPaths': List<String>.from(renderPaths),
    'renderPlans': {
      for (final entry in renderPlans.entries) entry.key: entry.value.toJson(),
    },
    'deliveries': {
      for (final entry in deliveries.entries) entry.key: entry.value.toJson(),
    },
  };

  factory SpinSession.fromJson(Map<String, dynamic> json) {
    final plans = <String, EditPlan>{};
    final deliveries = <String, DeliveryRecord>{};
    final rawPlans = json['renderPlans'];
    if (rawPlans is Map) {
      for (final entry in rawPlans.entries) {
        if (entry.value is! Map) continue;
        try {
          plans['${entry.key}'] = EditPlan.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        } on Object {
          // One damaged plan must not hide otherwise valid sessions.
        }
      }
    }
    final rawDeliveries = json['deliveries'];
    if (rawDeliveries is Map) {
      for (final entry in rawDeliveries.entries) {
        if (entry.value is! Map) continue;
        deliveries['${entry.key}'] = DeliveryRecord.fromJson(
          Map<String, dynamic>.from(entry.value as Map),
        );
      }
    }
    return SpinSession(
      id:
          json['id'] as String? ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      phone: json['phone'] as String? ?? '',
      name: json['name'] as String? ?? '',
      effectLabel: json['effectLabel'] as String? ?? '',
      clipPaths: _strings(json['clipPaths']),
      renderPaths: _strings(json['renderPaths']),
      renderPlans: plans,
      deliveries: deliveries,
    );
  }

  static List<String> _strings(Object? value) =>
      value is List ? value.map((e) => '$e').toList(growable: false) : const [];

  @override
  bool operator ==(Object other) =>
      other is SpinSession &&
      other.id == id &&
      other.phone == phone &&
      other.name == name &&
      other.effectLabel == effectLabel &&
      other.createdAt == createdAt &&
      listEquals(other.clipPaths, clipPaths) &&
      listEquals(other.renderPaths, renderPaths) &&
      _plansEqual(other.renderPlans, renderPlans) &&
      _deliveriesEqual(other.deliveries, deliveries);

  static bool _plansEqual(Map<String, EditPlan> a, Map<String, EditPlan> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      final other = b[entry.key];
      if (other == null ||
          jsonEncode(other.toJson()) != jsonEncode(entry.value.toJson())) {
        return false;
      }
    }
    return true;
  }

  static bool _deliveriesEqual(
    Map<String, DeliveryRecord> a,
    Map<String, DeliveryRecord> b,
  ) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    id,
    createdAt,
    phone,
    name,
    effectLabel,
    Object.hashAll(clipPaths),
    Object.hashAll(renderPaths),
    Object.hashAllUnordered(
      renderPlans.entries.map(
        (e) => Object.hash(e.key, jsonEncode(e.value.toJson())),
      ),
    ),
    Object.hashAllUnordered(
      deliveries.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );
}

/// Sessions live in one JSON file next to the media they point at.
///
/// Deliberately simple: a booth demo needs durability across restarts, not a
/// database. Writes are serialised through [_writing] so two saves cannot
/// interleave and leave a truncated file behind.
class SessionStore extends ChangeNotifier {
  SessionStore();

  static const _fileName = 'spincut_sessions.json';

  final List<SpinSession> _sessions = [];
  String? _activeId;
  bool _writing = false;
  bool _loaded = false;

  List<SpinSession> get sessions => List.unmodifiable(_sessions);

  /// Newest first — the booth operator always wants the guest just recorded.
  List<SpinSession> get recentFirst {
    final sorted = [..._sessions]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return sorted;
  }

  int get renderCount =>
      _sessions.fold(0, (count, session) => count + session.renderPaths.length);

  int get deliveryCount =>
      _sessions.fold(0, (count, session) => count + session.deliveries.length);

  SpinSession? get active {
    final id = _activeId;
    if (id == null) return null;
    return _byId(id);
  }

  SpinSession? _byId(String id) {
    for (final session in _sessions) {
      if (session.id == id) return session;
    }
    return null;
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final path = await ClipStorage.rootPath();
    // Nothing to read on a target that has no app-private storage (tests,
    // desktop), so this stays quiet instead of logging a fake failure.
    if (path == null) return;
    try {
      final file = File(_join(path, _fileName));
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return;
      _sessions
        ..clear()
        ..addAll(
          decoded.whereType<Map<String, dynamic>>().map(SpinSession.fromJson),
        );
      _activeId = _sessions.isEmpty ? null : _sessions.first.id;
      notifyListeners();
    } on Object catch (error) {
      // A corrupt log must not stop the app from recording.
      debugPrint('SpinCut: session load failed: $error');
    }
  }

  /// Starts a new session and makes it the one clips are filed under.
  SpinSession start({String phone = '', String name = ''}) {
    final session = SpinSession(
      id: _newId(),
      createdAt: DateTime.now(),
      phone: normalizePhone(phone),
      name: name.trim(),
    );
    _sessions.insert(0, session);
    _activeId = session.id;
    notifyListeners();
    unawaited(_save());
    return session;
  }

  static int _sequence = 0;

  /// Timestamp plus a process-local counter. Two guests can be started inside
  /// the same microsecond, and a colliding id would merge their videos into one
  /// session — which is exactly the failure a booth cannot afford to hit twice.
  static String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch}_${_sequence++}';

  void setActive(String id) {
    if (_byId(id) == null) return;
    _activeId = id;
    notifyListeners();
  }

  SpinSession? update(String id, SpinSession Function(SpinSession) change) {
    final index = _sessions.indexWhere((s) => s.id == id);
    if (index < 0) return null;
    final next = change(_sessions[index]);
    _sessions[index] = next;
    notifyListeners();
    unawaited(_save());
    return next;
  }

  /// Attaches a freshly captured clip to [sessionId], or the active session.
  SpinSession? addClip(String sessionId, String clipPath) => update(
    sessionId,
    (s) => s.copyWith(clipPaths: [...s.clipPaths, clipPath]),
  );

  SpinSession? removeClip(String sessionId, String clipPath) => update(
    sessionId,
    (s) => s.copyWith(
      clipPaths: s.clipPaths.where((path) => path != clipPath).toList(),
    ),
  );

  SpinSession? addRender(
    String sessionId,
    String renderPath, {
    EditPlan? plan,
  }) => update(
    sessionId,
    (s) => s.copyWith(
      renderPaths: [...s.renderPaths, renderPath],
      renderPlans: plan == null
          ? s.renderPlans
          : {...s.renderPlans, renderPath: plan},
    ),
  );

  SpinSession? updateRenderPlan(
    String sessionId,
    String renderPath,
    EditPlan plan,
  ) => update(
    sessionId,
    (s) => s.copyWith(renderPlans: {...s.renderPlans, renderPath: plan}),
  );

  SpinSession? recordDelivery(
    String sessionId,
    String renderPath,
    DeliveryResult result,
  ) => update(
    sessionId,
    (s) => s.copyWith(
      deliveries: {
        ...s.deliveries,
        renderPath: DeliveryRecord(result: result, at: DateTime.now()),
      },
    ),
  );

  SpinSession? removeRender(String sessionId, String renderPath) => update(
    sessionId,
    (s) {
      final plans = {...s.renderPlans}..remove(renderPath);
      final deliveries = {...s.deliveries}..remove(renderPath);
      return s.copyWith(
        renderPaths: s.renderPaths.where((path) => path != renderPath).toList(),
        renderPlans: plans,
        deliveries: deliveries,
      );
    },
  );

  /// Drops the session record only; the media it points at stays on disk so a
  /// guest does not lose videos by mis-tapping delete.
  Future<void> remove(String id) async {
    _sessions.removeWhere((s) => s.id == id);
    if (_activeId == id) {
      _activeId = _sessions.isEmpty ? null : _sessions.first.id;
    }
    notifyListeners();
    await _save();
  }

  Future<void> clearAll() async {
    _sessions.clear();
    _activeId = null;
    notifyListeners();
    await _save();
  }

  /// Keeps digits, leading `+` included; everything else is formatting noise.
  static String normalizePhone(String raw) {
    final trimmed = raw.trim();
    final hasPlus = trimmed.startsWith('+');
    final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    return hasPlus ? '+$digits' : digits;
  }

  static bool isValidPhone(String phone) =>
      normalizePhone(phone).replaceAll('+', '').length >= 7;

  static String _join(String dir, String name) =>
      '$dir${Platform.pathSeparator}$name';

  /// Serialised so overlapping writes cannot both open the file for writing.
  Future<void> _save() async {
    while (_writing) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    _writing = true;
    try {
      final root = await ClipStorage.rootPath();
      // No writable location means no persistence, but the in-memory list still
      // serves this run, so a render can be delivered without ever being saved.
      if (root == null) return;
      final file = File(_join(root, _fileName));
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode(_sessions.map((s) => s.toJson()).toList()),
      );
    } on Object catch (error) {
      debugPrint('SpinCut: session save failed: $error');
    } finally {
      _writing = false;
    }
  }
}
