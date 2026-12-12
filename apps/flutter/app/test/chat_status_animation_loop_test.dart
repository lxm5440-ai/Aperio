import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:operit2/ui/features/chat/components/workspace/context_stats/TopBarCapsuleModels.dart';
import 'package:operit2/ui/features/chat/components/workspace/context_stats/TopBarDynamicCapsule.dart';

/// Verifies the avatar progress ring states of the top-bar capsule:
/// spinning while a task runs without a fraction, determinate arc when
/// a progress/context fraction exists.
void main() {
  testWidgets('active capsule spins the avatar ring', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TopBarDynamicCapsule(
            presentation: const TopBarCapsulePresentation(
              iconKey: 'executing',
              iconKind: TopBarCapsuleIconKind.executingCompute,
              tone: TopBarCapsuleTone.active,
              label: '本机 · 生成中',
              tooltip: '本机 · 生成中',
            ),
            isOpen: false,
            onPressed: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('本机 · 生成中'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('idle capsule draws a determinate context ring', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TopBarDynamicCapsule(
            presentation: const TopBarCapsulePresentation(
              iconKey: 'ring',
              iconKind: TopBarCapsuleIconKind.usageRing,
              tone: TopBarCapsuleTone.idle,
              label: '42% · 本机',
              tooltip: '上下文占用 42% · 本机',
              contextPercentage: 42,
            ),
            isOpen: false,
            onPressed: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      find.descendant(
        of: find.byType(TopBarDynamicCapsule),
        matching: find.byType(CustomPaint),
      ),
      findsWidgets,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('fiber trail finishes beyond the destination before restarting', (
    tester,
  ) async {
    final samples = await tester.runAsync(
      () async => <Uint8List>[
        for (final phase in <double>[0, 0.5, 0.8, 0.99, 1])
          await _paintPixels(
            (canvas, size) => paintRoutingFiberPulse(
              canvas,
              Path()
                ..moveTo(10, 10)
                ..lineTo(110, 10),
              phase: phase,
              color: Colors.white,
              strokeWidth: 2,
              photonRadius: 2,
            ),
            const Size(120, 20),
          ),
      ],
    );
    expect(_alphaSum(samples![0]), 0);
    expect(_alphaSum(samples[4]), 0);
    expect(_alphaSum(samples[1]), greaterThan(0));
    // The head has arrived, but its tail still travels out along the final span.
    expect(_alphaSum(samples[2]), greaterThan(0));
    expect(_alphaSum(samples[3]), greaterThan(0));
    expect(_alphaSum(samples[3]), lessThan(_alphaSum(samples[2]) * 0.1));
    expect(_alphaSum(samples[2], maxX: 75), 0);
  });
}



/// Measures visible pulse coverage, optionally limited to the path's start.
int _alphaSum(Uint8List pixels, {int? maxX}) {
  var sum = 0;
  for (var i = 3; i < pixels.length; i += 4) {
    if (maxX == null || (i ~/ 4) % (120 * 8) < maxX * 8) {
      sum += pixels[i];
    }
  }
  return sum;
}
