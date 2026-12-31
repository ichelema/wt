import data from './data/benchmarks.json';

export default data;

export const time = (ms) => {
  if (ms >= 1000) return `${(ms / 1000).toFixed(ms < 9995 ? 2 : 1)} s`;
  return `${ms.toFixed(ms < 10 ? 1 : 0)} ms`;
};

export const count = (files) => files.toLocaleString('en-US');

// The median of one operation: median('wt status', 20, 'gem')
export const median = (operation, files, program) =>
  time(data.results.find((result) => result.operation === operation && result.files === files)[program]);
