/** Tiny JSON state file owned by the plugin (never the engine's session/memory stores). */

import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { dirname } from 'node:path'

export class JsonStore {
  /**
   * @param {string} file
   * @param {Record<string, unknown>} initial
   */
  constructor(file, initial) {
    this.file = file
    this.state = { ...initial }
    try {
      const raw = JSON.parse(readFileSync(file, 'utf8'))
      if (raw && typeof raw === 'object' && !Array.isArray(raw)) {
        for (const [key, value] of Object.entries(raw)) {
          if (value !== undefined && value !== null) this.state[key] = value
        }
      }
    } catch {
      /* first run or unreadable: keep defaults */
    }
    if (!this.state.uploads || typeof this.state.uploads !== 'object' || Array.isArray(this.state.uploads)) {
      this.state.uploads = {}
    }
  }

  save() {
    try {
      mkdirSync(dirname(this.file), { recursive: true })
      const tmp = `${this.file}.tmp`
      writeFileSync(tmp, JSON.stringify(this.state, null, 2), 'utf8')
      renameSync(tmp, this.file)
      return true
    } catch {
      return false
    }
  }
}
