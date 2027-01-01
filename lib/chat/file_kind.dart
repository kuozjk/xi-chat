// 附件格式识别：mime 缺失/是 octet-stream 时按扩展名补，
// 让 .mov/.mkv/.webm 进视频、.ogg/.flac 进音频，不再变普通文件卡。
// 引擎 map.js 的 guessMimeFromName 与这里保持同一口径。

const _mimeByExt = <String, String>{
  '.mov': 'video/quicktime',
  '.mkv': 'video/x-matroska',
  '.webm': 'video/webm',
  '.mp4': 'video/mp4',
  '.m4v': 'video/x-m4v',
  '.avi': 'video/x-msvideo',
  '.3gp': 'video/3gpp',
  '.ogg': 'audio/ogg',
  '.oga': 'audio/ogg',
  '.opus': 'audio/opus',
  '.flac': 'audio/flac',
  '.mp3': 'audio/mpeg',
  '.wav': 'audio/wav',
  '.m4a': 'audio/mp4',
  '.aac': 'audio/aac',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.bmp': 'image/bmp',
  '.heic': 'image/heic',
  '.pdf': 'application/pdf',
  '.apk': 'application/vnd.android.package-archive',
  '.doc': 'application/msword',
  '.docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  '.xls': 'application/vnd.ms-excel',
  '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  '.ppt': 'application/vnd.ms-powerpoint',
  '.pptx':
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  '.zip': 'application/zip',
  '.txt': 'text/plain',
  '.md': 'text/markdown',
  '.json': 'application/json',
  '.csv': 'text/csv',
};

String mimeFromFileName(String name) {
  final n = name.toLowerCase();
  for (final e in _mimeByExt.entries) {
    if (n.endsWith(e.key)) return e.value;
  }
  return '';
}

/// mime 不可用（空/octet-stream）时用扩展名补；已有真 mime 不覆盖
/// （语音条的 audio/webm 不能被 .webm 误改成视频）。
String effectiveMime(String name, String mime) {
  final m = mime.split(';').first.trim().toLowerCase();
  if (m.isNotEmpty && m != 'application/octet-stream') return m;
  final guessed = mimeFromFileName(name);
  return guessed.isNotEmpty
      ? guessed
      : (m.isEmpty ? 'application/octet-stream' : m);
}

/// 按有效 mime 推 kind：video/audio/image/file（音频走语音条播放）。
String kindFromMime(String mime) {
  if (mime.startsWith('video/')) return 'video';
  if (mime.startsWith('audio/')) return 'voice';
  if (mime.startsWith('image/')) return 'image';
  return 'file';
}

/// 归一化一条附件：补 mime、按 mime 修正 kind（kind 已是 voice 的不降级）。
Map<String, dynamic> normalizeAttachment(Map<String, dynamic> a) {
  final out = Map<String, dynamic>.from(a);
  final name = (out['name'] ?? '').toString();
  final mime = effectiveMime(name, (out['mime'] ?? '').toString());
  out['mime'] = mime;
  final kind = (out['kind'] ?? '').toString();
  final derived = kindFromMime(mime);
  if (kind.isEmpty || kind == 'file' || kind == 'text') {
    out['kind'] = derived;
  } else if (derived != 'file' && kind != derived && kind != 'voice') {
    out['kind'] = derived;
  }
  return out;
}

bool isApkFile(String name, String mime) =>
    name.toLowerCase().endsWith('.apk') ||
    mime.toLowerCase() == 'application/vnd.android.package-archive';

/// 适合交给其他应用打开的类型（PDF/Office/压缩包等）。
bool isExternallyOpenable(String name, String mime) {
  final m = effectiveMime(name, mime);
  if (m == 'application/pdf' || m == 'application/zip') return true;
  if (m.startsWith('application/vnd.openxmlformats') ||
      m == 'application/msword' ||
      m == 'application/vnd.ms-excel' ||
      m == 'application/vnd.ms-powerpoint' ||
      m == 'application/rtf' ||
      m == 'application/epub+zip') {
    return true;
  }
  final n = name.toLowerCase();
  return const [
    '.pdf',
    '.doc',
    '.docx',
    '.xls',
    '.xlsx',
    '.ppt',
    '.pptx',
    '.zip',
    '.epub',
    '.rtf'
  ].any(n.endsWith);
}

/// 落盘文件名清理：去掉路径分隔与控制字符，防目录穿越。
String safeLocalFileName(String name) {
  var base = name.replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_').trim();
  base = base.replaceAll(RegExp(r'^[._]+'), '');
  if (base.isEmpty) base = 'file';
  return base.length > 120 ? base.substring(base.length - 120) : base;
}
