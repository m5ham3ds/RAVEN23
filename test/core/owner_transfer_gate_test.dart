import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/core/storage/owner_transfer_gate.dart';

void main() {
  group('OwnerTransferGate', () {
    test('exclusive waits for active writes and blocks new writes', () async {
      final activeWriteStarted = Completer<void>();
      final releaseActiveWrite = Completer<void>();
      final activeWrite = OwnerTransferGate.write(() async {
        activeWriteStarted.complete();
        await releaseActiveWrite.future;
      });
      await activeWriteStarted.future;

      final exclusiveStarted = Completer<void>();
      final releaseExclusive = Completer<void>();
      final exclusive = OwnerTransferGate.exclusive(() async {
        exclusiveStarted.complete();
        await releaseExclusive.future;
        return 'snapshot';
      });

      final queuedWriteStarted = Completer<void>();
      final queuedWrite = OwnerTransferGate.write(() async {
        queuedWriteStarted.complete();
        return 'mutation';
      });

      await Future<void>.delayed(Duration.zero);
      expect(exclusiveStarted.isCompleted, isFalse);
      expect(queuedWriteStarted.isCompleted, isFalse);

      releaseActiveWrite.complete();
      await activeWrite;
      await exclusiveStarted.future;
      expect(queuedWriteStarted.isCompleted, isFalse);

      releaseExclusive.complete();
      expect(await exclusive, 'snapshot');
      expect(await queuedWrite, 'mutation');
      expect(queuedWriteStarted.isCompleted, isTrue);
    });

    test('nested writes are re-entrant inside a mutation and exclusive block',
        () async {
      var mutations = 0;
      await OwnerTransferGate.write(() async {
        await OwnerTransferGate.write(() async {
          mutations++;
        });
      });
      expect(mutations, 1);

      final result = await OwnerTransferGate.exclusive(() async {
        await OwnerTransferGate.write(() async {
          await OwnerTransferGate.write(() async {
            mutations++;
          });
        });
        return mutations;
      });
      expect(result, 2);
    });

    test('failed mutations release the barrier for a later snapshot', () async {
      await expectLater(
        OwnerTransferGate.write<void>(() async {
          throw StateError('synthetic write failure');
        }),
        throwsStateError,
      );

      await expectLater(
        OwnerTransferGate.exclusive(() async => 'recovered'),
        completion('recovered'),
      );
    });

    test('failed exclusive operations release the barrier for writers', () async {
      await expectLater(
        OwnerTransferGate.exclusive<void>(() async {
          throw StateError('synthetic transfer failure');
        }),
        throwsStateError,
      );

      await expectLater(
        OwnerTransferGate.write(() async => 'writer-released'),
        completion('writer-released'),
      );
    });

    test('an active mutation cannot upgrade itself to exclusive', () async {
      await expectLater(
        OwnerTransferGate.write(() => OwnerTransferGate.exclusive(() async {
              return true;
            })),
        throwsStateError,
      );
    });
  });
}
