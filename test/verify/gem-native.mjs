// Runs the same random sequence of changes and wt commands with the gem (Ruby) and with the binary compiled by
// Spinel, in two isolated copies of a repository, and compares exit status, output and files after every
// command. It finds what the suite cannot: a result that is wrong only in the whole program, without an error.
// Usage: bun test/verify/gem-native.mjs <empty work dir> <checkout of wt> <binary> <first seed> <count>
// The last line counts the commands by exit status: without conflicts that diff and resolve worked on, a PASS
// proves little. 12 sequences take about a minute.
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const [work, repo, native, first, count] = process.argv.slice(2);
if (!count || !fs.existsSync(`${repo}/exe/wt`) || !fs.existsSync(native)) {
  console.error("usage: bun gem-native.mjs <empty work dir> <checkout of wt> <binary> <first seed> <count>");
  process.exit(64);
}
const ruby = spawnSync("mise", ["which", "ruby"], { cwd: repo, encoding: "utf8" }).stdout.trim();
const git = spawnSync("which", ["git"], { encoding: "utf8" }).stdout.trim();
const unison = spawnSync("which", ["unison"], { encoding: "utf8" }).stdout.trim();
// The binary runs without Ruby in the PATH. The first directory holds the wt of the copy, for the hook
// post-checkout: next to Ruby there may be an installed one.
const pathOf = (...programs) => programs.map((p) => path.dirname(p)).join(":");
const PATHS = { ruby: pathOf(ruby, git, unison), native: pathOf(git, unison) };
const COMMANDS = {
  ruby: [ruby, "-I", `${repo}/lib`, `${repo}/exe/wt`],
  native: [native],
};

function random(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const NAMES = ["CLAUDE.md", "handoff.md", "memory/a.md", "memory/\u00e8 \u00f1.md", "memory/sub/b.json", "memory/c.yml",
  "memory/-x.md", "memory/sub/deep/d.txt", "memory/in\xe9.md", "memory/NEW PATH.md"];
const bytesOf = (name) => name.includes("in\xe9") ? Buffer.from(name, "latin1") : Buffer.from(name, "utf8");
const LINES = { ".json": ['{"a": 1}\n', '{"a": 1,\n "b": 2}\n', '{"a": 1, "a": 2}\n', "{\n"], ".yml": ["a: 1\n", "a: 1\nday: 2026-12-15\n", "a: [\n", "a: 1\n---\nb: 2\n"] };

function content(rnd, name) {
  const special = LINES[path.extname(name)];
  if (special) return special[Math.floor(rnd() * special.length)];
  if (rnd() < 0.05) return "bin\0ary\n";
  return Array.from({ length: 5 }, (_, i) => `line ${i} ${rnd() < 0.3 ? Math.floor(rnd() * 3) : "x"}\n`).join("");
}

function plan(seed) {
  const rnd = random(seed);
  const pick = (list) => list[Math.floor(rnd() * list.length)];
  const steps = [["wt", "main", ["init"]]];
  const sides = ["main", "w \u00f1", "w2"];
  for (let i = 0; i < 26; i++) {
    const r = rnd();
    const side = pick(sides);
    const name = pick(NAMES);
    if (r < 0.18) steps.push(["write", side, name, content(rnd, name)]);
    else if (r < 0.34) {
      steps.push(["write", "main", name, content(rnd, name)], ["write", pick(sides.slice(1)), name, content(rnd, name)]);
      if (rnd() < 0.7) steps.push(["wt", "main", ["sync", "--all"]]);
    } else if (r < 0.40) steps.push(["delete", side, name]);
    else if (r < 0.43) steps.push(["chmod", side, name, pick([0o600, 0o644, 0o755])]);
    else if (r < 0.45) steps.push(["symlink", side, name, "target"]);
    else if (r < 0.62) steps.push(["wt", side, pick([["sync", "--all"], ["sync"], ["sync", "--all", "--dry-run"], ["sync", "--all", "--json"]])]);
    else if (r < 0.80) steps.push(["wt", side, pick([["status"], ["status", "--json"], ["conflicts", "--all"], ["conflicts", "--json"], ["list"], ["list", "--json"], ["log"], ["log", name], ["doctor"], ["config", "show"], ["compact"]])]);
    else if (r < 0.84) steps.push(["open", "main", "diff", rnd()]);
    else if (r < 0.92) steps.push(["open", "main", pick(["--root", "--local", "--apply", "--manual"]), rnd()]);
    else if (r < 0.95) steps.push(["wt", side, pick([["track", "notes/\u00e0"], ["untrack", "handoff.md"], ["track", "memory/sub"], ["untrack", "nothing"]])]);
    else if (r < 0.98) steps.push(["hook", side, pick(["stop", "pre-tool-use"])]);
    else steps.push(["attach", pick(sides.slice(1))]);
  }
  steps.push(["wt", "main", ["sync", "--all"]], ["wt", "main", ["status", "--json"]], ["remove", "w2"]);
  return steps;
}

function setup(root, engine) {
  fs.mkdirSync(`${root}/home`, { recursive: true });
  const env = { HOME: `${root}/home`, PATH: `${root}/bin:${PATHS[engine]}`, LC_ALL: "C", GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", UNISON: `${root}/unison`,
    GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t",
    GIT_AUTHOR_DATE: "2026-01-01T00:00:00Z", GIT_COMMITTER_DATE: "2026-01-01T00:00:00Z" };
  fs.mkdirSync(env.UNISON);
  fs.mkdirSync(`${root}/bin`);
  fs.writeFileSync(`${root}/bin/wt`, `#!/bin/sh\nexec ${COMMANDS[engine].map((word) => `'${word}'`).join(" ")} "$@"\n`, { mode: 0o755 });
  const run = (...args) => {
    const done = spawnSync(git, args, { env, encoding: "utf8" });
    if (done.status !== 0) throw new Error(`git ${args.join(" ")}: ${done.stderr}`);
  };
  run("init", "-q", "-b", "master", `${root}/main`);
  run("-C", `${root}/main`, "commit", "-q", "--allow-empty", "-m", "x");
  return { root, env, run, dirs: { main: `${root}/main`, "w \u00f1": `${root}/w \u00f1`, w2: `${root}/w2` } };
}

const full = (scene, side, name) => Buffer.concat([Buffer.from(`${scene.dirs[side]}/`), bytesOf(name)]);

function snapshot(dir) {
  const found = [];
  const walk = (at, relative) => {
    let names;
    try { names = fs.readdirSync(at, { encoding: "buffer" }); } catch { return; }
    for (const name of names.sort(Buffer.compare)) {
      if (relative === "" && name.toString() === ".git") continue;
      const file = Buffer.concat([at, Buffer.from("/"), name]);
      const label = `${relative}${name.toString("latin1")}`;
      const stat = fs.lstatSync(file);
      const mode = (stat.mode & 0o7777).toString(8);
      if (stat.isSymbolicLink()) found.push(`${label} -> ${fs.readlinkSync(file)}`);
      else if (stat.isDirectory()) { found.push(`${label}/ ${mode}`); walk(file, `${label}/`); }
      else found.push(`${label} ${mode} ${fs.readFileSync(file).toString("latin1")}`);
    }
  };
  walk(Buffer.from(dir), "");
  return found.join("\n");
}

// The ids are random and order what has the same second: ids lose their value and the order is not compared.
function normal(buffer, root) {
  const text = buffer.toString("latin1")
    .replaceAll(Buffer.from(root).toString("latin1"), "ROOT")
    .replace(/\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ|\d{8}T\d{6}Z/g, "<time>")
    .replace(/\bc-[0-9a-f]{8}\b/g, "<conflict>")
    .replace(/\b[0-9a-f]{16}\b/g, "<pair>")
    .replace(/\d+ KB/g, "<size>")
    .replace(/^.*\.rb:\d+:in [`\x27][^\x27]*\x27: /gm, "TRACE ")
    .replace(/^\tfrom .*\n?/gm, "")
    .replace(/ruby: \d+\.\d+\.\d+|"message":"4\.0\.\d+"/g, "ruby")
    .replace(/ok +wt: .*|warning +wt: .*|failed +wt: .*/g, "wt line");
  const canonical = (value) => Array.isArray(value) ? value.map(canonical).sort((a, b) => (JSON.stringify(a) < JSON.stringify(b) ? -1 : 1))
    : value && typeof value === "object" ? Object.fromEntries(Object.entries(value).map(([k, v]) => [k, canonical(v)])) : value;
  return text.split("\n").map((line) => { try { return line.startsWith("{") ? JSON.stringify(canonical(JSON.parse(line))) : line; } catch { return line; } }).sort().join("\n");
}

function wt(scene, engine, side, args, input = "") {
  const [program, ...before] = COMMANDS[engine];
  const done = spawnSync(program, [...before, ...args], { cwd: scene.dirs[side], env: scene.env, input, timeout: 60000 });
  return { code: done.status ?? `signal ${done.signal}`, out: done.stdout, err: done.stderr };
}

// Bun passes arguments as UTF-8: the name that is not UTF-8 goes through sh and printf.
function wtNamed(scene, engine, side, args, name) {
  if (!name.includes("in\xe9")) return wt(scene, engine, side, [...args.slice(0, 1), name, ...args.slice(1)]);
  const script = 'n=$(printf "memory/in\\351.md"); a=$1; shift; b=$1; shift; if [ -n "$b" ]; then exec "$@" "$a" "$n" "$b"; else exec "$@" "$a" "$n"; fi';
  const done = spawnSync("/bin/sh", ["-c", script, "sh", args[0], args[1] ?? "", ...COMMANDS[engine]], { cwd: scene.dirs[side], env: scene.env, timeout: 60000 });
  return { code: done.status ?? `signal ${done.signal}`, out: done.stdout, err: done.stderr };
}

// A command on one of the open conflicts: diff, or --manual and then the action. sh makes the bytes of the name.
function onConflict(scene, engine, action, choice) {
  let open;
  try { open = JSON.parse(wt(scene, engine, "main", ["conflicts", "--all", "--json"]).out.toString("utf8")).conflicts; } catch { return null; }
  if (!open?.length) return null;
  const key = (entry) => `${path.basename(entry.worktree)} ${entry.path}`;
  const one = open.sort((a, b) => (key(a) < key(b) ? -1 : 1))[Math.floor(choice * open.length)];
  const name = one.path.startsWith("memory/in") ? "memory/in\xe9.md" : one.path;
  const merged = `${scene.root}/merged`;
  fs.writeFileSync(merged, name.endsWith(".json") ? '{"m": 1}\n' : "merged: 1\n");
  const resolve = action === "--apply" ? '--apply "$MERGED"' : action;
  const lines = action === "diff" ? ["diff"] : action === "--manual" ? ["resolve --manual"] : ["resolve --manual", `resolve ${resolve}`];
  const script = `tree=$1; shift; name=$(printf "%b" "$NAME"); ${lines.map((line) => `"$@" ${line} --worktree "$tree" -- "$name"; echo "exit $?"`).join("; ")}`;
  const escaped = [...bytesOf(name)].map((byte) => `\\0${byte.toString(8).padStart(3, "0")}`).join("");
  const done = spawnSync("/bin/sh", ["-c", script, "sh", one.worktree, ...COMMANDS[engine]],
    { cwd: scene.dirs.main, env: { ...scene.env, NAME: escaped, MERGED: merged }, timeout: 60000 });
  return { code: done.status ?? `signal ${done.signal}`, out: done.stdout, err: done.stderr };
}

function step(scene, engine, [kind, side, ...rest]) {
  if (kind === "open") return onConflict(scene, engine, rest[0], rest[1]);
  try {
    switch (kind) {
      case "write": { const file = full(scene, side, rest[0]); fs.mkdirSync(path.dirname(file.toString("latin1")) && Buffer.from(file.subarray(0, file.lastIndexOf(47))), { recursive: true }); fs.writeFileSync(file, rest[1]); return null; }
      case "delete": fs.rmSync(full(scene, side, rest[0]), { force: true }); return null;
      case "chmod": fs.chmodSync(full(scene, side, rest[0]), rest[1]); return null;
      case "symlink": fs.rmSync(full(scene, side, rest[0]), { force: true }); fs.symlinkSync(rest[1], full(scene, side, rest[0])); return null;
    }
  } catch { return null; }
  if (kind === "wt") return rest[0].length === 2 && ["diff", "log"].includes(rest[0][0]) ? wtNamed(scene, engine, side, [rest[0][0]], rest[0][1]) : wt(scene, engine, side, rest[0]);
  if (kind === "attach") return wt(scene, engine, "main", ["attach", scene.dirs[side]]);
  if (kind === "remove") return wt(scene, engine, "main", ["remove", scene.dirs[side]]);
  if (kind === "hook") {
    const input = rest[0] === "stop" ? { hook_event_name: "Stop", session_id: "s1", cwd: scene.dirs[side], stop_hook_active: false }
      : { hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command: `git worktree remove "${scene.dirs["w \u00f1"]}"` }, cwd: scene.dirs[side] };
    return wt(scene, engine, side, ["hook", rest[0]], JSON.stringify(input));
  }
  throw new Error(kind);
}

let commands = 0;
const tally = {};
let differences = 0;
const from = Number(first);
console.log(`start: seeds ${from}..${from + Number(count) - 1}, ruby ${ruby}`);
for (let seed = from; seed < from + Number(count); seed++) {
  const scenes = {};
  for (const engine of ["ruby", "native"]) {
    scenes[engine] = setup(`${work}/${seed}/${engine === "ruby" ? "r" : "n"}`, engine);
  }
  const steps = plan(seed);
  steps.splice(1, 0, ["worktrees"]);
  let index = 0;
  for (const one of steps) {
    index++;
    if (one[0] === "worktrees") {
      for (const scene of Object.values(scenes)) for (const side of ["w \u00f1", "w2"]) scene.run("-C", scene.dirs.main, "worktree", "add", "-q", "--detach", scene.dirs[side]);
      continue;
    }
    const results = {};
    for (const engine of ["ruby", "native"]) {
      const scene = scenes[engine];
      const done = step(scene, engine, one);
      results[engine] = done && { code: String(done.code), out: normal(done.out, scene.root), err: normal(done.err, scene.root),
        files: Object.values(scene.dirs).map(snapshot).join("\n====\n") };
    }
    if (!results.ruby) continue;
    commands++;
    tally[`${one[0]} ${Array.isArray(one[2]) ? one[2][0] : ""} exit ${results.ruby.code}`] = (tally[`${one[0]} ${Array.isArray(one[2]) ? one[2][0] : ""} exit ${results.ruby.code}`] ?? 0) + 1;
    const label = one[0] === "open" ? `${one[2]} ${(results.ruby.out.match(/exit \d+/g) ?? []).join(" ")}` : "";
    if (label) tally[label] = (tally[label] ?? 0) + 1;
    const wrong = ["code", "out", "err", "files"].filter((key) => results.ruby[key] !== results.native[key]);
    if (wrong.length > 0) {
      differences++;
      console.log(`DIFFERENT seed ${seed} step ${index} ${JSON.stringify(one)}: ${wrong.join(", ")}`);
      for (const key of wrong) {
        const a = results.ruby[key].split("\n");
        const b = results.native[key].split("\n");
        const at = a.findIndex((line, i) => line !== b[i]);
        console.log(`  ${key} ruby:   ${JSON.stringify(a[at === -1 ? a.length : at])?.slice(0, 400)}`);
        console.log(`  ${key} native: ${JSON.stringify(b[at === -1 ? a.length : at])?.slice(0, 400)}`);
      }
      break; // the two copies may no longer be the same
    }
  }
  fs.rmSync(`${work}/${seed}`, { recursive: true, force: true });
}
console.log(`${differences === 0 ? "PASS" : "FAIL"}: ${count} sequences, ${commands} commands compared, ${differences} sequences differ`);
console.log(Object.entries(tally).sort().map(([k, n]) => `${k}: ${n}`).join("; "));
process.exit(differences === 0 ? 0 : 1);
