'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { EventEmitter } = require('node:events');
const { PassThrough } = require('node:stream');
const core = require('../lib/core');

test('buildGenerateArgs emits expected CLI flags and never contains apiKey', () => {
  const args = core.buildGenerateArgs({
    source: '/repo/path',
    outDir: 'docs/wiki',
    lang: 'zh',
    model: 'deepseek-chat',
  });
  assert.deepEqual(args, [
    'generate',
    '/repo/path',
    '--out',
    'docs/wiki',
    '--lang',
    'zh',
    '--output-format',
    'json',
    '--source-links',
    'relative',
    '--json',
    '--model',
    'deepseek-chat',
  ]);
});

test('buildGenerateArgs defaults source-links none for absolute outDir to satisfy CLI exit-2 rule', () => {
  const absOut = process.platform === 'win32' ? 'D:\\out\\wiki-abs' : '/tmp/wiki-abs';
  const args = core.buildGenerateArgs({ source: 'https://github.com/org/repo.git', outDir: absOut });
  const idx = args.indexOf('--source-links');
  assert.ok(idx > 0);
  assert.equal(args[idx + 1], 'none');
});

test('buildUpdateArgs never passes --out because CLI update fixes wiki/', () => {
  const args = core.buildUpdateArgs({ source: '/repo/path', outDir: '/other', lang: 'en' });
  assert.equal(args[0], 'update');
  assert.ok(!args.includes('--out'));
  assert.deepEqual(args.slice(0, 6), ['update', '/repo/path', '--lang', 'en', '--output-format', 'json']);
});

test('input validation rejects flag injection, control chars, bad schemes and bad token env names', () => {
  assert.throws(() => core.buildGenerateArgs({ source: '--exec=evil' }), /-/);
  assert.throws(() => core.buildGenerateArgs({ source: 'repo\ncmd' }), /控制字符/);
  assert.throws(() => core.buildGenerateArgs({ source: 'http://example.com/r.git' }), /https/);
  assert.throws(() => core.buildGenerateArgs({ source: 'ssh://git@github.com/o/r.git' }), /https/);
  assert.throws(() => core.buildGenerateArgs({ source: 'git://github.com/o/r.git' }), /https/);
  assert.equal(core.validateSource('https://github.com/o/r.git'), null);
  assert.equal(core.validateSource('/local/path'), null);
  assert.throws(() => core.buildUpdateArgs({ source: '' }), /不能为空/);
  assert.throws(() => core.buildGenerateArgs({ source: '/a', outDir: '--bad' }), /-/);
  assert.throws(() => core.buildGenerateArgs({ source: '/a', lang: 'fr' }), /zh\/en/);
  assert.throws(() => core.buildGenerateArgs({ source: '/a', maxTokens: 0 }), /整数/);
  assert.throws(() => core.buildChildEnv({}, 'BAD-NAME', 'k'), /标识符/);
  assert.equal(core.validateTokenEnv('GLM_API_KEY_2'), null);
});

test('buildChildEnv passes key via env only and does not mutate base env', () => {
  const base = { PATH: '/usr/bin', DEEPSEEK_API_KEY: 'old' };
  const env = core.buildChildEnv(base, 'GLM_API_KEY', 'secret-key-123456');
  assert.equal(env.GLM_API_KEY, 'secret-key-123456');
  assert.equal(env.PATH, '/usr/bin');
  assert.equal(base.DEEPSEEK_API_KEY, 'old');
  assert.equal(base.GLM_API_KEY, undefined);
});

test('redactSecrets masks secrets >= 4 chars in output and messages', () => {
  assert.equal(core.redactSecrets('failed key=abc123def ok', ['abc123def']), 'failed key=*** ok');
  assert.equal(core.redactSecrets('keep tiny xy', ['xy']), 'keep tiny xy');
});

test('LineSplitter handles CRLF, trailing partial lines and multi-byte UTF-8 split across chunks', () => {
  const splitter = new core.LineSplitter();
  const line1 = '{"kind":"page.done","text":"中文页面"}\r\n';
  const line2 = '{"kind":"run_finished"}';
  const buf1 = Buffer.from(line1, 'utf8');
  const buf2 = Buffer.from(line2, 'utf8');
  const idx = line1.indexOf('中');
  const bytePos = Buffer.byteLength(line1.slice(0, idx), 'utf8') + 1;
  assert.deepEqual(splitter.push(buf1.subarray(0, bytePos)), []);
  const second = splitter.push(buf1.subarray(bytePos));
  assert.equal(second.length, 1);
  assert.deepEqual(JSON.parse(second[0]), { kind: 'page.done', text: '中文页面' });
  assert.deepEqual(splitter.push(buf2.subarray(0, 10)), []);
  assert.deepEqual(splitter.push(buf2.subarray(10)), []);
  assert.deepEqual(splitter.flush(), [line2]);
  assert.deepEqual(splitter.flush(), []);
});

test('formatProgressEvent summarizes run_finished and page progress', () => {
  const info = core.formatProgressEvent({ kind: 'run_finished', exit_status: 0, pages_accepted: 8, pages_failed: 0 });
  assert.match(info.message, /8/);
  assert.equal(info.runFinished.exit_status, 0);
  assert.equal(core.formatProgressEvent({ kind: 'unknown-kind' }), null);
});

test('describeExitCode covers contract exit codes 0..8 and unknown codes', () => {
  for (const code of [0, 2, 3, 4, 5, 6, 7, 8]) {
    assert.match(core.describeExitCode(code), new RegExp(`退出码 ${code}`));
  }
  assert.match(core.describeExitCode(1), /1/);
  assert.match(core.describeExitCode(null), /无/);
});

test('runMwProcess spawns without shell, parses NDJSON events, redacts secrets in logs and stderrTail', async () => {
  const calls = [];
  const events = [];
  const logs = [];
  const spawnFn = (command, args, opts) => {
    const child = new EventEmitter();
    child.stdout = new PassThrough();
    child.stderr = new PassThrough();
    child.kill = () => {};
    calls.push({ command, args, opts });
    setImmediate(() => {
      child.stdout.write('{"kind":"generate.phase.start","payload":{"stage":"scan"}}\n');
      child.stderr.write('auth failed for super-secret-token-9876\n');
      child.emit('close', 7, null);
    });
    return child;
  };
  const res = await core.runMwProcess({
    spawnFn,
    command: 'mw',
    args: ['generate', '/r', '--json'],
    cwd: '/r',
    baseEnv: { PATH: 'x' },
    tokenEnv: 'DEEPSEEK_API_KEY',
    apiKey: 'super-secret-token-9876',
    onEvent: (e) => events.push(e),
    onLog: (line, isStderr) => logs.push([line, isStderr]),
  });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].opts.shell, false);
  assert.equal(calls[0].opts.env.DEEPSEEK_API_KEY, 'super-secret-token-9876');
  assert.equal(calls[0].args.includes('super-secret-token-9876'), false);
  assert.equal(res.code, 7);
  assert.equal(events.length, 1);
  assert.equal(events[0].kind, 'generate.phase.start');
  assert.equal(res.stderrTail.includes('super-secret-token-9876'), false);
  assert.match(res.stderrTail, /\*\*\*/);
  assert.equal(logs.some(([l]) => l.includes('super-secret-token-9876')), false);
});

test('runMwProcess handles spawn error event and synchronous throw without rejecting', async () => {
  const spawnErr = () => {
    const child = new EventEmitter();
    child.stdout = new PassThrough();
    child.stderr = new PassThrough();
    setImmediate(() => child.emit('error', new Error('spawn mw ENOENT')));
    return child;
  };
  const r1 = await core.runMwProcess({ spawnFn: spawnErr, command: 'missing-mw', args: [] });
  assert.equal(r1.code, -1);
  assert.match(r1.spawnError, /ENOENT/);

  const throwSpawn = () => {
    throw new Error('sync spawn boom');
  };
  const r2 = await core.runMwProcess({ spawnFn: throwSpawn, command: 'mw', args: [] });
  assert.equal(r2.code, -1);
  assert.match(r2.spawnError, /sync spawn boom/);
});

test('runMwProcess honours cancellation token and kills child process', async () => {
  let childRef = null;
  const spawnFn = () => {
    const child = new EventEmitter();
    child.stdout = new PassThrough();
    child.stderr = new PassThrough();
    child.kill = () => {
      setImmediate(() => child.emit('close', null, 'SIGTERM'));
    };
    childRef = child;
    return child;
  };
  let cancelCb = null;
  const cancellationToken = {
    isCancellationRequested: false,
    onCancellationRequested(cb) {
      cancelCb = cb;
      return { dispose() {} };
    },
  };
  const p = core.runMwProcess({
    spawnFn,
    command: 'mw',
    args: ['generate', '/r'],
    cancellationToken,
  });
  cancelCb();
  const res = await p;
  assert.equal(res.cancelled, true);
  assert.equal(childRef.listenerCount('close') >= 0, true);
});

test('buildSearchArgs builds zero-model CLI args and rejects bad queries/limits', () => {
  assert.deepEqual(core.buildSearchArgs({ query: ' parse toml ', limit: 5 }), [
    'search',
    'parse toml',
    '--json',
    '--limit',
    '5',
  ]);
  assert.deepEqual(core.buildSearchArgs({ query: 'alpha' }), [
    'search',
    'alpha',
    '--json',
    '--limit',
    '10',
  ]);
  assert.equal(core.buildSearchArgs({ query: 'alpha', limit: 1 }).includes('--out'), false);
  assert.equal(core.buildSearchArgs({ query: 'alpha', limit: 50 })[4], '50');
  assert.throws(() => core.buildSearchArgs({ query: '' }), /不能为空/);
  assert.throws(() => core.buildSearchArgs({ query: '   ' }), /不能为空/);
  assert.throws(() => core.buildSearchArgs({ query: '--limit' }), /-/);
  assert.throws(() => core.buildSearchArgs({ query: '-x' }), /-/);
  assert.throws(() => core.buildSearchArgs({ query: 'a\ncmd' }), /控制字符/);
  assert.throws(() => core.buildSearchArgs({ query: 'a\u0000b' }), /控制字符/);
  assert.throws(() => core.buildSearchArgs({ query: 'x'.repeat(513) }), /过长/);
  assert.throws(() => core.buildSearchArgs({ query: 'alpha', limit: 0 }), /1\.\.50/);
  assert.throws(() => core.buildSearchArgs({ query: 'alpha', limit: 51 }), /1\.\.50/);
  assert.throws(() => core.buildSearchArgs({ query: 'alpha', limit: 1.5 }), /1\.\.50/);
  assert.throws(() => core.buildSearchArgs({ query: 'alpha', limit: 'abc' }), /1\.\.50/);
  const args = core.buildSearchArgs({ query: 'alpha', limit: 10 });
  assert.equal(args.some((a) => a.includes('sk-') || a.includes('SECRET')), false);
});

test('buildSearchEnv strips model token env vars and never mutates base env', () => {
  const base = {
    PATH: '/usr/bin',
    DEEPSEEK_API_KEY: 'secret-deepseek-1234',
    ARK_API_KEY: 'secret-ark-5678',
  };
  const env = core.buildSearchEnv(base, 'ARK_API_KEY');
  assert.equal(env.PATH, '/usr/bin');
  assert.equal(env.DEEPSEEK_API_KEY, undefined);
  assert.equal(env.ARK_API_KEY, undefined);
  assert.equal(base.DEEPSEEK_API_KEY, 'secret-deepseek-1234');
  assert.equal(base.ARK_API_KEY, 'secret-ark-5678');
});

test('validateLocalDirectory accepts absolute local dirs and rejects URLs/relative/flags/control chars', () => {
  const abs = process.platform === 'win32' ? 'D:/work/acme' : '/work/acme';
  assert.equal(core.validateLocalDirectory(abs), null);
  assert.match(core.validateLocalDirectory(''), /不能为空/);
  assert.match(core.validateLocalDirectory('relative/path'), /绝对路径/);
  assert.match(core.validateLocalDirectory('--bad'), /-/);
  assert.match(core.validateLocalDirectory('https://example.com/repo.git'), /远程/);
  assert.match(core.validateLocalDirectory('git@example.com:x/y.git'), /远程/);
  assert.match(core.validateLocalDirectory('/repo\ncmd'), /控制字符/);
});

test('parseSearchOutput parses run_finished hit_details with or without symbol and handles bad output', () => {
  const line = JSON.stringify({
    kind: 'run_finished',
    command: 'search',
    query: 'alpha',
    hits: 2,
    hit_details: [
      {
        path: 'src/a.mbt',
        start_line: 3,
        end_line: 4,
        heading_path: ['Title'],
        snippet: 'pub fn alpha()',
        symbol: 'alpha',
      },
      {
        path: 'README.md',
        start_line: 1,
        end_line: 1,
        heading_path: [],
        snippet: 'intro',
      },
    ],
    index_source: 'prebuilt',
    partial: false,
    warnings: ['w1'],
  });
  const parsed = core.parseSearchOutput([line]);
  assert.equal(parsed.ok, true);
  assert.equal(parsed.query, 'alpha');
  assert.equal(parsed.hits, 2);
  assert.equal(parsed.hitDetails.length, 2);
  assert.equal(parsed.hitDetails[0].symbol, 'alpha');
  assert.equal(parsed.hitDetails[1].symbol, undefined);
  assert.equal(parsed.indexSource, 'prebuilt');
  assert.deepEqual(parsed.warnings, ['w1']);
  assert.equal(core.parseSearchOutput(line).ok, true);
  const empty = core.parseSearchOutput([]);
  assert.equal(empty.ok, false);
  assert.match(empty.error, /empty/);
  const bad = core.parseSearchOutput(['not json']);
  assert.equal(bad.ok, false);
  assert.match(bad.error, /invalid JSON/);
  const other = core.parseSearchOutput([JSON.stringify({ kind: 'page.done' })]);
  assert.equal(other.ok, false);
  assert.match(other.error, /unexpected/);
});

test('search QuickPick items show path:lines, symbol/heading and snippet safely', () => {
  const items = core.buildSearchQuickPickItems([
    {
      path: 'src/a.mbt',
      start_line: 10,
      end_line: 20,
      symbol: 'alpha',
      heading_path: ['Title', 'Setup'],
      snippet: 'pub fn alpha()\n  x + 1',
    },
    { path: 'README.md', start_line: 1, end_line: 2, snippet: 'hello' },
  ]);
  assert.equal(items[0].label, 'src/a.mbt:10-20');
  assert.match(items[0].description, /symbol=alpha/);
  assert.match(items[0].description, /heading=Title > Setup/);
  assert.match(items[0].detail, /pub fn alpha\(\) x \+ 1/);
  assert.equal(items[1].label, 'README.md:1-2');
  assert.equal(items[1].description, '');
  assert.equal(items[1].detail, 'hello');
});

test('resolveWorkspaceFile keeps result paths inside the workspace', () => {
  const root = process.platform === 'win32' ? 'D:/work/acme' : '/work/acme';
  const resolved = core.resolveWorkspaceFile(root, 'src/a.mbt');
  assert.equal(resolved, require('node:path').resolve(root, 'src', 'a.mbt'));
  for (const bad of [
    '../outside.txt',
    'src/../../outside.txt',
    '/etc/passwd',
    'C:/Windows/win.ini',
    'src\\a.mbt',
    '.moonwiki/state.json',
    '.git/config',
    './src/a.mbt',
    'src//a.mbt',
    '',
    'bad\u0000path',
  ]) {
    assert.equal(core.resolveWorkspaceFile(root, bad), null, `expected rejection: ${bad}`);
  }
});
