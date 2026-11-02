import 'dart:io';

import '../edit_plan/edit_plan.dart';

typedef RenderProgressCallback = void Function(double progress);

/// Renderer contract. The implementation can later use a native media engine.
///
/// Progress is expected to be in the range 0.0 to 1.0. Cancellation and
/// platform-specific rendering will be added when the engine is selected.
abstract interface class RenderBackend {
  Future<File> render(EditPlan plan, {RenderProgressCallback? onProgress});
}
