import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/pin_lock.dart';
import '../theme.dart';
import '../widgets.dart';

/// 數字鍵盤（觸控、遙控器方向鍵＋OK、遙控器數字鍵都能用）
/// 電視：左邊說明、右邊鍵盤（960×540 一個畫面放得下，不用捲動）
class PinPad extends StatefulWidget {
  final int length;
  final String title;
  final String? message;
  final bool error;
  final ValueChanged<String> onDone;
  final Widget? footer;
  const PinPad({super.key, this.length = 4, required this.title, this.message, this.error = false, required this.onDone, this.footer});
  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String value = '';
  final _first = FocusNode(debugLabel: 'pin-5');

  @override
  void initState() {
    super.initState();
    // 電視：換步驟（例如「再輸入一次」）時遙控器的焦點要回到鍵盤上
    if (Ui.tv) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) _first.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _first.dispose();
    super.dispose();
  }

  void _add(String d) {
    if (value.length >= widget.length) return;
    setState(() => value += d);
    if (value.length == widget.length) {
      final v = value;
      Future.delayed(const Duration(milliseconds: 120), () {
        if (!mounted) return;
        setState(() => value = '');
        widget.onDone(v);
      });
    }
  }

  void _del() {
    if (value.isNotEmpty) setState(() => value = value.substring(0, value.length - 1));
  }

  KeyEventResult _key(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final l = e.logicalKey.keyLabel;
    if (RegExp(r'^\d$').hasMatch(l)) {
      _add(l);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.backspace || e.logicalKey == LogicalKeyboardKey.delete) {
      _del();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final size = Ui.tv ? 80.0 : 72.0;
    Widget key(String label, VoidCallback onTap, {FocusNode? node, IconData? icon}) => Padding(
          padding: const EdgeInsets.all(6),
          child: SizedBox(
            width: size,
            height: size,
            child: Tap(
              radius: size / 2,
              autofocus: node != null,
              focusNode: node,
              semanticLabel: icon != null ? '刪除' : label,
              onTap: onTap,
              child: Container(
                decoration: const BoxDecoration(color: C.muted, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: icon != null ? Icon(icon, size: Ui.icon) : Text(label, style: TextStyle(fontSize: Ui.title, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        );

    final info = Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(LucideIcons.lock, size: Ui.tv ? 44 : 36, color: C.accent),
      const SizedBox(height: 12),
      Text(widget.title, textAlign: TextAlign.center, style: TextStyle(fontSize: Ui.title - 2, fontWeight: FontWeight.w700)),
      if (widget.message != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: Text(widget.message!, textAlign: TextAlign.center, style: TextStyle(color: widget.error ? C.danger : C.mutedFg, fontSize: Ui.small, height: 1.5)),
        ),
      const SizedBox(height: 18),
      Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < widget.length; i++)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 7),
            width: 14,
            height: 14,
            decoration: BoxDecoration(shape: BoxShape.circle, color: i < value.length ? C.fg : Colors.transparent, border: Border.all(color: C.mutedFg, width: 2)),
          ),
      ]),
      if (Ui.tv && widget.footer != null) Padding(padding: const EdgeInsets.only(top: 20), child: widget.footer!),
    ]);

    final pad = Column(mainAxisSize: MainAxisSize.min, children: [
      for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9']])
        Row(mainAxisSize: MainAxisSize.min, children: [for (final d in row) key(d, () => _add(d), node: d == '5' ? _first : null)]),
      Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: size + 12),
        key('0', () => _add('0')),
        key('', _del, icon: LucideIcons.delete),
      ]),
    ]);

    return Focus(
      onKeyEvent: _key,
      child: Center(
        child: SingleChildScrollView(
          child: Ui.tv
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(width: 400, child: info),
                  const SizedBox(width: 48),
                  pad,
                ])
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  info,
                  const SizedBox(height: 18),
                  pad,
                  if (widget.footer != null) Padding(padding: const EdgeInsets.only(top: 12), child: widget.footer!),
                ]),
        ),
      ),
    );
  }
}

Widget _link(String text, VoidCallback onPressed, {bool autofocus = false}) =>
    TextButton(autofocus: autofocus, onPressed: onPressed, child: Text(text, style: TextStyle(color: C.mutedFg, fontSize: Ui.small)));

/// 顯示救援碼（設好密碼、重設密碼之後）
Future<void> showRecoveryCode(BuildContext context, String code) => showDialog(
      context: context,
      barrierDismissible: false,
      builder: (c) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('救援碼'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('忘記密碼時，用這組救援碼可以重設密碼：', style: TextStyle(fontSize: Ui.body, height: 1.5)),
            const SizedBox(height: 14),
            Center(
              child: Text('${code.substring(0, 4)} ${code.substring(4)}',
                  style: TextStyle(fontSize: Ui.title + 8, fontWeight: FontWeight.w800, letterSpacing: 4, fontFeatures: const [FontFeature.tabularFigures()])),
            ),
            const SizedBox(height: 14),
            Text('請抄下來或拍照存好，之後不會再顯示。', style: TextStyle(fontSize: Ui.small, color: C.mutedFg, height: 1.5)),
          ]),
          actions: [FilledButton(autofocus: true, onPressed: () => Navigator.pop(c), child: const Text('記下了'))],
        ),
      ),
    );

/// 設定新密碼：輸入兩次，一樣才存，存好後顯示新的救援碼（舊的救援碼作廢），然後呼叫 [onDone]
class PinSetup extends StatefulWidget {
  final String title;
  final String? intro;

  /// 只在第一步顯示（例如「先不要」）
  final Widget? footer;
  final VoidCallback onDone;
  const PinSetup({super.key, this.title = '設定 4 位數密碼', this.intro, this.footer, required this.onDone});
  @override
  State<PinSetup> createState() => _PinSetupState();
}

class _PinSetupState extends State<PinSetup> {
  String? first;
  String? msg;
  bool err = false;
  int step = 0; // 每換一步換一個鍵盤（清空輸入、焦點回到鍵盤）
  bool saving = false;

  void _restart({String? message, bool error = false}) => setState(() {
        first = null;
        msg = message;
        err = error;
        step++;
      });

  Future<void> _done(String v) async {
    if (saving) return;
    if (first == null) {
      setState(() {
        first = v;
        msg = null;
        err = false;
        step++;
      });
      return;
    }
    if (v != first) {
      _restart(message: '兩次輸入的不一樣，請重新設定', error: true);
      return;
    }
    saving = true;
    final code = PinLock.setPin(v);
    await showRecoveryCode(context, code);
    if (mounted) widget.onDone();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: PinPad(
          key: ValueKey(step),
          title: first == null ? widget.title : '再輸入一次',
          message: first == null ? (msg ?? widget.intro) : '確認剛剛輸入的 4 位數密碼',
          error: err,
          onDone: _done,
          footer: first == null ? widget.footer : _link('重新輸入', () => _restart()),
        ),
      );
}

/// 電視版第一次開 App：請使用者設定開啟密碼（可以略過，之後在「我的 › 開啟密碼」設定）
class PinFirstRun extends StatelessWidget {
  final VoidCallback onDone;
  const PinFirstRun({super.key, required this.onDone});

  @override
  Widget build(BuildContext context) => PinSetup(
        title: '設定開啟密碼',
        intro: '第一次使用，請設定 4 位數密碼。\n之後每次打開 App 都要輸入，避免別人看到你的內容。',
        footer: _link('先不要，之後再設定', () {
          PinLock.markAsked();
          onDone();
        }),
        onDone: onDone,
      );
}

/// 解鎖畫面。忘記密碼：輸入 8 位數救援碼 → 設定新密碼 → 顯示新的救援碼
class PinGate extends StatefulWidget {
  /// reset = 使用者是用救援碼重設了密碼才進來的
  final void Function(bool reset) onUnlocked;
  const PinGate({super.key, required this.onUnlocked});
  @override
  State<PinGate> createState() => _PinGateState();
}

enum _Stage { pin, recovery, reset }

class _PinGateState extends State<PinGate> {
  _Stage stage = _Stage.pin;
  String? msg;
  bool err = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (PinLock.lockedSeconds > 0 && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String? get lockMsg {
    final s = PinLock.lockedSeconds;
    return s > 0 ? '錯太多次了，請 $s 秒後再試' : null;
  }

  void _go(_Stage s) => setState(() {
        stage = s;
        msg = null;
        err = false;
      });

  void _wrong(String text) => setState(() {
        err = true;
        final left = PinLock.freeTries - PinLock.failures;
        msg = left > 0 ? '$text（還可以試 $left 次）' : text;
      });

  @override
  Widget build(BuildContext context) {
    if (stage == _Stage.reset) {
      return PinSetup(
        title: '設定新密碼',
        intro: '救援碼正確，請設定新的 4 位數密碼。',
        onDone: () => widget.onUnlocked(true),
      );
    }
    final recovery = stage == _Stage.recovery;
    return Scaffold(
      body: PinPad(
        key: ValueKey(stage),
        length: recovery ? 8 : 4,
        title: recovery ? '忘記密碼' : '輸入密碼',
        message: lockMsg ?? msg ?? (recovery ? '輸入設定密碼時拿到的 8 位數救援碼，\n對了就可以設定新密碼。' : null),
        error: err || lockMsg != null,
        onDone: (v) {
          if (PinLock.lockedSeconds > 0) {
            setState(() {});
          } else if (recovery) {
            if (PinLock.checkRecovery(v)) {
              _go(_Stage.reset);
            } else {
              _wrong('救援碼不對');
            }
          } else if (PinLock.check(v)) {
            widget.onUnlocked(false);
          } else {
            _wrong('密碼不對');
          }
        },
        footer: recovery
            ? Column(mainAxisSize: MainAxisSize.min, children: [
                _link('改用密碼', () => _go(_Stage.pin)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
                  child: Text(
                    '救援碼也找不到：到${Ui.tv ? '電視' : '手機'}的「設定 › 應用程式 › AllinOnePlayer › 清除資料」可以拿掉密碼，'
                    '但收藏、紀錄、登入也會一起清掉。',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: C.mutedFg, fontSize: Ui.small - 2, height: 1.5),
                  ),
                ),
              ])
            : _link('忘記密碼？', () => _go(_Stage.recovery)),
      ),
    );
  }
}

/// 設定 / 更換 / 關閉密碼
class PinSettingsPage extends StatefulWidget {
  const PinSettingsPage({super.key});
  @override
  State<PinSettingsPage> createState() => _PinSettingsPageState();
}

class _PinSettingsPageState extends State<PinSettingsPage> {
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('開啟密碼')),
        body: ListView(padding: EdgeInsets.all(Ui.gutter), children: [
          Text('開啟後，每次打開 App（或離開超過 1 分鐘再回來）都要輸入 4 位數密碼。忘記密碼時可以用 8 位數救援碼重設。',
              style: TextStyle(color: C.mutedFg, fontSize: Ui.small, height: 1.5)),
          const SizedBox(height: 16),
          if (!PinLock.enabled)
            FilledButton.icon(autofocus: true, onPressed: _setNew, icon: const Icon(LucideIcons.lock), label: const Text('設定密碼'))
          else ...[
            OutlinedButton(autofocus: true, onPressed: _setNew, child: const Text('更換密碼')),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () async {
                final r = await _verify();
                if (r == null || r || !context.mounted) return; // 重設過密碼時已經拿到新的救援碼
                await showRecoveryCode(context, PinLock.newRecoveryCode());
              },
              child: const Text('產生新的救援碼'),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () async {
                if (await _verify() == null) return;
                PinLock.disable();
                if (context.mounted) {
                  setState(() {});
                  toast(context, '已關閉開啟密碼');
                }
              },
              child: const Text('關閉密碼'),
            ),
          ],
        ]),
      );

  /// 先輸入目前的密碼。null = 沒通過；true = 用救援碼重設了密碼
  Future<bool?> _verify() => Navigator.of(context).push<bool>(MaterialPageRoute(builder: (c) => PinGate(onUnlocked: (reset) => Navigator.of(c).pop(reset))));

  Future<void> _setNew() async {
    if (PinLock.enabled) {
      final r = await _verify();
      if (r == null || !mounted) return;
      if (r) {
        setState(() {}); // 忘記密碼時已經設好新密碼了
        return;
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (c) => PinSetup(onDone: () => Navigator.of(c).pop())));
    if (mounted) setState(() {});
  }
}
