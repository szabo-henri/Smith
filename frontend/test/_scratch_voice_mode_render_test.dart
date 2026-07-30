import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_frontend/screens/voice_mode_screen.dart';
import 'package:jarvis_frontend/widgets/nemo_sphere.dart';

void main() {
  // VoiceModeScreen's State eagerly constructs a VoiceRecorder (wrapping
  // the `record` plugin's AudioRecorder), which makes a platform-channel
  // "create" call at construction time, before any interaction -- mock it
  // out so this scratch layout check doesn't need a real audio plugin.
  const recordChannel = MethodChannel('com.llfbandit.record/messages');
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(recordChannel, (call) async => null);

  testWidgets('render voice mode screen at default window size, no overflow',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final turnState = ValueNotifier(NemoOrbState.idle);
    final key = GlobalKey();

    Future<void> renderState(NemoOrbState state, String label) async {
      turnState.value = state;
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: key,
            child: VoiceModeScreen(
              turnState: turnState,
              onTranscript: (_) {},
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
      // A RenderFlex overflow (clipping) throws/records a FlutterError
      // during layout — fail loudly if one happened instead of silently
      // rendering a truncated screenshot.
      expect(tester.takeException(), isNull, reason: '$label overflowed');
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1.0);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File(
          '/home/user-h/.claude/jobs/363eb021/tmp/voice_mode_$label.png',
        );
        await file.writeAsBytes(bytes!.buffer.asUint8List());
      });
    }

    await renderState(NemoOrbState.idle, 'idle');
    await renderState(NemoOrbState.listening, 'listening');
    await renderState(NemoOrbState.thinking, 'thinking');
    await renderState(NemoOrbState.responding, 'responding');
  });

  testWidgets('render voice mode screen at a small window, no overflow',
      (tester) async {
    tester.view.physicalSize = const Size(480, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final turnState = ValueNotifier(NemoOrbState.idle);
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: key,
          child: VoiceModeScreen(turnState: turnState, onTranscript: (_) {}),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 33));
    }
    expect(tester.takeException(), isNull, reason: 'small window overflowed');
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File(
        '/home/user-h/.claude/jobs/363eb021/tmp/voice_mode_small_window.png',
      );
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    });
  });
}
