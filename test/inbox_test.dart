import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/broadcast.dart';
import 'package:mehfil_app/services/inbox_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The kept copy of every broadcast, which is what the Notifications screen
/// reads. The rules worth pinning are the ones that decide whether a listener
/// sees a message twice, loses an old one, or keeps a badge that never clears.
Broadcast _msg(String id, {String title = 'Hello', String body = 'There'}) =>
    Broadcast(id: id, title: title, body: body);

void main() {
  late InboxService inbox;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    inbox = InboxService.instance;
    await inbox.clear();
  });

  test('a message is kept, unread, and counted', () async {
    await inbox.add(_msg('a1'));
    final items = await inbox.all();
    expect(items, hasLength(1));
    expect(items.first.message.title, 'Hello');
    expect(items.first.read, isFalse);
    expect(inbox.unread.value, 1);
  });

  test('newest first', () async {
    await inbox.add(_msg('a1', title: 'First'));
    await inbox.add(_msg('a2', title: 'Second'));
    final items = await inbox.all();
    expect(items.map((e) => e.message.title), ['Second', 'First']);
  });

  /// The same message reaches the app more than once BY DESIGN — the
  /// background handler records it, then a tap delivers it again. Two rows for
  /// one announcement is the bug that would cause.
  test('the same id arriving twice is one row', () async {
    await inbox.add(_msg('a1'));
    await inbox.add(_msg('a1'));
    expect(await inbox.all(), hasLength(1));
  });

  /// An older sender, or a message made by hand, has no id — it still must not
  /// double up.
  test('no id falls back to the words', () async {
    await inbox.add(_msg('', title: 'Same', body: 'Words'));
    await inbox.add(_msg('', title: 'Same', body: 'Words'));
    await inbox.add(_msg('', title: 'Other', body: 'Words'));
    expect(await inbox.all(), hasLength(2));
  });

  test('opening the screen clears the badge', () async {
    await inbox.add(_msg('a1'));
    await inbox.add(_msg('a2'));
    expect(inbox.unread.value, 2);
    await inbox.markAllRead();
    expect(inbox.unread.value, 0);
    expect((await inbox.all()).every((e) => e.read), isTrue);
  });

  /// Capped so the store cannot grow without end; the oldest go first.
  test('the oldest fall off past the cap', () async {
    for (var i = 0; i < 55; i++) {
      await inbox.add(_msg('id$i', title: 'M$i'));
    }
    final items = await inbox.all();
    expect(items, hasLength(50));
    expect(items.first.message.title, 'M54');
    expect(items.last.message.title, 'M5');
  });

  /// A half-written row must cost that row, never the whole list.
  test('a broken row is skipped, not thrown over', () async {
    SharedPreferences.setMockInitialValues({
      'mehfil.inbox.v1':
          '[{"kind":"broadcast","id":"ok","title":"Kept","body":"","imageUrl":"",'
              '"mediaUrl":"","mediaKind":"image","link":"","at":0,"read":false},'
              '{"nonsense":true}]',
    });
    final items = await InboxService.instance.all();
    expect(items, hasLength(1));
    expect(items.first.message.title, 'Kept');
  });
}
