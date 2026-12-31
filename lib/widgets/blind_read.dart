import 'package:flutter/material.dart' as m;
import '../audio/xi_audio.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import 'tr_text.dart' as tr;

/// 盲人模式全局层：界面简单有重点——每页底部一条大按钮「朗读这一页」。
/// 点一下用手机自带声音读当前页看得见的文字，再点一下停。
/// 不靠引擎/Breeze 钥匙，离线也能读。关着时完全不占地方。
class BlindReadOverlay extends m.StatefulWidget {
  final m.Widget child;
  const BlindReadOverlay({super.key, required this.child});

  @override
  m.State<BlindReadOverlay> createState() => _BlindReadOverlayState();
}

class _BlindReadOverlayState extends m.State<BlindReadOverlay> {
  final _pageKey = m.GlobalKey();
  bool _speaking = false;

  /// 收集当前页看得见的文字（遍历页面子树，顺序即大致阅读顺序）。
  /// 不只 Text：图标按钮的 tooltip、语义标签、输入框、开关/滑杆状态、
  /// 进度、图片说明都读；后台页面（Offstage/隐藏）跳过，不串页。
  String _pageText() => collectBlindPageText(_pageKey.currentContext);

  Future<void> _toggle() async {
    if (_speaking) {
      await XiAudio.stopSystem();
      if (mounted) setState(() => _speaking = false);
      return;
    }
    final text = _pageText();
    if (text.isEmpty) {
      await XiAudio.speakSystem('这一页没有可读的文字。');
      return;
    }
    setState(() => _speaking = true);
    final ok = await XiAudio.speakSystem(text);
    if (!mounted) return;
    setState(() => _speaking = false);
    if (!ok) {
      m.ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const m.SnackBar(content: m.Text('手机朗读没成，检查文字转语音设置')));
    }
  }

  @override
  m.Widget build(m.BuildContext context) {
    return m.AnimatedBuilder(
      animation: AppPrefs.I,
      builder: (context, _) {
        final page = m.KeyedSubtree(key: _pageKey, child: widget.child);
        if (!AppPrefs.I.blindMode) return page;
        final xi = context.xi;
        final bottom = m.MediaQuery.of(context).padding.bottom;
        return m.Stack(
          children: [
            // 给大按钮预留底部空间，不挡住页面自己的按钮和输入框
            m.Padding(
              padding: m.EdgeInsets.only(bottom: 84 + bottom),
              child: page,
            ),
            m.Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 84 + bottom,
              child: m.Container(color: xi.bg),
            ),
            m.Positioned(
              left: XiSpace.lg,
              right: XiSpace.lg,
              bottom: XiSpace.md + bottom,
              child: m.Semantics(
                button: true,
                label: _speaking ? '停止朗读' : '朗读这一页',
                child: m.Material(
                  color: m.Colors.transparent,
                  child: m.InkWell(
                    onTap: _toggle,
                    borderRadius: m.BorderRadius.circular(32),
                    child: m.Container(
                      height: 64,
                      decoration: m.BoxDecoration(
                        gradient: m.LinearGradient(
                            colors: [xi.primary, xi.accent]),
                        borderRadius: m.BorderRadius.circular(32),
                      ),
                      child: m.Row(
                        mainAxisAlignment: m.MainAxisAlignment.center,
                        children: [
                          m.Icon(
                              _speaking
                                  ? m.Icons.stop_circle_outlined
                                  : m.Icons.volume_up_rounded,
                              size: 28,
                              color: xi.onMine),
                          const m.SizedBox(width: 10),
                          m.Text(_speaking ? '正在朗读，点一下停' : '朗读这一页',
                              style: m.TextStyle(
                                  fontSize: 20,
                                  fontWeight: m.FontWeight.w700,
                                  color: xi.onMine)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 朗读收集器（可测）：把当前页所有能识别的内容拼成朗读文本。
String collectBlindPageText(m.BuildContext? root) {
  if (root == null) return '';
  final texts = <String>[];
  final seen = <String>{};
  void add(String? t) {
    final v = (t ?? '').trim();
    // 语义标签常包含内层标题/副标题，已读过的不重复读
    if (v.isEmpty || texts.any((e) => e.contains(v))) return;
    if (seen.add(v)) texts.add(v);
  }

  void visit(m.Element e) {
    final w = e.widget;
    // 后台/隐藏内容不读：导航栈里压着的旧页面、隐藏面板
    if (w is m.Offstage && w.offstage) return;
    if (w is m.Visibility && !w.visible) return;
    if (w is m.Opacity && w.opacity == 0) return;
    if (w is m.ExcludeSemantics && w.excluding) return;

    if (w is tr.Text) {
      add(w.semanticsLabel ?? w.data);
    } else if (w is m.Text) {
      add(w.semanticsLabel ?? w.data);
    } else if (w is m.RichText) {
      add(w.text.toPlainText());
    } else if (w is m.Semantics) {
      final p = w.properties;
      add(p.label);
      add(p.value);
      add(p.hint);
    } else if (w is m.Tooltip) {
      add(w.message);
    } else if (w is m.IconButton) {
      add(w.tooltip);
    } else if (w is m.TextField) {
      final d = w.decoration;
      final name = d?.labelText ?? d?.hintText ?? '输入框';
      final filled = w.controller?.text.trim() ?? '';
      if (w.obscureText) {
        add('输入框：$name，内容已隐藏');
      } else {
        add(filled.isEmpty ? '输入框：$name，还没填' : '输入框：$name，已填 $filled');
      }
    } else if (w is m.Switch) {
      add(w.value ? '开关开着' : '开关关着');
    } else if (w is m.Checkbox) {
      add(w.value == true ? '已勾选' : '没勾选');
    } else if (w is m.Slider) {
      final pct = w.max == w.min
          ? 0
          : ((w.value - w.min) / (w.max - w.min) * 100).round();
      add('滑杆 $pct%');
    } else if (w is m.LinearProgressIndicator ||
        w is m.CircularProgressIndicator) {
      final v = w is m.LinearProgressIndicator
          ? w.value
          : (w as m.CircularProgressIndicator).value;
      add(v == null ? '正在加载' : '进度 ${(v * 100).round()}%');
    } else if (w is m.Image) {
      add(w.semanticLabel);
    } else if (w is m.Icon) {
      add(w.semanticLabel);
    }
    e.visitChildren(visit);
  }

  root.visitChildElements(visit);
  var joined = texts.join('。');
  if (joined.length > 1200) {
    joined = '${joined.substring(0, 1200)}。后面还有，先读到这里。';
  }
  return joined;
}
