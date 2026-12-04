import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:smart_lock_app/services/auth_errors.dart';
import 'package:smart_lock_app/theme/cyber.dart';
import 'package:smart_lock_app/utils/format.dart';
import 'package:smart_lock_app/widgets/cyber_background.dart';
import 'package:smart_lock_app/widgets/hud_widgets.dart';

Widget _app(Widget child, {bool reduceMotion = false}) => MaterialApp(
      theme: Cyber.theme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: Scaffold(body: child),
        ),
      ),
    );

// Every animated piece of the cyberpunk UI.
const _animated = Stack(children: [
  Positioned.fill(child: CyberBackground()),
  Positioned(left: 0, right: 0, bottom: 0, child: HudTicker(text: 'SYS // ')),
  Column(children: [GlitchText('SMART ACCESS'), BlinkingCursor()]),
]);

void main() {
  group('describeSignInError', () {
    test('network failure explains the likely cause', () {
      final msg = describeSignInError(AuthRetryableFetchException(
          message: 'ClientException: Failed to fetch'));
      expect(msg, contains("Can't reach Supabase"));
      expect(msg, contains('env.json'));
    });

    test('bad credentials', () {
      expect(
        describeSignInError(const AuthApiException('Invalid login credentials',
            statusCode: '400', code: 'invalid_credentials')),
        'Wrong email or password.',
      );
    });

    test('other auth errors pass their message through', () {
      expect(describeSignInError(const AuthException('Boom')), 'Boom');
    });
  });

  group('formatTimestamp', () {
    test('formats a local timestamp', () {
      expect(formatTimestamp('2026-12-03T14:05:09'), 'Dec 3, 14:05:09');
    });

    test('returns unparseable text unchanged', () {
      expect(formatTimestamp('not a date'), 'not a date');
    });
  });

  group('NeonButton', () {
    testWidgets('calls onPressed when tapped', (tester) async {
      var taps = 0;
      await tester
          .pumpWidget(_app(NeonButton(label: 'Go', onPressed: () => taps++)));
      expect(find.text('GO'), findsOneWidget);
      await tester.tap(find.text('GO'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(taps, 1);
    });

    testWidgets('keyboard focus shows a cyan ring', (tester) async {
      bool isRing(Widget w) =>
          w is DecoratedBox &&
          w.decoration is ShapeDecoration &&
          (w.decoration as ShapeDecoration).shape is BeveledRectangleBorder &&
          ((w.decoration as ShapeDecoration).shape as BeveledRectangleBorder)
                  .side
                  .color ==
              Cyber.cyan;
      await tester.pumpWidget(_app(NeonButton(label: 'Go', onPressed: () {})));
      expect(find.byWidgetPredicate(isRing), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(find.byWidgetPredicate(isRing), findsOneWidget);
    });

    testWidgets('ignores taps while loading', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_app(
          NeonButton(label: 'Go', loading: true, onPressed: () => taps++)));
      await tester.tap(find.byType(NeonButton));
      await tester.pump(const Duration(milliseconds: 200));
      expect(taps, 0);
    });
  });

  testWidgets('GlitchText exposes its text once to screen readers',
      (tester) async {
    await tester.pumpWidget(_app(const GlitchText('SMART ACCESS')));
    expect(find.bySemanticsLabel('SMART ACCESS'), findsOneWidget);
  });

  testWidgets('animated pieces render frames without errors', (tester) async {
    await tester.pumpWidget(_app(_animated));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
    expect(tester.binding.hasScheduledFrame, isTrue);
  });

  testWidgets('reduced motion stops every animation', (tester) async {
    await tester.pumpWidget(_app(_animated, reduceMotion: true));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
