import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/edit_plan/effects.dart';
import 'package:spincut/ui/widgets/effect_picker.dart';
import 'package:spincut/ui/widgets/motion_preview.dart';

void main() {
  testWidgets('shows a motion preview and includes saved event templates', (
    WidgetTester tester,
  ) async {
    const template = MotionTemplate(
      id: 'motion_1',
      name: 'First Dance',
      option: EffectOption(
        id: 'motion_1',
        label: 'First Dance',
        category: EffectCategory.motion,
        passes: [EffectPass.forward, EffectPass.back],
      ),
    );
    var selection = EffectSelection.of([kHero]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              child: EffectPicker(
                selection: selection,
                catalogue: [...kDefaultEffectCatalog, template.option],
                onChanged: (next) => setState(() => selection = next),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 4));

    expect(find.byType(MotionPreview), findsOneWidget);
    expect(find.text('FIRST DANCE F R'), findsOneWidget);

    final horizontal = find.descendant(
      of: find.byType(EffectPicker),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.right,
      ),
    );
    await tester.dragUntilVisible(
      find.text('FIRST DANCE F R'),
      horizontal,
      const Offset(-250, 0),
    );
    await tester.tap(find.text('FIRST DANCE F R'));
    await tester.pumpAndSettle(const Duration(seconds: 4));

    expect(selection[EffectCategory.motion], template.option);
    final preview = tester.widget<MotionPreview>(find.byType(MotionPreview));
    expect(preview.option, template.option);
  });
}
