import 'dart:convert';
import '../chat/model_error.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'tr_text.dart';
import 'package:flutter/services.dart';

import '../api/xi_api.dart';
import '../audio/xi_audio.dart';
import '../theme/tokens.dart';

/// 附件种类：只认 kind / mime，不靠文件名猜。
String attachmentKind(Map<String, dynamic> a) {
  final kind = (a['kind'] ?? '').toString();
  final mime = (a['mime'] ?? '').toString().toLowerCase();
  if (kind == 'voice' || mime.startsWith('audio/')) return 'voice';
  if (kind == 'image' || mime.startsWith('image/')) return 'image';
  if (kind == 'video' || mime.startsWith('video/')) return 'video';
  return 'file';
}

double attachmentDuration(Map<String, dynamic> a) =>
    (a['dur'] as num?)?.toDouble() ?? 0;

/// 语音条宽度随秒数变（像微信）：短的窄、长的宽，有上下限不溢出。
double voiceStripWidth(double seconds) {
  final s = seconds <= 0 ? 4 : seconds;
  return (96 + s * 7).clamp(110, 220).toDouble();
}

String voiceDurationLabel(double seconds) =>
    seconds > 0 ? '${seconds.round()}″' : '';

String attachmentSizeLabel(dynamic v) {
  final n = (v as num?)?.toDouble() ?? 0;
  if (n <= 0) return '';
  if (n < 1024) return '${n.round()} B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// 真语音条：点一下播放、再点停下，带秒数和波形。
/// 不是朗读按钮——播放的是这条消息本身存下来的录音/合成音频。
class VoiceStrip extends StatefulWidget {
  final Map<String, dynamic> attachment;
  final bool mine;
  const VoiceStrip({super.key, required this.attachment, this.mine = false});

  @override
  State<VoiceStrip> createState() => _VoiceStripState();
}

class _VoiceStripState extends State<VoiceStrip> {
  bool _playing = false;
  // 全应用同一时刻只播一条：新的一条开播，旧的自动停。
  static _VoiceStripState? _current;

  String get _id => (widget.attachment['id'] ?? '').toString();

  Future<void> _toggle() async {
    if (_playing) {
      await XiAudio.stop();
      if (mounted) setState(() => _playing = false);
      if (_current == this) _current = null;
      return;
    }
    if (_id.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这条语音太旧了，播不了')));
      return;
    }
    final prev = _current;
    if (prev != null && prev != this && prev.mounted) {
      prev.setState(() => prev._playing = false);
    }
    _current = this;
    setState(() => _playing = true);
    final ok = await XiAudio.play('${XiApi.base}/api/att?id=$_id',
        cookie: XiApi.I.cookie);
    if (!mounted) return;
    setState(() => _playing = false);
    if (_current == this) _current = null;
    if (!ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这条语音没播成，再点一次试试')));
    }
  }

  @override
  void dispose() {
    if (_current == this) {
      _current = null;
      XiAudio.stop();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final dur = attachmentDuration(widget.attachment);
    final fg = widget.mine ? xi.onMine : xi.primary;
    final label = voiceDurationLabel(dur);
    return Semantics(
      button: true,
      label: _playing ? '停下这条语音' : '播放语音${label.isEmpty ? '' : ' $label'}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        child: Container(
          width: voiceStripWidth(dur),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: widget.mine ? Colors.white.withValues(alpha: 0.18) : xi.soft,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
                color: widget.mine
                    ? Colors.white.withValues(alpha: 0.25)
                    : xi.line,
                width: 0.7),
          ),
          child: Row(
            children: [
              Icon(_playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                  size: 18, color: fg),
              const SizedBox(width: 6),
              Expanded(child: _Waveform(color: fg, active: _playing)),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(label,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: widget.mine ? xi.onMine : xi.muted)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Waveform extends StatelessWidget {
  final Color color;
  final bool active;
  const _Waveform({required this.color, required this.active});

  @override
  Widget build(BuildContext context) {
    const heights = [6.0, 11.0, 15.0, 9.0, 13.0, 7.0, 12.0, 8.0];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < heights.length; i++)
          Container(
            width: 3,
            height: heights[i],
            margin: const EdgeInsets.only(right: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: active ? 1 : 0.55),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    );
  }
}

/// 一组附件的统一展示：图片网格、语音条、视频/文件卡。
/// 动态和聊天共用，样子一致。
class MediaAttachments extends StatelessWidget {
  final List<Map<String, dynamic>> attachments;
  final bool mine;
  final void Function(Map<String, dynamic> attachment)? onOpenFile;
  const MediaAttachments({
    super.key,
    required this.attachments,
    this.mine = false,
    this.onOpenFile,
  });

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    final images =
        attachments.where((a) => attachmentKind(a) == 'image').toList();
    final rest =
        attachments.where((a) => attachmentKind(a) != 'image').toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (images.isNotEmpty) _ImageGrid(images: images),
        for (final a in rest)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: switch (attachmentKind(a)) {
              'voice' => VoiceStrip(attachment: a, mine: mine),
              // 视频直接内嵌看画面、点播放，不再是 MP4 文件卡
              'video' => InlineVideo(attachment: a),
              _ => _FileTile(attachment: a, mine: mine, onOpenFile: onOpenFile),
            },
          ),
      ],
    );
  }
}

class _ImageGrid extends StatelessWidget {
  final List<Map<String, dynamic>> images;
  const _ImageGrid({required this.images});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    Widget cell(Map<String, dynamic> a, double size) {
      final id = (a['id'] ?? '').toString();
      return GestureDetector(
        onTap: id.isEmpty
            ? null
            : () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => _ImageViewer(id: id),
                )),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.network(
            '${XiApi.base}/api/att?id=$id',
            headers: {'cookie': XiApi.I.cookie ?? ''},
            width: size,
            height: size,
            cacheWidth: 288, // 96 逻辑宽 ×3 倍屏，别按 600 解码
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Container(
              width: size,
              height: size,
              color: xi.soft,
              child: Icon(Icons.broken_image_outlined, color: xi.muted),
            ),
          ),
        ),
      );
    }

    if (images.length == 1) {
      final id = (images.first['id'] ?? '').toString();
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: GestureDetector(
          onTap: id.isEmpty
              ? null
              : () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => _ImageViewer(id: id),
                  )),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Image.network(
              '${XiApi.base}/api/att?id=$id',
              headers: {'cookie': XiApi.I.cookie ?? ''},
              width: 300,
              height: 300,
              cacheWidth: 800,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                width: 300,
                height: 200,
                color: xi.soft,
                child: Icon(Icons.broken_image_outlined, color: xi.muted),
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [for (final a in images.take(9)) cell(a, 96)],
      ),
    );
  }
}

class _ImageViewer extends StatelessWidget {
  final String id;
  const _ImageViewer({required this.id});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: const Text('图片')),
      body: Center(
        child: InteractiveViewer(
          maxScale: 4,
          child: Image.network(
            '${XiApi.base}/api/att?id=$id',
            headers: {'cookie': XiApi.I.cookie ?? ''},
            cacheWidth: 1600, // 全屏看也别把几千万像素原图整张解码
            loadingBuilder: (_, child, progress) => progress == null
                ? child
                : const Center(
                    child: CircularProgressIndicator(color: Colors.white)),
            errorBuilder: (_, __, ___) =>
                const Text('图片打不开', style: TextStyle(color: Colors.white70)),
          ),
        ),
      ),
    );
  }
}

String videoTimeLabel(int ms) {
  final s = (ms / 1000).floor();
  final m = s ~/ 60;
  return '$m:${(s % 60).toString().padLeft(2, '0')}';
}

/// 内嵌视频：动态/聊天里直接看到画面，点一下就在原地播，
/// 带进度条、时长、全屏。安卓走原生 VideoView 流式播放（封面帧原生抽）；
/// 非安卓/测试环境显示画面占位和播放钮，不假装在播。
class InlineVideo extends StatefulWidget {
  final Map<String, dynamic> attachment;
  final bool autoplay;
  final int startMs;
  final bool fullscreen;
  const InlineVideo({
    super.key,
    required this.attachment,
    this.autoplay = false,
    this.startMs = 0,
    this.fullscreen = false,
  });

  @override
  State<InlineVideo> createState() => _InlineVideoState();
}

class _InlineVideoState extends State<InlineVideo> {
  MethodChannel? _channel;
  bool _playing = false;
  bool _error = false;
  int _posMs = 0;
  int _durMs = 0;
  double _aspect = 16 / 9;

  String get _id => (widget.attachment['id'] ?? '').toString();
  bool get _native => !kIsWeb && Platform.isAndroid && _id.isNotEmpty;
  double get _progress =>
      _durMs > 0 ? (_posMs / _durMs).clamp(0, 1).toDouble() : 0;

  @override
  void initState() {
    super.initState();
    _playing = widget.autoplay;
    _posMs = widget.startMs;
    final d = attachmentDuration(widget.attachment);
    if (d > 0) _durMs = (d * 1000).round();
  }

  void _onCreated(int id) {
    final ch = MethodChannel('xi/video_$id');
    _channel = ch;
    ch.setMethodCallHandler((call) async {
      if (!mounted) return null;
      final args = call.arguments is Map
          ? Map<String, dynamic>.from(call.arguments as Map)
          : <String, dynamic>{};
      // 进度回调没变化就不重建：原生以前每 500ms 无条件回报，
      // 列表里每个视频都跟着 setState，滚动时纯属添乱。
      if (call.method == 'onProgress') {
        final pos = (args['positionMs'] as num?)?.toInt() ?? _posMs;
        final d = (args['durationMs'] as num?)?.toInt() ?? 0;
        final playing = args['playing'] == true;
        if (pos == _posMs && playing == _playing && (d <= 0 || d == _durMs)) {
          return null;
        }
      }
      setState(() {
        switch (call.method) {
          case 'onPoster':
            // 封面帧尺寸先定宽高比：播放器延迟到点播放才准备，
            // 卡片高度先按封面定好，点开不跳版。
            final w = (args['width'] as num?)?.toDouble() ?? 0;
            final h = (args['height'] as num?)?.toDouble() ?? 0;
            if (w > 0 && h > 0) _aspect = (w / h).clamp(0.5, 2.2).toDouble();
          case 'onPrepared':
            _durMs = (args['durationMs'] as num?)?.toInt() ?? _durMs;
            final w = (args['width'] as num?)?.toDouble() ?? 0;
            final h = (args['height'] as num?)?.toDouble() ?? 0;
            if (w > 0 && h > 0) _aspect = (w / h).clamp(0.5, 2.2).toDouble();
          case 'onProgress':
            _posMs = (args['positionMs'] as num?)?.toInt() ?? _posMs;
            final d = (args['durationMs'] as num?)?.toInt() ?? 0;
            if (d > 0) _durMs = d;
            _playing = args['playing'] == true;
          case 'onComplete':
            _playing = false;
            _posMs = _durMs;
          case 'onError':
            _error = true;
            _playing = false;
        }
      });
      return null;
    });
  }

  Future<void> _toggle() async {
    if (_error) return;
    if (!_native) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这个视频在手机上点开就能直接播')));
      return;
    }
    setState(() {
      _playing = !_playing;
    });
    try {
      await _channel?.invokeMethod(_playing ? 'play' : 'pause');
    } catch (_) {}
  }

  Future<void> _fullscreen() async {
    var pos = _posMs;
    try {
      pos = await _channel?.invokeMethod<int>('pause') ?? pos;
    } catch (_) {}
    if (!mounted) return;
    setState(() => _playing = false);
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: const Text('视频')),
        body: Center(
          child: InlineVideo(
            attachment: widget.attachment,
            autoplay: true,
            startMs: pos,
            fullscreen: true,
          ),
        ),
      ),
    ));
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final name = (widget.attachment['name'] ?? '视频').toString();
    return Semantics(
      button: true,
      label: _playing ? '暂停视频 $name' : '播放视频 $name',
      child: Container(
        constraints: BoxConstraints(maxWidth: widget.fullscreen ? 900 : 340),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: _aspect,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Colors.black),
                if (_native)
                  AndroidView(
                    viewType: 'xi/video',
                    creationParams: {
                      'url': '${XiApi.base}/api/att?id=$_id',
                      'cookie': XiApi.I.cookie ?? '',
                      'autoplay': widget.autoplay,
                      'startMs': widget.startMs,
                    },
                    creationParamsCodec: const StandardMessageCodec(),
                    onPlatformViewCreated: _onCreated,
                  )
                else
                  // 非安卓占位：深色画面 + 大播放钮，样子和真机一致
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [xi.soft, Colors.black87],
                      ),
                    ),
                    child: Icon(Icons.movie_outlined,
                        size: 44, color: Colors.white24),
                  ),
                // 点画面播放/暂停
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggle,
                  child: _playing
                      ? const SizedBox.expand()
                      : Center(
                          child: Container(
                            width: 58,
                            height: 58,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              shape: BoxShape.circle,
                              border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.7),
                                  width: 1.4),
                            ),
                            child: Icon(
                                _error
                                    ? Icons.error_outline_rounded
                                    : Icons.play_arrow_rounded,
                                size: 32,
                                color: Colors.white),
                          ),
                        ),
                ),
                if (_error)
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 34,
                    child: Text('这个视频播不了',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70, fontSize: 12)),
                  ),
                // 底部控件：进度条 + 时间 + 全屏（像微信/朋友圈视频）
                Positioned(
                  left: 10,
                  right: 6,
                  bottom: 4,
                  child: Row(children: [
                    Text(
                      _durMs > 0
                          ? '${videoTimeLabel(_posMs)} / ${videoTimeLabel(_durMs)}'
                          : '视频',
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6),
                          overlayShape:
                              const RoundSliderOverlayShape(overlayRadius: 12),
                          activeTrackColor: xi.primary,
                          inactiveTrackColor: Colors.white30,
                          thumbColor: Colors.white,
                        ),
                        child: Slider(
                          value: _progress,
                          onChanged: _durMs > 0
                              ? (v) =>
                                  setState(() => _posMs = (v * _durMs).round())
                              : null,
                          onChangeEnd: _durMs > 0
                              ? (v) => _channel?.invokeMethod(
                                  'seekTo', {'ms': (v * _durMs).round()})
                              : null,
                        ),
                      ),
                    ),
                    if (!widget.fullscreen)
                      IconButton(
                        tooltip: '全屏看',
                        visualDensity: VisualDensity.compact,
                        onPressed: _fullscreen,
                        icon: const Icon(Icons.fullscreen_rounded,
                            size: 20, color: Colors.white),
                      ),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FileTile extends StatefulWidget {
  final Map<String, dynamic> attachment;
  final bool mine;
  final void Function(Map<String, dynamic> attachment)? onOpenFile;
  const _FileTile(
      {required this.attachment, this.mine = false, this.onOpenFile});

  @override
  State<_FileTile> createState() => _FileTileState();
}

class _FileTileState extends State<_FileTile> {
  bool _busy = false;

  Future<void> _open() async {
    final a = widget.attachment;
    if (widget.onOpenFile != null) {
      widget.onOpenFile!(a);
      return;
    }
    final id = (a['id'] ?? '').toString();
    final name = (a['name'] ?? '文件').toString();
    final mime = (a['mime'] ?? 'application/octet-stream').toString();
    if (id.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await XiApi.I.attachmentBytes(id);
      final ok = await XiAudio.saveBytes(name, mime, base64Encode(bytes));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ok ? '存好了：$name，打开就能看' : '没保存')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('没打开：${humanErrorText(e, layer: '文件')}')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final a = widget.attachment;
    final isVideo = attachmentKind(a) == 'video';
    final name = (a['name'] ?? (isVideo ? '视频' : '文件')).toString();
    final size = attachmentSizeLabel(a['size'] ?? a['bytes'] ?? a['fileSize']);
    final fg = widget.mine ? xi.onMine : xi.text;
    final sub = widget.mine ? xi.onMine.withValues(alpha: 0.8) : xi.muted;
    return Semantics(
      button: true,
      label: '文件 $name，点一下打开',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _busy ? null : _open,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 260),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: widget.mine ? Colors.white.withValues(alpha: 0.18) : xi.soft,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: xi.line, width: 0.7),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                  isVideo
                      ? Icons.play_circle_outline_rounded
                      : Icons.insert_drive_file_outlined,
                  size: 22,
                  color: widget.mine ? xi.onMine : xi.primary),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: fg)),
                    Text(
                        _busy
                            ? '正在打开…'
                            : [
                                if (size.isNotEmpty) size,
                                '点一下打开',
                              ].join(' · '),
                        style: TextStyle(fontSize: 11, color: sub)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
