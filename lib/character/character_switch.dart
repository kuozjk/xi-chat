import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../chat/session_cache.dart';
import '../theme/app_prefs.dart';
import 'character.dart';

/// 只给三种大白话选择；旧数据里的 breeze 仍按自定义声音识别，不丢设置。
const kVoiceOptions = <(String, String)>[
  ('system', '手机自带 · 只能朗读'),
  ('deepseek', 'DeepSeek · 能发语音条'),
  ('openai', '自定义声音 · 能发语音条'),
];

String voiceLabelOf(String voiceId) {
  if (voiceId == 'breeze') return '自定义声音 · 能发语音条';
  for (final v in kVoiceOptions) {
    if (v.$1 == voiceId) return v.$2;
  }
  return voiceId.isEmpty ? '跟随全局设置' : '自定义声音（$voiceId）';
}

/// 角色声音标识的口径：system/breeze/deepseek 是朗读方式，
/// openai 是「用自定义服务、音色用服务里配的」，其他非空标识是
/// 自定义服务的音色名（如 alloy），朗读时走自定义服务并把音色传给引擎。
bool isCustomVoiceId(String voiceId) =>
    voiceId.isNotEmpty &&
    voiceId != 'breeze' &&
    !kVoiceOptions.any((v) => v.$1 == voiceId);

/// 该角色实际朗读方式；空标识跟随全局设置。
String ttsModeForVoiceId(String voiceId) {
  if (voiceId == 'breeze') return 'breeze';
  if (isCustomVoiceId(voiceId)) return 'openai';
  return voiceId;
}

/// 自定义音色名（要传给引擎的 voice），不是自定义时为空。
String customVoiceName(String voiceId) =>
    isCustomVoiceId(voiceId) ? voiceId : '';

/// 把角色的声音真正应用到全局朗读设置（自定义音色也算，不再被忽略）。
Future<void> applyCharacterVoice(CharacterProfile ch) async {
  final mode = ttsModeForVoiceId(ch.voiceId);
  if (mode.isNotEmpty) await AppPrefs.I.setTtsMode(mode);
}

/// 切换角色并同步隔离状态：人设、声音、聊天会话都切到该角色，不串话。
Future<void> switchCharacter(String id) async {
  final store = CharacterStore.I;
  if (!await store.switchTo(id)) return;
  final ch = store.profile;
  await applyCharacterVoice(ch);
  try {
    await XiAutoLogin.ensure();
    if (!XiApi.I.loggedIn) return;
    if (ch.activeSessionId.isNotEmpty &&
        !SessionCache.isDeleted(ch.activeSessionId)) {
      await XiApi.I.setSession(ch.activeSessionId, characterId: ch.id);
    } else {
      final sid = await XiApi.I.newSession(characterId: ch.id);
      if (sid != null && sid.isNotEmpty) await store.registerSession(sid);
    }
  } catch (_) {
    // 引擎离线时本地切换照常生效，连上后聊天页会按角色会话打开
  }
}
