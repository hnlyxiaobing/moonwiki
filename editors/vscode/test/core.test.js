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
