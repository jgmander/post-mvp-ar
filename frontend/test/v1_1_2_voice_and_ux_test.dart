import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/services/voice_dictation_service.dart';
import 'package:frontend/widgets/magical_post_composer.dart';
import 'package:frontend/widgets/post_splash_overlay.dart';

void main() {
  group('VoiceIntentDraft.parseLocal', () {
    test('strips spoken command wrappers and infers Forever Building Sticker', () {
      final res = VoiceIntentDraft.parseLocal(
        'Um put a building sticker here forever saying the margaritas are amazing',
      );
      expect(res.cleanCaption, 'the margaritas are amazing');
      expect(res.inferredPostType, 'pin');
      expect(res.inferredPermanent, isTrue);
    });

    test('infers Today Sky Balloon for parking and tailgate phrases', () {
      final res = VoiceIntentDraft.parseLocal(
        'Drop a sky balloon just for today, parked by row four',
      );
      expect(res.cleanCaption.toLowerCase(), contains('parked by row four'));
      expect(res.inferredPostType, 'balloon');
      expect(res.inferredPermanent, isFalse);
    });

    test('bounds long spoken rambling cleanly to <= 52 chars on word boundaries', () {
      final res = VoiceIntentDraft.parseLocal(
        'Leave a note that Joliet speakeasy is right through these doors and open late tonight until two in the morning',
      );
      expect(res.cleanCaption.length, lessThanOrEqualTo(52));
      expect(res.inferredPermanent, isFalse);
    });
  });

  group('AuthService.resolveFriendlyDisplayName', () {
    test('masks Apple private-relay email and honors explicit userDoc displayName', () {
      expect(
        AuthService.resolveFriendlyDisplayName(
          userDoc: {'email': 'brnnksdhbt@privaterelay.appleid.com'},
        ),
        'Post Creator',
      );
      expect(
        AuthService.resolveFriendlyDisplayName(
          userDoc: {
            'displayName': 'Dustin Bomar',
            'email': 'brnnksdhbt@privaterelay.appleid.com',
          },
        ),
        'Dustin Bomar',
      );
      expect(
        AuthService.resolveFriendlyDisplayName(
          userDoc: {'email': 'jason.mander@gmail.com'},
        ),
        'Jason Mander',
      );
    });
  });

  group('MagicalPostComposer & PostSplashOverlay UX', () {
    testWidgets('hides upfront toggles behind changeable smart summary pill', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      MagicalPostDraftResult? submitted;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MagicalPostComposer(
              initialPlaceName: 'HomeState Playa Vista',
              anchorSurface: 'building',
              isSignedIn: true,
              onSubmit: (draft) async {
                submitted = draft;
              },
            ),
          ),
        ),
      );

      // Smart default pill visible immediately; override drawer hidden initially
      expect(find.textContaining('Building Sticker'), findsOneWidget);
      expect(find.text('⚡ Today (24h)'), findsNothing);

      // Tap the changeable smart summary pill to reveal 1-tap overrides
      await tester.tap(find.textContaining('Building Sticker'));
      await tester.pumpAndSettle();
      expect(find.text('⚡ Today (24h)'), findsOneWidget);
      expect(find.text('🎈 Sky Balloon'), findsOneWidget);

      // Flip to Sky Balloon + Today
      await tester.tap(find.text('🎈 Sky Balloon'));
      await tester.tap(find.text('⚡ Today (24h)'));
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'Amazing palomas on the patio');
      await tester.pump();

      // Prompt sparks vanish once text is entered
      expect(find.textContaining('✨'), findsNothing);

      await tester.ensureVisible(find.text('Float Balloon'));
      await tester.tap(find.text('Float Balloon'));
      await tester.pumpAndSettle();

      expect(submitted, isNotNull);
      expect(submitted!.caption, 'Amazing palomas on the patio');
      expect(submitted!.postType, 'balloon');
      expect(submitted!.isPermanent, isFalse);
    });

    testWidgets('renders wearable compact HUD cleanly at 220x240 without overflow', (tester) async {
      tester.view.physicalSize = const Size(220, 240);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: MagicalPostComposer(
                initialPlaceName: 'Runway Rd',
                anchorSurface: 'building',
                isSignedIn: true,
                onSubmit: (_) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders PostSplashOverlay brand scene cleanly', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PostSplashOverlay(isVisible: true),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Hidden notes stuck to real buildings'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
