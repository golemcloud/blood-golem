import type { Theme } from 'vitepress'
// The theme without its web fonts: the site uses the fonts of the reader's system.
import DefaultTheme from 'vitepress/theme-without-fonts'
import SkillList from './components/SkillList.vue'
import './style.css'

export default {
  extends: DefaultTheme,
  enhanceApp({ app }) {
    app.component('SkillList', SkillList)
  },
} satisfies Theme
