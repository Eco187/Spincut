import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/edit_plan/edit_plan.dart';
import 'package:spincut/edit_plan/effects.dart';
import 'package:spincut/session/session.dart';

void main() {
  group('phone handling', () {
    test('keeps digits and a leading plus, drops formatting', () {
      expect(SessionStore.normalizePhone('+91 98765-43210'), '+919876543210');
      expect(SessionStore.normalizePhone('  044 1234 5678 '), '04412345678');
      expect(SessionStore.normalizePhone('call me'), '');
    });

    test('rejects numbers too short for WhatsApp', () {
      expect(SessionStore.isValidPhone('12345'), isFalse);
      expect(SessionStore.isValidPhone('9876543210'), isTrue);
      expect(SessionStore.isValidPhone('+919876543210'), isTrue);
    });
  });

  group('session identity', () {
    test('prefers the name, then the number, then a generic label', () {
      final base = SpinSession(id: 'a', createdAt: DateTime(2026, 11, 3));
      expect(base.displayLabel, 'Session');
      expect(base.copyWith(phone: '999').displayLabel, '999');
      expect(base.copyWith(phone: '999', name: 'Asha').displayLabel, 'Asha');
    });

    test('survives a JSON round trip', () {
      final session = SpinSession(
        id: 'a',
        createdAt: DateTime(2026, 11, 3, 9, 30),
        phone: '+919876543210',
        name: 'Asha',
        effectLabel: 'Hero (F S F X F S)',
        clipPaths: const ['/x/clip.mp4'],
        renderPaths: const ['/x/spin.mp4'],
      );
      expect(SpinSession.fromJson(session.toJson()), equals(session));
    });

    test('tolerates a record missing every optional field', () {
      final loaded = SpinSession.fromJson({'id': 'z'});
      expect(loaded.phone, isEmpty);
      expect(loaded.clipPaths, isEmpty);
    });
  });

  group('store', () {
    test('activeIdAfterRemoval is not needed to keep ordering sane', () {
      // Guards the behaviour remove() relies on: newest insert sits at index 0.
      final store = SessionStore();
      final first = store.start(phone: '111');
      final second = store.start(phone: '222');
      expect(store.active?.id, second.id);
      expect(store.recentFirst.first.id, second.id);
      expect(store.sessions.map((s) => s.id), contains(first.id));
    });

    test('reuses nothing - each start is its own session', () {
      final store = SessionStore();
      final a = store.start(phone: '999');
      final b = store.start(phone: '999');
      expect(a.id, isNot(b.id));
    });

    test('addRender attaches to the session that earned it', () {
      final store = SessionStore();
      final session = store.start(phone: '999');
      store.addClip(session.id, '/tmp/clip.mp4');
      store.addRender(session.id, '/tmp/spin.mp4');
      final updated = store.recentFirst.single;
      expect(updated.clipPaths, ['/tmp/clip.mp4']);
      expect(updated.renderPaths, ['/tmp/spin.mp4']);
    });

    test('removeClip leaves the other sources and renders intact', () {
      final store = SessionStore();
      final session = store.start(phone: '999');
      store.addClip(session.id, '/tmp/good.mp4');
      store.addClip(session.id, '/tmp/failed.mp4');
      store.addRender(session.id, '/tmp/spin.mp4');

      store.removeClip(session.id, '/tmp/failed.mp4');

      final updated = store.recentFirst.single;
      expect(updated.clipPaths, ['/tmp/good.mp4']);
      expect(updated.renderPaths, ['/tmp/spin.mp4']);
    });

    test(
      'render plans survive JSON and deletion drops only the chosen render',
      () {
        const plan = EditPlan(
          sourcePath: '/tmp/clip.mp4',
          trimStartMs: 100,
          trimEndMs: 2400,
          effects: EffectSelection(<EffectCategory, EffectOption>{
            EffectCategory.motion: kHero,
          }),
        );
        final session = SpinSession(
          id: 'saved',
          createdAt: DateTime(2026, 11, 28),
          renderPaths: const ['/tmp/a.mp4', '/tmp/b.mp4'],
          renderPlans: const {'/tmp/a.mp4': plan},
        );
        final restored = SpinSession.fromJson(session.toJson());
        expect(restored.planForRender('/tmp/a.mp4')?.effects, plan.effects);
        expect(restored, session);

        final store = SessionStore();
        final active = store.start();
        store.update(active.id, (_) => restored);
        final remaining = store.removeRender(restored.id, '/tmp/a.mp4');
        expect(remaining?.renderPaths, ['/tmp/b.mp4']);
        expect(remaining?.planForRender('/tmp/a.mp4'), isNull);
      },
    );

    test('delivery outcomes survive JSON and render deletion', () {
      final deliveredAt = DateTime.utc(2026, 11, 28, 18, 30);
      final session = SpinSession(
        id: 'saved',
        createdAt: DateTime.utc(2026, 11, 28),
        renderPaths: const ['/tmp/a.mp4', '/tmp/b.mp4'],
        deliveries: {
          '/tmp/a.mp4': DeliveryRecord(
            result: DeliveryResult.whatsAppOpened,
            at: deliveredAt,
          ),
        },
      );
      final restored = SpinSession.fromJson(session.toJson());
      expect(restored, session);
      expect(
        restored.deliveryForRender('/tmp/a.mp4')?.result,
        DeliveryResult.whatsAppOpened,
      );

      final store = SessionStore();
      final active = store.start();
      store.update(active.id, (_) => restored);
      store.recordDelivery(
        restored.id,
        '/tmp/b.mp4',
        DeliveryResult.chooserOpened,
      );
      expect(store.renderCount, 2);
      expect(store.deliveryCount, 2);

      final remaining = store.removeRender(restored.id, '/tmp/a.mp4');
      expect(remaining?.deliveryForRender('/tmp/a.mp4'), isNull);
      expect(store.deliveryCount, 1);
    });

    test('update on an unknown id changes nothing', () {
      final store = SessionStore();
      expect(store.update('nope', (s) => s.copyWith(name: 'Ghost')), isNull);
    });
  });
}
