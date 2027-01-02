import 'dart:typed_data';

/// 敏感名单：系统/支付类默认拦、删不掉（原生 PhoneBridge 同一份），
/// 用户自己加的另外存。以前界面能把默认的删掉、原生却照样拦，名实不符。
const kLockedSensitiveApps = <String>[
  'com.android.settings',
  'com.eg.android.AlipayGphone',
  'com.tencent.mm',
  'com.unionpay',
  'com.icbc',
  'com.chinamworld.main',
];

/// 默认名单的人话名字：界面只显示应用名，不让用户对着包名猜。
/// 手机上真装了的以原生查到的名字为准，这里是没装/查不到时兜底。
const kLockedSensitiveAppNames = <String, String>{
  'com.android.settings': '系统设置',
  'com.eg.android.alipaygphone': '支付宝',
  'com.tencent.mm': '微信',
  'com.unionpay': '云闪付',
  'com.icbc': '中国工商银行',
  'com.chinamworld.main': '中国建设银行',
};

/// 从存量名单里剥掉默认项，只留用户自己加的（去重、小写）。
List<String> customSensitiveApps(String raw) {
  final locked = kLockedSensitiveApps.map((e) => e.toLowerCase()).toSet();
  final seen = <String>{};
  return raw
      .split(RegExp(r'[,\n，]+'))
      .map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty && !locked.contains(e) && seen.add(e))
      .toList();
}

bool isPackageName(String s) =>
    RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$').hasMatch(s);

/// 手机上装着的一个应用（原生 PackageManager 查回来点选用的）。
class InstalledAppInfo {
  final String name;
  final String packageName;
  final Uint8List? iconPng;
  const InstalledAppInfo({
    required this.name,
    required this.packageName,
    this.iconPng,
  });

  /// 名单里存/比对用的小写包名（原生拦截也是小写比对）。
  String get key => packageName.toLowerCase();
}

/// 解析原生 installedApps 的返回：坏行跳过、同包名只留一份，
/// 按应用名排（已选的排前面由界面决定，这里只做稳定排序）。
List<InstalledAppInfo> parseInstalledApps(Object? raw) {
  if (raw is! List) return const [];
  final seen = <String>{};
  final out = <InstalledAppInfo>[];
  for (final e in raw) {
    if (e is! Map) continue;
    final pkg = (e['package'] ?? '').toString().trim();
    if (pkg.isEmpty || !seen.add(pkg.toLowerCase())) continue;
    final name = (e['name'] ?? '').toString().trim();
    final icon = e['icon'];
    out.add(InstalledAppInfo(
      name: name.isEmpty ? pkg : name,
      packageName: pkg,
      iconPng: icon is Uint8List && icon.isNotEmpty ? icon : null,
    ));
  }
  out.sort((a, b) => a.name.compareTo(b.name));
  return out;
}

/// 搜索过滤：应用名和包名都能搜（包名平时藏着，搜得到不等于显示）。
List<InstalledAppInfo> filterInstalledApps(
    List<InstalledAppInfo> apps, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return apps;
  return apps
      .where((a) =>
          a.name.toLowerCase().contains(q) ||
          a.packageName.toLowerCase().contains(q))
      .toList();
}

/// 某个包名在界面上显示什么名字：装了的用真名，默认名单用兜底名，
/// 都没有才退回包名本身（自己手动加的、已卸载的）。
String sensitiveAppDisplayName(
    String packageName, List<InstalledAppInfo> apps) {
  final key = packageName.toLowerCase();
  for (final a in apps) {
    if (a.key == key) return a.name;
  }
  return kLockedSensitiveAppNames[key] ?? packageName;
}
