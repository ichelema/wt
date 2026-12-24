// Code theme with the palette of nightfox.nvim (https://github.com/EdenEast/nightfox.nvim).
const token = (scope, foreground, fontStyle) => ({ scope, settings: { foreground, fontStyle } });

export const nightfox = {
  name: 'nightfox',
  type: 'dark',
  colors: {
    'editor.background': '#101722',
    'editor.foreground': '#cdcecf',
  },
  tokenColors: [
    { settings: { background: '#101722', foreground: '#cdcecf' } },
    token(['comment', 'punctuation.definition.comment'], '#8390a3', 'italic'),
    token(['keyword', 'storage'], '#9d79d6'),
    token(['entity.name.function', 'support.function'], '#dbc074', 'bold'),
    token(['string', 'punctuation.definition.string'], '#81b29a'),
    token(['entity.name.tag', 'support.type.property-name'], '#719cd6'),
    token(['constant.numeric', 'constant.language', 'constant.other.option'], '#f4a261'),
    token(['variable'], '#dfdfe0'),
    token(['keyword.operator', 'punctuation'], '#aeafb0'),
  ],
};
