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
        { label: 'Commands', slug: 'commands' },
        { label: 'Configuration', slug: 'configuration' },
        { label: 'Conflicts', slug: 'conflicts' },
        { label: 'Hooks', slug: 'hooks' },
      ],
      tableOfContents: { minHeadingLevel: 2, maxHeadingLevel: 2 },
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
