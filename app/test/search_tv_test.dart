// 電視：搜尋送出後遙控器還要能操作（之前焦點整個不見，方向鍵都沒反應）。
//   flutter test test/search_tv_test.dart
import 'package:allinoneplayer/core/native.dart';
import 'package:allinoneplayer/ui/app.dart';
import 'package:allinoneplayer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('電視搜尋：送出後方向鍵可以移到結果、移回選單', (t) async {
    Ui.tv = true;
    Native.info = DeviceInfo.fake(isTv: true);
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    // 不連網：每站都回連線失敗（結果列會有「重試」按鈕可以選）
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('aio/native'), (call) async {
      if (call.method == 'fetch') throw PlatformException(code: 'x', message: '連線失敗');
      return null;
    });
    t.binding.defaultBinaryMessenger.setMockStreamHandler(const EventChannel('aio/events'), MockStreamHandler.inline(onListen: (_, _) {}));
    addTearDown(() => Ui.tv = false);

    await t.pumpWidget(MaterialApp(theme: buildTheme(), home: const Shell()));
    await t.pumpAndSettle();

    final field = find.byType(TextField);
    FocusNode? now() => FocusManager.instance.primaryFocus;
    // 現在的焦點在 f 找到的（任一個）元件裡面
    bool inside(Finder f) {
      final c = now()?.context;
      if (c == null) return false;
      final targets = f.evaluate().toSet();
      var hit = targets.contains(c);
      c.visitAncestorElements((e) => !(hit = hit || targets.contains(e)));
      return hit;
    }

    Future<void> key(LogicalKeyboardKey k, [int n = 1]) async {
      for (var i = 0; i < n; i++) {
        await t.sendKeyEvent(k);
        await t.pumpAndSettle();
      }
    }

    // 左側選單往下兩格 = 搜尋分頁
    await key(LogicalKeyboardKey.arrowDown, 2);
    expect(field, findsOneWidget);

    // 移到輸入框：上下鍵可以移出去，不會卡在裡面
    await t.tap(field);
    await t.pumpAndSettle();
    expect(inside(field), isTrue);
    await key(LogicalKeyboardKey.arrowDown);
    expect(inside(field), isFalse);
    await key(LogicalKeyboardKey.arrowUp);
    expect(inside(field), isTrue);

    // 輸入、送出
    await t.enterText(field, 'abc');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(now(), isNot(isA<FocusScopeNode>()), reason: '送出後焦點不能整個不見');
    expect(inside(field), isTrue);

    // 往下：網站篩選 → 結果
    await key(LogicalKeyboardKey.arrowDown);
    expect(inside(find.byType(FilterChip)), isTrue);
    await key(LogicalKeyboardKey.arrowDown);
    final retry = find.ancestor(of: find.text('重試', skipOffstage: false), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton), matchRoot: true);
    expect(inside(retry), isTrue);
    expect(now()!.rect.bottom, lessThanOrEqualTo(540), reason: '選到的要在畫面上');

    // 一路往下捲過每一站的結果再回來（畫面外的列在背景載完也不能讓方向鍵失效）
    await key(LogicalKeyboardKey.arrowDown, 8);
    expect(inside(retry), isTrue);
    await key(LogicalKeyboardKey.arrowUp, 8);
    expect(now(), isNot(isA<FocusScopeNode>()));

    // 往左回到選單
    await key(LogicalKeyboardKey.arrowLeft, 3);
    final rail = find.ancestor(of: find.text('AllinOne'), matching: find.byType(FocusTraversalGroup));
    expect(inside(rail), isTrue);
  });
}
