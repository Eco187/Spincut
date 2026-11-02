import 'package:flutter/material.dart';

import 'capture/capture_screen.dart';
import 'capture/capture_setup.dart';
import 'capture/setup_screen.dart';
import 'ui/screens/editor_screen.dart';

void main() {
  runApp(const SpinCutApp());
}

class SpinCutApp extends StatelessWidget {
  const SpinCutApp({super.key});

  @override
  Widget build(BuildContext context) {
    const background = Color(0xFF101114);
    const accent = Color(0xFFB8F36B);

    return MaterialApp(
      title: 'SpinCut',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const SpinCutHomeScreen(),
    );
  }
}

class SpinCutHomeScreen extends StatefulWidget {
  const SpinCutHomeScreen({super.key});

  @override
  State<SpinCutHomeScreen> createState() => _SpinCutHomeScreenState();
}

class _SpinCutHomeScreenState extends State<SpinCutHomeScreen> {
  String? _lastClipPath;
  CaptureSetup _setup = const CaptureSetup();

  /// The last clip keeps its own setup so re-opening it re-renders what was
  /// already chosen rather than the panel's current draft.
  CaptureSetup _lastSetup = const CaptureSetup();

  Future<void> _record() async {
    // Everything that could restart the sensor is settled here, before the
    // camera opens, so the viewfinder stays free of settings churn.
    final chosen = await openSetup(context, _setup);
    if (!mounted || chosen == null) return;
    setState(() => _setup = chosen);

    final result = await openRecorder(context, chosen);
    if (!mounted || result == null) return;
    setState(() {
      _lastClipPath = result.clipPath;
      _lastSetup = result.setup;
    });
    // The effect was chosen while framing, so go straight to the spin instead of
    // leaving the user on a panel that asks them to start it.
    await _openEditor(result.clipPath, result.setup);
  }

  Future<void> _edit() async {
    final path = _lastClipPath;
    if (path == null) return;
    await _openEditor(path, _lastSetup);
  }

  Future<void> _openEditor(String path, CaptureSetup setup) async {
    final output = await openEditor(context, clipPath: path, setup: setup);
    if (!mounted || output == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Rendered ${output.path.split('/').last}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'SPINCUT',
          style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2.5),
        ),
        actions: [
          IconButton(
            tooltip: 'Local gallery (coming soon)',
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Your local gallery is coming soon.')),
              );
            },
            icon: const Icon(Icons.video_library_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'MAKE EVERY SPIN\nA MOMENT.',
                style: TextStyle(
                  fontSize: 30,
                  height: 1.1,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Record. Loop. Share.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.65)),
              ),
              const SizedBox(height: 24),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF1B1D22),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: _StudioPanel(clipPath: _lastClipPath, onEdit: _edit),
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _record,
                icon: const Icon(Icons.fiber_manual_record),
                label: const Text('START RECORDING'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(58),
                  backgroundColor: const Color(0xFFB8F36B),
                  foregroundColor: const Color(0xFF101114),
                  textStyle: const TextStyle(
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'BOOMERANG FIRST • PROCESS ON YOUR DEVICE',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10, letterSpacing: 1.1, color: Colors.white54),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StudioPanel extends StatelessWidget {
  const _StudioPanel({required this.clipPath, required this.onEdit});

  final String? clipPath;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final path = clipPath;

    // The panel is a bounded Expanded child, so in landscape its height drops
    // well below the content's natural size. SingleChildScrollView keeps the
    // placeholder reachable instead of overflowing; Center falls back to the
    // old centred look whenever there is room.
    Widget viewport(List<Widget> children) => Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        );

    if (path == null) {
      return viewport(const [
        Icon(Icons.loop_rounded, size: 76, color: Color(0xFFB8F36B)),
        SizedBox(height: 14),
        Text(
          'BOOMERANG STUDIO',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
          ),
        ),
        SizedBox(height: 8),
        Text('Your forward + reverse loop starts here.'),
      ]);
    }

    return Padding(
      padding: const EdgeInsets.all(18),
      child: viewport([
        Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: Color(0xFFB8F36B)),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'CLIP CAPTURED',
                style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.2),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          path.split('/').last,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: onEdit,
          icon: const Icon(Icons.tune_rounded),
          label: const Text('TRIM & SPIN'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            backgroundColor: const Color(0xFFB8F36B),
            foregroundColor: const Color(0xFF101114),
            textStyle: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1),
          ),
        ),
      ]),
    );
  }
}
