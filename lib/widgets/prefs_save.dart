import 'package:flutter/material.dart';

/// 偏好保存失败明说 + 可重试。
///
/// AppPrefs / ThemeController 的 setter 没落盘会回 false 并把内存
/// 退回已落盘的值；以前很多开关直接把 setter 塞给 onChanged、
/// 不看返回值，保存失败时开关自己弹回去，用户完全不知道
/// 发生了什么，还以为改好了。所有偏好开关/选项统一走这里：
/// 失败弹提示说明还是原来的，并给「重试」再存一次。
Future<bool> savePrefOrTell(
  BuildContext context,
  Future<bool> Function() save, {
  String what = '这个设置',
}) async {
  bool ok;
  try {
    ok = await save();
  } catch (_) {
    ok = false;
  }
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('$what没存上，还是原来的'),
      action: SnackBarAction(
        label: '重试',
        onPressed: () => savePrefOrTell(context, save, what: what),
      ),
    ));
  }
  return ok;
}

/// 把返回 Future<bool> 的偏好 setter 包成开关的 onChanged。
ValueChanged<bool> prefToggle(
  BuildContext context,
  Future<bool> Function(bool) setter, {
  String what = '这个设置',
}) {
  return (v) => savePrefOrTell(context, () => setter(v), what: what);
}
