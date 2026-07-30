import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_frontend/widgets/nemo_sphere.dart';

void main() {
  testWidgets('render nemo sphere states', (tester) async {
    final key = GlobalKey();
    for (final state in NemoOrbState.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: RepaintBoundary(
                key: key,
                child: NemoSphere(state: state, size: 346),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 3.0);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('/home/user-h/.claude/jobs/363eb021/tmp/nemo_${state.name}.png');
        await file.writeAsBytes(bytes!.buffer.asUint8List());
      });
    }
  });
}
