import 'package:flutter/material.dart';
import '../api/local_model_store.dart';
import '../api/model_provider.dart';
import 'character.dart';

/// AI娘模板选模型：绑定推荐 / 继续当前。返回 true=绑定推荐，
/// false=继续当前，null=取消。无推荐的模板直接返回 false 不弹窗。
Future<bool?> askTemplateModelChoice(
    BuildContext context, CharacterTemplate t) async {
  if (t.recommendedProviderId.isEmpty) return false;
  String current = '';
  try {
    current = (await LocalModelStore.load())?.$1.providerId ?? '';
  } catch (_) {}
  if (!context.mounted) return null;
  final already = current == t.recommendedProviderId;
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('${t.name} 用哪个模型？'),
      content: Text(already
          ? '你现在用的就是推荐的 ${t.recommendedLabel}。绑定后会切到它的默认模型；继续当前则什么都不改。'
          : '「${t.name}」的性格是照 ${t.recommendedLabel} 的风格写的。绑定推荐要去填那家的钥匙（没有可以先跳过，以后再填）；继续使用当前模型也能聊，只是性格和模型不是一家，可能会有点别扭，随时能换。'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('算了')),
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('继续使用当前模型')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('绑定推荐模型')),
      ],
    ),
  );
}

/// 真绑定：当前配置已是推荐家时切到默认模型并同步；
/// 不是同一家时返回 false，调用方打开模型页让用户填钥匙（不假装绑好）。
Future<bool> bindRecommendedModel(CharacterTemplate t) async {
  if (t.recommendedProviderId.isEmpty) return true;
  try {
    final loaded = await LocalModelStore.load();
    if (loaded == null || loaded.$1.providerId != t.recommendedProviderId) {
      return false;
    }
    final preset = providerOf(t.recommendedProviderId);
    if (preset.defaultModel.isEmpty) return false;
    final c = loaded.$1;
    c.model = preset.defaultModel;
    c.modelDisplayName = '';
    c.efforts = const [];
    c.defaultEffort = '';
    await LocalModelStore.save(c, pendingSync: true);
    final r = await LocalModelStore.syncToEngineDetailed(force: true);
    return r.$1;
  } catch (_) {
    return false;
  }
}
