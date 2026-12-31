import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../theme/app_prefs.dart';
import 'character.dart';

const kVoiceOptions = <(String, String)>[
  ('system', '手机自带'),
  ('breeze', '自然声音'),
  ('deepseek', 'DeepSeek 声音'),
  ('openai', '自定义语音'),
];

String voiceLabelOf(String voiceId) {
  for (final v in kVoiceOptions) {
    if (v.$1 == voiceId) return v.$2;
  }
  return voiceId.isEmpty ? '跟随全局设置' : voiceId;
}

/// 切换角色并同步隔离状态：人设、声音、聊天会话都切到该角色，不串话。
Future<void> switchCharacter(String id) async {
  final store = CharacterStore.I;
  if (!await store.switchTo(id)) return;
  final ch = store.profile;
  if (kVoiceOptions.any((v) => v.$1 == ch.voiceId)) {
    await AppPrefs.I.setTtsMode(ch.voiceId);
  }
  try {
    await XiAutoLogin.ensure();
    if (!XiApi.I.loggedIn) return;
    if (ch.activeSessionId.isNotEmpty) {
      await XiApi.I.setSession(ch.activeSessionId, characterId: ch.id);
    } else {
      final sid = await XiApi.I.newSession(characterId: ch.id);
      if (sid != null && sid.isNotEmpty) await store.registerSession(sid);
    }
  } catch (_) {
    // 引擎离线时本地切换照常生效，连上后聊天页会按角色会话打开
  }
}
