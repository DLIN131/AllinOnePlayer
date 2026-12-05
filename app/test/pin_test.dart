// 開啟密碼：電視第一次開 App 設定、解鎖、忘記密碼用救援碼重設、略過。
//   flutter test test/pin_test.dart
// 加 SHOTS=1 FONT=<中文字型> OUT=<資料夾> 會把電視的密碼畫面存成 PNG。
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:allinoneplayer/core/native.dart';
import 'package:allinoneplayer/core/pin_lock.dart';
import 'package:allinoneplayer/core/store.dart';
import 'package:allinoneplayer/ui/app.dart';
import 'package:allinoneplayer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final env = Platform.environment;
final shots = env['SHOTS'] == '1';

void main() {
  setUpAll(() async {
    if (!shots) return;
    final font = FontLoader('NotoSansTC')..addFont(File(env['FONT']!).readAsBytes().then((b) => ByteData.view(b.buffer)));
    await font.load();
    final cache = env['PUB_CACHE'] ?? '${env['HOME']}/.pub-cache';
    final dir = Directory('$cache/hosted/pub.dev').listSync().whereType<Directory>().where((d) => d.path.contains('lucide_icons_flutter-4')).last;
    final icons = FontLoader('packages/lucide_icons_flutter/Lucide')..addFont(File('${dir.path}/assets/lucide.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
    await icons.load();
    Directory(env['OUT']!).createSync(recursive: true);
  });

  final rootKey = GlobalKey();
  var run = 0;

  Future<void> start(WidgetTester t, {required bool tv}) async {
    Ui.tv = tv;
    Native.info = DeviceInfo.fake(isTv: tv);
    t.view.physicalSize = tv ? const Size(1920, 1080) : const Size(1080, 2340);
    t.view.devicePixelRatio = tv ? 2 : 2.625;
    // 換一個 key ＝ 重開 App
    run++;
    await t.pumpWidget(RepaintBoundary(
      key: rootKey,
      child: MaterialApp(
        key: ValueKey(run),
        theme: buildTheme(fontFamily: shots ? 'NotoSansTC' : null),
        home: const Root(home: Scaffold(body: Text('HOME'))),
      ),
    ));
    await t.pumpAndSettle();
  }

  Future<void> shot(WidgetTester t, String name) async {
    if (!shots) return;
    final b = rootKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final png = await t.runAsync(() async {
      final img = await b.toImage(pixelRatio: 1);
      return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    });
    File('${env['OUT']}/$name.png').writeAsBytesSync(png!);
  }

  /// 用遙控器的數字鍵輸入
  Future<void> type(WidgetTester t, String digits) async {
    for (final d in digits.split('')) {
      await t.sendKeyEvent(LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + int.parse(d)));
    }
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
  }

  String focused() => FocusManager.instance.primaryFocus?.debugLabel ?? '';

  /// 救援碼對話框：讀出救援碼後按「記下了」
  Future<String> takeCode(WidgetTester t) async {
    expect(find.text('救援碼'), findsOneWidget);
    final text = t.widgetList<Text>(find.byType(Text)).map((w) => w.data ?? '').firstWhere((s) => RegExp(r'^\d{4} \d{4}$').hasMatch(s));
    await t.tap(find.text('記下了'));
    await t.pumpAndSettle();
    return text.replaceAll(' ', '');
  }

  setUp(() => Store.instance.setRaw('pin', null));

  testWidgets('電視第一次開 App：設定密碼、重開要輸入、忘記密碼用救援碼重設', (t) async {
    await start(t, tv: true);
    expect(find.text('HOME'), findsNothing);
    expect(find.text('設定開啟密碼'), findsOneWidget);
    expect(focused(), 'pin-5');
    await shot(t, 'tv_pin_first_run');

    // 兩次不一樣 → 重來
    await type(t, '1234');
    expect(find.text('再輸入一次'), findsOneWidget);
    expect(focused(), 'pin-5');
    await type(t, '9999');
    expect(find.text('兩次輸入的不一樣，請重新設定'), findsOneWidget);

    await type(t, '1234');
    await type(t, '1234');
    await shot(t, 'tv_pin_code');
    final code = await takeCode(t);
    expect(find.text('HOME'), findsOneWidget);
    expect(PinLock.enabled, isTrue);
    expect(PinLock.check('1234'), isTrue);

    // 重開 App：要輸入密碼
    await start(t, tv: true);
    expect(find.text('HOME'), findsNothing);
    expect(find.text('輸入密碼'), findsOneWidget);
    await type(t, '0000');
    expect(find.text('密碼不對（還可以試 4 次）'), findsOneWidget);
    await shot(t, 'tv_pin_gate');

    // 返回鍵不能跳過密碼畫面
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('輸入密碼'), findsOneWidget);

    // 忘記密碼 → 救援碼 → 設定新密碼
    await t.tap(find.text('忘記密碼？'));
    await t.pumpAndSettle();
    expect(find.text('忘記密碼'), findsOneWidget);
    await shot(t, 'tv_pin_forgot');
    await type(t, '00000000');
    expect(find.textContaining('救援碼不對'), findsOneWidget);
    await type(t, code);
    expect(find.text('設定新密碼'), findsOneWidget);
    await type(t, '5678');
    await type(t, '5678');
    final code2 = await takeCode(t);
    expect(code2, isNot(code));
    expect(find.text('HOME'), findsOneWidget);
    expect(PinLock.check('5678'), isTrue);
    expect(PinLock.check('1234'), isFalse);
    expect(PinLock.checkRecovery(code), isFalse); // 舊的救援碼作廢
    expect(PinLock.checkRecovery(code2), isTrue);

    // 重開：用新密碼解鎖
    await start(t, tv: true);
    await type(t, '5678');
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('電視第一次開 App 可以先不要設定，之後不再問', (t) async {
    await start(t, tv: true);
    await t.tap(find.text('先不要，之後再設定'));
    await t.pumpAndSettle();
    expect(find.text('HOME'), findsOneWidget);
    expect(PinLock.enabled, isFalse);

    await start(t, tv: true);
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('手機第一次開 App 不會要求設定密碼', (t) async {
    await start(t, tv: false);
    expect(find.text('HOME'), findsOneWidget);
  });

  tearDown(() => Ui.tv = false);
}
