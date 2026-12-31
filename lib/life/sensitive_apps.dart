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

/// 从存量名单里剥掉默认项，只留用户自己加的（去重、小写）。
List<String> customSensitiveApps(String raw) {
  final locked =
      kLockedSensitiveApps.map((e) => e.toLowerCase()).toSet();
  final seen = <String>{};
  return raw
      .split(RegExp(r'[,\n，]+'))
      .map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty && !locked.contains(e) && seen.add(e))
      .toList();
}

bool isPackageName(String s) =>
    RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$').hasMatch(s);
