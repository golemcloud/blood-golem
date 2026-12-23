// The skills that `golem-blood` installs, read from `sdk/skills` when the site is built, so that
// the list on the page is always the list in the SDK.
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { defineLoader } from 'vitepress'

export interface Skill {
  name: string
  description: string
}

declare const data: Skill[]
export { data }

const folder = fileURLToPath(new URL('../../../../sdk/skills/', import.meta.url))

export default defineLoader({
  // Without the folder, a pattern could make the glob search far outside the repository.
  watch: existsSync(folder) ? [`${folder}*/SKILL.md`] : [],
  load(): Skill[] {
    if (!existsSync(folder)) return []
    return readdirSync(folder, { withFileTypes: true })
      .filter((entry) => entry.isDirectory() && existsSync(`${folder}${entry.name}/SKILL.md`))
      .map((entry) => frontmatter(readFileSync(`${folder}${entry.name}/SKILL.md`, 'utf8'), entry.name))
      .sort((a, b) => a.name.localeCompare(b.name))
  },
})

/** `name` and `description` of a skill. Both are plain or folded YAML scalars. */
function frontmatter(text: string, folderName: string): Skill {
  const head = text.match(/^---\r?\n([\s\S]*?)\r?\n---/)
  const fields: Record<string, string> = {}
  if (head) {
    const lines = head[1].split(/\r?\n/)
    for (let i = 0; i < lines.length; i++) {
      const field = lines[i].match(/^([a-z_-]+):\s*(.*)$/)
      if (!field) continue
      let value = field[2].trim()
      if (value === '>' || value === '|' || value === '>-' || value === '|-' || value === '') {
        const more: string[] = []
        while (i + 1 < lines.length && /^\s+\S/.test(lines[i + 1])) more.push(lines[++i].trim())
        value = more.join(' ')
      }
      fields[field[1]] = value.replace(/^(['"])([\s\S]*)\1$/, '$2')
    }
  }
  return { name: fields.name || folderName, description: fields.description || '' }
}
