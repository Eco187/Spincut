param(
    [string]$ProjectPath = (Get-Location).Path
)

$ErrorActionPreference = "Stop"

$ProjectPath = [System.IO.Path]::GetFullPath($ProjectPath)
$PubspecPath = Join-Path $ProjectPath "pubspec.yaml"

if (-not (Test-Path $PubspecPath)) {
    throw "No pubspec.yaml found in '$ProjectPath'. Run this script from the SpinCut Flutter project folder, or pass -ProjectPath with the project path."
}

Write-Host ""
Write-Host "Setting up SpinCut's Boomerang-first foundation..." -ForegroundColor Cyan
Write-Host "Project: $ProjectPath"
Write-Host ""

$directories = @(
    "lib\edit_plan",
    "lib\render",
    "lib\capture",
    "lib\ui\screens",
    "lib\ui\widgets",
    "lib\ui\theme",
    "lib\storage",
    "lib\state",
    "test\edit_plan"
)

foreach ($relativeDirectory in $directories) {
    $fullDirectory = Join-Path $ProjectPath $relativeDirectory
    New-Item -ItemType Directory -Path $fullDirectory -Force | Out-Null
    Write-Host "Folder ready: $relativeDirectory" -ForegroundColor DarkGray
}

$files = [ordered]@{
    "lib\edit_plan\edit_plan.dart" = @'
/// Describes a video edit without tying the edit to a particular renderer.
///
/// Time values are milliseconds. [trimEndMs] is exclusive: the selected
/// source interval is [trimStartMs, trimEndMs).
enum EditEffect {
  boomerang,
  forwardOnly,
  reverseOnly,
}

class EditPlan {
  const EditPlan({
    required this.sourcePath,
    required this.trimStartMs,
    required this.trimEndMs,
    this.effect = EditEffect.boomerang,
    this.speed = 1.0,
    this.outputWidth = 1080,
    this.outputHeight = 1920,
    this.includeSourceAudio = false,
  });

  final String sourcePath;
  final int trimStartMs;
  final int trimEndMs;
  final EditEffect effect;

  /// 1.0 means normal speed; values below 1.0 are slower.
  final double speed;

  final int outputWidth;
  final int outputHeight;
  final bool includeSourceAudio;

  int get selectedDurationMs => trimEndMs - trimStartMs;

  /// Approximate output duration before any encoder/frame-rate rounding.
  /// A Boomerang contains a forward and a reverse pass.
  int get estimatedOutputDurationMs {
    if (speed <= 0) return 0;
    final onePassMs = selectedDurationMs / speed;
    final passes = effect == EditEffect.boomerang ? 2 : 1;
    return (onePassMs * passes).round();
  }

  EditPlan copyWith({
    String? sourcePath,
    int? trimStartMs,
    int? trimEndMs,
    EditEffect? effect,
    double? speed,
    int? outputWidth,
    int? outputHeight,
    bool? includeSourceAudio,
  }) {
    return EditPlan(
      sourcePath: sourcePath ?? this.sourcePath,
      trimStartMs: trimStartMs ?? this.trimStartMs,
      trimEndMs: trimEndMs ?? this.trimEndMs,
      effect: effect ?? this.effect,
      speed: speed ?? this.speed,
      outputWidth: outputWidth ?? this.outputWidth,
      outputHeight: outputHeight ?? this.outputHeight,
      includeSourceAudio: includeSourceAudio ?? this.includeSourceAudio,
    );
  }
}
'@
    "lib\edit_plan\edit_plan_validation.dart" = @'
import 'edit_plan.dart';

/// Returns human-readable validation errors. An empty list means the plan
/// passed these basic checks. Pass [sourceDurationMs] when it is known.
List<String> validateEditPlan(
  EditPlan plan, {
  int? sourceDurationMs,
}) {
  final errors = <String>[];

  if (plan.sourcePath.trim().isEmpty) {
    errors.add('Choose a source video.');
  }
  if (plan.trimStartMs < 0) {
    errors.add('Trim start must be zero or greater.');
  }
  if (plan.trimEndMs <= plan.trimStartMs) {
    errors.add('Trim end must be greater than trim start.');
  }
  if (sourceDurationMs != null && sourceDurationMs <= 0) {
    errors.add('Source duration must be greater than zero.');
  }
  if (sourceDurationMs != null && plan.trimEndMs > sourceDurationMs) {
    errors.add('Trim end cannot exceed the source video duration.');
  }
  if (!plan.speed.isFinite || plan.speed <= 0 || plan.speed > 4.0) {
    errors.add('Speed must be greater than 0 and no more than 4.0x.');
  }
  if (plan.outputWidth <= 0 || plan.outputHeight <= 0) {
    errors.add('Output dimensions must be positive.');
  }
  if (plan.outputWidth.isOdd || plan.outputHeight.isOdd) {
    errors.add('Output width and height must be even numbers for broad codec compatibility.');
  }

  return List.unmodifiable(errors);
}
'@
    "lib\edit_plan\presets.dart" = @'
import 'edit_plan.dart';

/// Initial presets are edit-plan templates. A selected source clip and trim
/// range are supplied when the user applies a preset.
class SpinCutPreset {
  const SpinCutPreset({
    required this.id,
    required this.name,
    required this.description,
    required this.effect,
    this.speed = 1.0,
  });

  final String id;
  final String name;
  final String description;
  final EditEffect effect;
  final double speed;

  EditPlan createPlan({
    required String sourcePath,
    required int trimStartMs,
    required int trimEndMs,
  }) {
    return EditPlan(
      sourcePath: sourcePath,
      trimStartMs: trimStartMs,
      trimEndMs: trimEndMs,
      effect: effect,
      speed: speed,
    );
  }
}

const boomerangPreset = SpinCutPreset(
  id: 'boomerang',
  name: 'Boomerang',
  description: 'Play forward, then reverse for a looping effect.',
  effect: EditEffect.boomerang,
);

const slowSpinPreset = SpinCutPreset(
  id: 'slow-spin',
  name: 'Slow Spin',
  description: 'A slower, more dramatic single pass.',
  effect: EditEffect.forwardOnly,
  speed: 0.6,
);

const fastReversePreset = SpinCutPreset(
  id: 'fast-reverse',
  name: 'Fast Reverse',
  description: 'A quick reverse-style clip.',
  effect: EditEffect.reverseOnly,
  speed: 1.5,
);

const spinCutPresets = <SpinCutPreset>[
  boomerangPreset,
  slowSpinPreset,
  fastReversePreset,
];
'@
    "lib\render\render_backend.dart" = @'
import 'dart:io';

import '../edit_plan/edit_plan.dart';

typedef RenderProgressCallback = void Function(double progress);

/// Renderer contract. The implementation can later use a native media engine.
///
/// Progress is expected to be in the range 0.0 to 1.0. Cancellation and
/// platform-specific rendering will be added when the engine is selected.
abstract interface class RenderBackend {
  Future<File> render(
    EditPlan plan, {
    RenderProgressCallback? onProgress,
  });
}
'@
    "lib\main.dart" = @'
import 'package:flutter/material.dart';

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

class SpinCutHomeScreen extends StatelessWidget {
  const SpinCutHomeScreen({super.key});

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
                'MAKE EVERY SPIN\\nA MOMENT.',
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
                  child: const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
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
                        Text(
                          'Your forward + reverse loop starts here.',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Camera capture is the next feature to build.'),
                    ),
                  );
                },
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
'@
    "test\edit_plan\edit_plan_test.dart" = @'
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/edit_plan/edit_plan.dart';
import 'package:spincut/edit_plan/edit_plan_validation.dart';
import 'package:spincut/edit_plan/presets.dart';

void main() {
  group('EditPlan', () {
    test('Boomerang estimates two passes of the selected duration', () {
      const plan = EditPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 1000,
        trimEndMs: 4000,
      );

      expect(plan.selectedDurationMs, 3000);
      expect(plan.estimatedOutputDurationMs, 6000);
    });

    test('preset creates a Boomerang plan', () {
      final plan = boomerangPreset.createPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 0,
        trimEndMs: 2500,
      );

      expect(plan.effect, EditEffect.boomerang);
      expect(plan.estimatedOutputDurationMs, 5000);
    });

    test('valid plan has no validation errors', () {
      const plan = EditPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 0,
        trimEndMs: 3000,
      );

      expect(validateEditPlan(plan, sourceDurationMs: 5000), isEmpty);
    });

    test('invalid trim and odd output dimensions are reported', () {
      const plan = EditPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 3000,
        trimEndMs: 1000,
        outputWidth: 1081,
      );

      final errors = validateEditPlan(plan, sourceDurationMs: 2000);

      expect(errors, contains('Trim end must be greater than trim start.'));
      expect(errors, contains('Trim end cannot exceed the source video duration.'));
      expect(errors.any((error) => error.contains('even numbers')), isTrue);
    });
  });
}
'@
}

foreach ($relativeFile in $files.Keys) {
    $fullPath = Join-Path $ProjectPath $relativeFile
    $parent = Split-Path -Parent $fullPath
    New-Item -ItemType Directory -Path $parent -Force | Out-Null

    if (Test-Path $fullPath) {
        Write-Host "Skipped existing file: $relativeFile" -ForegroundColor Yellow
    } else {
        Set-Content -Path $fullPath -Value $files[$relativeFile] -Encoding utf8
        Write-Host "Created: $relativeFile" -ForegroundColor Green
    }
}

Write-Host ""
Write-Host "Running dart format..." -ForegroundColor Cyan
Push-Location $ProjectPath
try {
    $flutterCommand = Get-Command flutter -ErrorAction SilentlyContinue
    if ($flutterCommand) {
        flutter format lib test
        flutter test
    } else {
        $possibleFlutter = Join-Path (Split-Path -Parent $ProjectPath) "flutter\bin\flutter.bat"
        if (Test-Path $possibleFlutter) {
            & $possibleFlutter format lib test
            if ($LASTEXITCODE -eq 0) {
                & $possibleFlutter test
            }
        } else {
            Write-Warning "Flutter was not found on PATH and the expected SDK path was not found. Run 'flutter format lib test' and 'flutter test' manually."
        }
    }
} finally {
    Pop-Location
}

Write-Host ""
Write-Host "SpinCut foundation setup finished." -ForegroundColor Cyan
Write-Host "Next: run your app with 'flutter run' and verify the tests passed." -ForegroundColor Cyan
