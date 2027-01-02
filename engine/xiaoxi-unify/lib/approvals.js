/**
 * App 侧确认桥：把引擎 approval/request 转发给手机 App（SSE），
 * 等用户在 App 里点「允许这一次 / 这个聊天里都行 / 拒绝」。
 * 没有 App 连着时返回 next()，交给网页端等其它应答者。
 */
export function createApprovals() {
  return {
    pending: new Map(), // id -> { info, settle }
    autoAllow: new Map(), // sessionId -> {toolName, expiresAt} 同工具30分钟
    listeners: new Set(), // (payload) => void
    seq: 0,
    log: [], // 最近审批记录（内存，最多 100 条）
    broadcast(payload) {
      for (const fn of this.listeners) {
        try { fn(payload) } catch { /* ignore */ }
      }
    },
  }
}

function approvalInfo(req, id, sessionId) {
  return {
    id,
    sessionId,
    toolName: String(req?.toolName || ''),
    callId: req?.callId !== undefined ? String(req.callId) : null,
    reason: String(req?.reason || ''),
    displayReason: String(req?.displayReason || ''),
    createdAt: Date.now(),
  }
}

export async function handleApprovalRequest(plugin, req, next) {
  try {
    const sessionId = String(req?.agent?.session?.id || '')
    if (!sessionId) return next()
    // 不再要求 sessionId 等于 store 里绑定的那一个：多角色/多聊天时
    // 绑定值经常是上一个聊天的，审批被 next() 交给不存在的其它应答者，
    // 卡永远不出现、工具一直挂着（真机审批卡没用）。所有聊天的审批
    // 都进 pending，App 按 sessionId 过滤显示，点了按 id 定案。
    // 并行副聊天只许回话：它若试图用工具，直接拒绝，不把审批卡
    // 挂到主聊天里，也不能让副聊天偷偷干活。
    const sideIds = Object.values(plugin.store?.state?.chatSideSessionIds || {}).map(String)
    if (sideIds.includes(sessionId)) {
      plugin.approvals.log.push({ id: null, sessionId, toolName: String(req?.toolName || ''), decision: 'rejected', at: Date.now(), auto: true, reason: 'parallel-chat-no-tools', displayReason: '并行聊天只回话，不用工具' })
      if (plugin.approvals.log.length > 100) plugin.approvals.log.shift()
      return 'rejected'
    }
    const grant = plugin.approvals.autoAllow.get(sessionId)
    if (grant && grant.expiresAt > Date.now() && grant.toolName === String(req?.toolName || '')) {
      const toolName = String(req?.toolName || '')
      plugin.approvals.log.push({ id: null, sessionId, toolName, decision: 'allowed-once', at: Date.now(), auto: true, reason: String(req?.reason || ''), displayReason: String(req?.displayReason || '') })
      if (plugin.approvals.log.length > 100) plugin.approvals.log.shift()
      return 'allowed-once'
    }
    // 没有 SSE 连着也进 pending：App 会轮询 /api/approvals 拉卡，
    // 不能因为实时通道没连上就把审批交没了。5 分钟没人点自动拒。
    const id = 'ap-' + (++plugin.approvals.seq) + '-' + Date.now()
    const info = approvalInfo(req, id, sessionId)
    const outcome = await new Promise((resolve) => {
      const timer = setTimeout(() => entry.settle('rejected'), 5 * 60 * 1000)
      const onAbort = () => entry.settle('cancelled')
      const entry = {
        info,
        settled: false,
        settle(out) {
          if (entry.settled) return
          entry.settled = true
          plugin.approvals.pending.delete(id)
          plugin.approvals.log.push({ id, sessionId: info.sessionId, toolName: info.toolName, decision: out, at: Date.now(), auto: false, reason: info.reason, displayReason: info.displayReason })
          if (plugin.approvals.log.length > 100) plugin.approvals.log.shift()
          clearTimeout(timer); try { req?.signal?.removeEventListener?.('abort', onAbort) } catch { /* ignore */ }
          // 定案立刻通知 App 撤卡（超时自动拒/被停下/别处点了都一样），
          // 不然卡一直挂着像卡死。
          try { plugin.approvals.broadcast({ type: 'approval/resolved', id, sessionId: info.sessionId, decision: out }) } catch { /* ignore */ }
          resolve(out)
        },
      }
      plugin.approvals.pending.set(id, entry)
      try { req?.signal?.addEventListener?.('abort', onAbort, { once: true }) } catch { /* ignore */ }
      plugin.approvals.broadcast({ type: 'approval', approval: info })
    })
    return outcome
  } catch {
    return next()
  }
}
