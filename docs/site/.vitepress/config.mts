import { existsSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { defineConfig, type DefaultTheme } from 'vitepress'

// The address of the repository. Change it here only: the header, the edit links and the
// home page take it from here.
export const repository = 'https://github.com/golemcloud/blood-golem'
const branch = 'main'

// Where the site is on the internet. Pictures in link previews need a full address.
const address = 'https://golemcloud.github.io/blood-golem/'

// GitHub Pages serves the site below the name of the repository.
const base = withSlashes(process.env.DOCS_BASE ?? '/blood-golem/')

// A build stops when a page of the sidebar is missing, unless this is set. Only for work in
// progress: CI never sets it. `vitepress dev` and `preview` only warn.
const allowMissing = process.env.DOCS_ALLOW_MISSING === '1' || !process.argv.includes('build')

const root = fileURLToPath(new URL('..', import.meta.url))
const blood = JSON.parse(readFileSync(new URL('./blood/blood.tmLanguage.json', import.meta.url), 'utf8'))
const lightTheme = JSON.parse(readFileSync(new URL('./highlight/light.json', import.meta.url), 'utf8'))
const darkTheme = JSON.parse(readFileSync(new URL('./highlight/dark.json', import.meta.url), 'utf8'))

/** The guide, section by section. Each name is a page below `docs/site`. */
const sections: [string, string, string[]][] = [
  ['Start', 'start', ['install', 'first-app', 'blood-in-ten-terms', 'project-layout', 'testing', 'deploy-and-update', 'troubleshooting']],
  ['Actors', 'actors', ['define', 'values', 'state-and-updates', 'configuration', 'instances', 'calling', 'scheduling', 'reflection']],
  ['Reliability', 'reliability', ['durability', 'sagas', 'retries', 'waiting-for-people']],
  ['Web', 'web', ['endpoints', 'parameters', 'auth-and-cors', 'routers', 'http-client', 'webhooks', 'websockets', 'llm']],
  ['Streams', 'streams', ['actor-streams', 'durable-streams']],
  ['Functions', 'functions', ['define', 'call', 'middleware']],
  ['Data', 'data', ['databases', 'postgres', 'mysql', 'ignite']],
  ['Host', 'host', ['files', 'storage', 'logging-and-tracing', 'quotas', 'permission-cards', 'history']],
  ['Plugins', 'plugins', ['log-processors']],
  ['Reference', 'reference', ['how-it-works', 'temporary-parts', 'compatibility', 'agent-skills']],
]

const pages = sections.flatMap(([, dir, names]) => names.map((name) => `${dir}/${name}`))
const missing = pages.filter((page) => !existsSync(`${root}/${page}.md`))
if (missing.length > 0) {
  const list = missing.map((page) => `  docs/site/${page}.md`).join('\n')
  if (!allowMissing) {
    throw new Error(`These pages of the sidebar are missing:\n${list}\nWrite them, or set DOCS_ALLOW_MISSING=1 for a build with gaps.`)
  }
  console.warn(`\nThese pages of the sidebar are missing:\n${list}\n`)
}

/** The title of a page: its first heading, or its file name. */
function titleOf(page: string): string {
  if (missing.includes(page)) return page.split('/')[1].replace(/-/g, ' ')
  const text = readFileSync(`${root}/${page}.md`, 'utf8')
  const frontmatter = text.match(/^---\n[\s\S]*?\ntitle:\s*(.+)\n[\s\S]*?---/)
  if (frontmatter) return frontmatter[1].trim().replace(/^['"]|['"]$/g, '')
  const heading = text.match(/^#\s+(.+)$/m)
  return heading ? heading[1].trim() : page
}

const sidebar: DefaultTheme.SidebarItem[] = sections.map(([text, dir, names]) => ({
  text,
  collapsed: false,
  items: names.map((name) => {
    const page = `${dir}/${name}`
    // A missing page has no link, so that nobody lands on a 404.
    return missing.includes(page) ? { text: `${titleOf(page)} (missing)` } : { text: titleOf(page), link: `/${page}` }
  }),
}))

const githubMark =
  '<svg role="img" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path fill="currentColor" d="M12 .3a12 12 0 0 0-3.8 23.4c.6.1.8-.3.8-.6v-2c-3.3.7-4-1.6-4-1.6-.6-1.4-1.4-1.8-1.4-1.8-1-.7.1-.7.1-.7 1.2.1 1.8 1.2 1.8 1.2 1 1.8 2.8 1.3 3.5 1 0-.8.4-1.3.7-1.6-2.7-.3-5.5-1.3-5.5-6 0-1.2.5-2.3 1.3-3.1-.2-.4-.6-1.6 0-3.2 0 0 1-.3 3.4 1.2a11.5 11.5 0 0 1 6 0c2.3-1.5 3.3-1.2 3.3-1.2.6 1.6.2 2.8 0 3.2.9.8 1.3 1.9 1.3 3.2 0 4.6-2.8 5.6-5.5 5.9.5.4.9 1 .9 2.2v3.3c0 .3.1.7.8.6A12 12 0 0 0 12 .3"/></svg>'

function withSlashes(path: string): string {
  return `/${path}/`.replace(/\/+/g, '/')
}

export default defineConfig({
  base,
  lang: 'en',
  title: 'Blood for Golem',
  description: 'Write durable Golem actors in the Blood programming language.',
  cleanUrls: false,
  lastUpdated: false,
  ignoreDeadLinks: allowMissing ? missing.map((page) => new RegExp(`${page}(\\.md|\\.html)?(#.*)?$`)) : false,
  head: [
    ['link', { rel: 'icon', type: 'image/svg+xml', href: `${base}mark.svg` }],
    ['meta', { name: 'theme-color', content: '#7a1a1a' }],
    ['meta', { property: 'og:title', content: 'Blood for Golem' }],
    ['meta', { property: 'og:description', content: 'Write durable Golem actors in the Blood programming language.' }],
    ['meta', { property: 'og:image', content: `${address}blood-golem.jpg` }],
    ['meta', { name: 'twitter:card', content: 'summary_large_image' }],
  ],
  markdown: {
    languages: [{ ...blood, name: 'blood', aliases: ['Blood'] }],
    theme: { light: lightTheme, dark: darkTheme },
  },
  themeConfig: {
    logo: { src: '/mark.svg', alt: '' },
    siteTitle: 'Blood for Golem',
    nav: [
      { text: 'Guide', link: '/start/install', activeMatch: '^/(start|actors|reliability|web|streams|functions|data|host|plugins)/' },
      { text: 'Reference', link: '/reference/how-it-works', activeMatch: '^/reference/' },
    ],
    sidebar: {
      '/': sidebar,
    },
    // The icon is inline: for a name such as 'github' the theme may fetch it from a CDN.
    socialLinks: [{ icon: { svg: githubMark }, link: repository, ariaLabel: 'The repository on GitHub' }],
    editLink: {
      pattern: `${repository}/edit/${branch}/docs/site/:path`,
      text: 'Change this page',
    },
    search: { provider: 'local' },
    outline: { level: [2, 3], label: 'On this page' },
    docFooter: { prev: 'Before', next: 'Next' },
    footer: {
      message: 'The Blood SDK for Golem. Blood 0.0.19, Golem 1.6.6.',
    },
  },
})
