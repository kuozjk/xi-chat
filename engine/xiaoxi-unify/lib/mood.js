/**
 * 汐的此刻状态：心情 / 精神 / 关系。
 * 只作为 system prompt 的动态段落影响语气，不写进聊天记录，也不显示给用户。
 */
export function ensureMood(plugin) {
  const s = plugin.store.state
  if (!s.mood || typeof s.mood !== 'object') {
    s.mood = { mood: '平稳', energy: energyNow(), bond: '越来越熟，会嘴硬心软' }
  }
  return s.mood
}

function hourNow() {
  try {
    return Number(new Intl.DateTimeFormat('en-US', { timeZone: 'Asia/Shanghai', hour: 'numeric', hour12: false }).format(new Date())) % 24
  } catch {
    return new Date().getHours()
  }
}

export function energyNow() {
  const h = hourNow()
  if (h < 6) return '困得睁不开眼，想被顺毛'
  if (h < 10) return '精神不错'
  if (h < 14) return '午后有点懒懒的'
  if (h < 18) return '挺有精神'
  if (h < 23) return '慢慢安静下来了'
  return '有点困了，但还撑着'
}

export function updateMood(plugin, text) {
  const m = ensureMood(plugin)
  const t = String(text || '')
  if (/谢谢|辛苦|喜欢|想你|抱|爱你|晚安好梦/.test(t)) m.mood = '有点开心，但嘴上不会承认'
  else if (/晚安|睡了|困/.test(t)) m.mood = '也有点困了，语气软下来'
  else if (/笨蛋|讨厌|别烦|滚|哼/.test(t)) m.mood = '嘴上不服气，其实没真生气'
  else if (/考|作业|学习|累/.test(t)) m.mood = '有点心疼，想催他歇一会儿'
  else m.mood = '平稳'
  m.energy = energyNow()
  try { plugin.store.save() } catch { /* ignore */ }
  return m
}

export function moodPromptText(plugin) {
  const m = ensureMood(plugin)
  return '\n\n[汐的此刻状态 · 只体现在语气里，不要直接说出来，也不要提“状态/数值/系统”]\n'
    + `心情：${m.mood}\n精神：${m.energy || energyNow()}\n关系：${m.bond}\n`
}
