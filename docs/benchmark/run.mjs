// Measures the gem and the binary on the same repositories, and writes the numbers of the page Benchmarks.
// Usage: bun docs/benchmark/run.mjs <wt of the gem> <wt of the binary>
// Ruby, Git and Unison come from the PATH. It takes about 15 minutes, on a machine that does nothing else.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const OUTPUT = path.join(import.meta.dirname, '../src/data/benchmarks.json');
// Shared files, and how many times each operation runs.
const SIZES = [[20, 21], [300, 21], [5000, 11], [15000, 7]];

const [gem, binary] = process.argv.slice(2).map((file) => path.resolve(file));
if (!gem || !binary) {
  console.error('Usage: bun docs/benchmark/run.mjs <wt of the gem> <wt of the binary>');
  process.exit(2);
}
const programs = { gem, binary };
const work = fs.mkdtempSync(path.join(os.tmpdir(), 'wt-benchmark-'));
process.on('exit', () => fs.rmSync(work, { recursive: true, force: true }));

function run(command, cwd, input = '') {
  const env = { ...process.env, HOME: work, PATH: `${path.dirname(command[0])}:${process.env.PATH}`, LANG: 'C.UTF-8', GIT_CONFIG_GLOBAL: '/dev/null' };
  const start = Bun.nanoseconds();
  const done = Bun.spawnSync(command, { cwd, env, stdin: Buffer.from(input) });
  const time = (Bun.nanoseconds() - start) / 1e6;
  if (done.exitCode !== 0) throw new Error(`${command.join(' ')}: exit ${done.exitCode}\n${done.stdout}${done.stderr}`);
  return { time, text: done.stdout.toString().trim() };
}
const git = Bun.which('git');
const version = (...command) => run([Bun.which(command[0]), ...command.slice(1)], work).text.match(/\d+(\.\d+)+/)[0];

const name = (i) => `memory/${Math.floor(i / 100)}/${i}.md`;
const body = (i) => Array.from({ length: 60 }, (_, line) => `file ${i} line ${line}: some words of a note`).join('\n') + '\n';

// A repository with +files+ shared files and one linked worktree.
function scene(files) {
  const main = path.join(work, `${files}/main`), tree = path.join(work, `${files}/tree`);
  for (let i = 0; i < files; i++) {
    fs.mkdirSync(path.dirname(path.join(main, name(i))), { recursive: true });
    fs.writeFileSync(path.join(main, name(i)), body(i));
  }
  run([git, 'init', '-q'], main);
  run([git, '-c', 'user.name=wt', '-c', 'user.email=wt@localhost', 'commit', '-q', '--allow-empty', '-m', 'start'], main);
  run([binary, 'init'], main);
  run([git, '-c', 'core.hooksPath=/dev/null', 'worktree', 'add', '-q', '--detach', tree], main);
  run([binary, 'sync', '--all'], main);
  return { main, tree };
}

let turn = 0;
function edit(root, i, line, text) {
  const file = path.join(root, name(i)), lines = fs.readFileSync(file, 'utf8').split('\n');
  lines[line] = `${text} ${++turn}`;
  fs.writeFileSync(file, lines.join('\n'));
}
const merges = (count) => ({ main, tree }) => {
  for (let i = 3; i < 3 + count; i++) {
    edit(main, i, 3, 'main');
    edit(tree, i, 50, 'tree');
  }
};
const hook = (event) => ({ main }) => JSON.stringify({ hook_event_name: event, session_id: 'benchmark', cwd: main, stop_hook_active: false, tool_name: 'Bash', tool_input: { command: 'ls -la' } });

// The names are the ones that the page and the README show.
const OPERATIONS = [
  { name: 'Hook before a Bash command', args: ['hook', 'pre-tool-use'], input: hook('PreToolUse') },
  { name: 'Hook at the end of a turn', args: ['hook', 'stop'], input: hook('Stop') },
  { name: 'wt sync, one changed file', args: ['sync', '--all'], prepare: ({ tree }) => edit(tree, 1, 3, 'tree') },
  { name: 'wt sync, one merge', args: ['sync', '--all'], prepare: merges(1) },
  { name: 'wt sync, ten merges', args: ['sync', '--all'], prepare: merges(10) },
  { name: 'wt status', args: ['status'] },
];

function same({ main, tree }) {
  for (let i = 1; i < 13; i++) {
    if (!fs.readFileSync(path.join(main, name(i))).equals(fs.readFileSync(path.join(tree, name(i))))) throw new Error(`${name(i)} is not the same in the two worktrees`);
  }
}
const median = (times) => times.sort((a, b) => a - b)[Math.floor(times.length / 2)];

const versions = Object.values(programs).map((program) => run([program, 'version'], work).text);
if (versions[0] !== versions[1]) throw new Error(`two versions: ${versions.join(' and ')}`);
const results = [];
for (const [files, rounds] of SIZES) {
  const at = scene(files);
  for (const { name: operation, args, input, prepare } of OPERATIONS) {
    const times = { gem: [], binary: [] };
    // The two take turns, and the first of the two changes: a slow moment of the machine hits both.
    // The round -1 is not counted: it fills the caches.
    for (let round = -1; round < rounds; round++) {
      for (const program of round % 2 ? ['gem', 'binary'] : ['binary', 'gem']) {
        prepare?.(at);
        const { time } = run([programs[program], ...args], at.main, input?.(at));
        same(at);
        if (round >= 0) times[program].push(time);
      }
    }
    const result = { operation, files, gem: Number(median(times.gem).toFixed(1)), binary: Number(median(times.binary).toFixed(1)) };
    results.push(result);
    console.log(`${String(files).padStart(5)}  ${operation.padEnd(28)} gem ${String(result.gem).padStart(8)} ms   binary ${String(result.binary).padStart(8)} ms`);
  }
  fs.rmSync(path.join(work, String(files)), { recursive: true });
}

const data = {
  date: new Date().toISOString().slice(0, 10),
  wt: versions[0].replace('wt ', ''),
  ruby: version('ruby', '--version'),
  git: version('git', '--version'),
  unison: version('unison', '-version'),
  cpu: os.cpus()[0].model,
  cores: os.cpus().length,
  rounds: Object.fromEntries(SIZES),
  results,
};
fs.mkdirSync(path.dirname(OUTPUT), { recursive: true });
fs.writeFileSync(OUTPUT, JSON.stringify(data, null, 2) + '\n');
console.log(`PASS: ${OUTPUT}`);
