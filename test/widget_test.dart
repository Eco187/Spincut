import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/main.dart';

void main() {
  testWidgets('home screen offers recording and states the promise', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const SpinCutApp());

    expect(find.text('SPINCUT'), findsOneWidget);
    expect(find.textContaining('MAKE EVERY SPIN'), findsOneWidget);
    expect(find.text('START RECORDING'), findsOneWidget);
  });

  testWidgets('gallery entry point is present but not yet live', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const SpinCutApp());

    await tester.tap(find.byIcon(Icons.video_library_outlined));
    await tester.pump();

    expect(find.text('Your local gallery is coming soon.'), findsOneWidget);
  });
}
