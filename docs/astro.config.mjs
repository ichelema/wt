import starlight from '@astrojs/starlight';
import { defineConfig } from 'astro/config';

import { nightfox } from './src/themes/nightfox.mjs';

export default defineConfig({
  site: 'https://ichelema.github.io',
  base: '/wt',
  devToolbar: { enabled: false },
  integrations: [
    starlight({
      title: 'Worktree Sync',
      logo: { src: './src/assets/mark.png', alt: '' },
      favicon: '/favicon.png',
      social: [{ icon: 'github', label: 'GitHub', href: 'https://github.com/ichelema/wt' }],
      sidebar: [
        { label: 'Overview', slug: 'index' },
        {
          label: 'Install',
          link: '/#install',
          // On a phone, a link to the same page leaves the menu open above the section.
          attrs: { onclick: "document.querySelector('#starlight__sidebar:popover-open')?.hidePopover()" },
        },
        {
          label: 'Commands',
          collapsed: true,
          items: [
            { label: 'wt init', slug: 'commands/init' },
            { label: 'wt doctor', slug: 'commands/doctor' },
            { label: 'wt hooks', slug: 'commands/hooks' },
            { label: 'wt config', slug: 'commands/config' },
            { label: 'wt tracked', slug: 'commands/tracked' },
            { label: 'wt track', slug: 'commands/track' },
            { label: 'wt untrack', slug: 'commands/untrack' },
            { label: 'wt sync', slug: 'commands/sync' },
            { label: 'wt status', slug: 'commands/status' },
            { label: 'wt attach', slug: 'commands/attach' },
            { label: 'wt list', slug: 'commands/list' },
            { label: 'wt remove', slug: 'commands/remove' },
            { label: 'wt conflicts', slug: 'commands/conflicts' },
            { label: 'wt diff', slug: 'commands/diff' },
            { label: 'wt resolve', slug: 'commands/resolve' },
            { label: 'wt log', slug: 'commands/log' },
            { label: 'wt compact', slug: 'commands/compact' },
            { label: 'wt prune', slug: 'commands/prune' },
          ],
        },
        { label: 'Configuration', slug: 'configuration' },
        { label: 'Conflicts', slug: 'conflicts' },
        { label: 'Hooks', slug: 'hooks' },
        { label: 'Exit codes', slug: 'exit-codes' },
        { label: 'Benchmarks', slug: 'benchmarks' },
      ],
      tableOfContents: false,
      pagination: false,
      customCss: ['./src/styles/custom.css'],
      components: {
        PageTitle: './src/components/PageTitle.astro',
        ThemeProvider: './src/components/Empty.astro',
        ThemeSelect: './src/components/Empty.astro',
      },
      expressiveCode: {
        defaultProps: { frame: 'code' },
        themes: [nightfox],
        useStarlightUiThemeColors: false,
        styleOverrides: {
          borderRadius: '0',
          codeFontFamily: 'var(--sl-font-mono)',
          frames: { frameBoxShadowCssValue: 'none' },
        },
      },
    }),
  ],
});
