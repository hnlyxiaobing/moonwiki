'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { activate, COMMAND_IDS, SECRET_KEY } = require('../extension');
const {
  makeFakeChild,
  makeMockContext,
  makeMockVscode,
  workspaceFolder,
} = require('./helpers');

const pkg = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'package.json'), 'utf8'));

function makeSpawnMock(onSpawn) {
  const calls = [];
  const spawnFn = (command, args, opts) => {
    const child = makeFakeChild(() => {
      setImmediate(() => child.emit('close', null, 'SIGTERM'));
    });
    const call = { command, args, opts, child };
    calls.push(call);
    setImmediate(() => {
      if (onSpawn) onSpawn(call);
    });
    return child;
  };
  return { spawnFn, calls };
}

function ndjsonLine(obj) {
  return JSON.stringify(obj) + '\n';
}

test('package.json and activate register the five AC-9 commands plus moonwiki.search with exact titles', () => {
  const expectedTitles = [
    ['moonwiki.generate', 'Generate Wiki'],
    ['moonwiki.update', 'Update Wiki'],
    ['moonwiki.openWiki', 'Open Wiki'],
    ['moonwiki.showCoverageReport', 'Show Coverage Report'],
    ['moonwiki.setModelApiKey', 'Set Model / API Key'],
    ['moonwiki.search', 'Search Repository'],
  ];
  assert.equal(pkg.contributes.commands.length, 6);
  for (const [command, title] of expectedTitles) {
    const found = pkg.contributes.commands.find((c) => c.command === command);
    assert.ok(found, `missing command ${command}`);
    assert.equal(found.title, title);
    assert.equal(found.category, 'MoonWiki');
    assert.ok(pkg.activationEvents.includes(`onCommand:${command}`), `missing activation event ${command}`);
  }
  const context = makeMockContext();
  const vscode = makeMockVscode();
  const res = activate(context, vscode);
  assert.deepEqual(res.commandIds, COMMAND_IDS);
  assert.deepEqual([...vscode._state.registered.keys()].sort(), COMMAND_IDS.slice().sort());
  assert.equal(context.subscriptions.length, vscode._state.disposables.length + 1);
});

test('AC-9 Generate Wiki spawns CLI with no shell, passes API key via env only, streams progress and opens SUMMARY.md', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const summaryPath = path.join('D:/work/acme', 'wiki', 'SUMMARY.md');
  const key = 'sk-test-DEEPSEEK-KEY-abcdef123456';
  const context = makeMockContext({ secrets: { [SECRET_KEY]: key } });
  const vscode = makeMockVscode({
    workspaceFolders: [ws],
    quickPicks: [
      (items) => items.find((i) => i.source === 'D:/work/acme'),
      { label: 'zh' },
    ],
    inputBoxes: ['wiki'],
    existingFiles: [summaryPath],
  });
  const { spawnFn, calls } = makeSpawnMock(({ child }) => {
    child.stdout.write(ndjsonLine({ kind: 'generate.phase.start', payload: { stage: 'scan' } }));
    child.stdout.write(ndjsonLine({ kind: 'page.done', payload: { text: 'overview.md' } }).slice(0, 10));
    child.stdout.write(ndjsonLine({ kind: 'page.done', payload: { text: 'overview.md' } }).slice(10));
    child.stdout.write(
      ndjsonLine({ kind: 'run_finished', exit_status: 0, pages_accepted: 4, pages_failed: 0 }),
    );
    child.emit('close', 0, null);
  });
  activate(context, vscode, { spawnFn, baseEnv: { PATH: 'x' } });

  const result = await vscode._state.registered.get('moonwiki.generate')();
  assert.equal(result.code, 0);
  assert.equal(calls.length, 1);
  const call = calls[0];
  assert.equal(call.command, 'mw-test');
  assert.equal(call.opts.shell, false);
  assert.equal(path.resolve(call.opts.cwd), path.resolve('D:/work/acme'));
  assert.equal(call.args[0], 'generate');
  assert.ok(call.args.includes('--json'));
  assert.equal(call.args.some((a) => a.includes(key)), false);
  assert.equal(call.opts.env.DEEPSEEK_API_KEY, key);
  assert.equal(vscode._state.errors.length, 0);
  assert.ok(vscode._state.progressOptions[0].cancellable);
  assert.ok(vscode._state.progressReports.length >= 3);
  assert.deepEqual(vscode._state.openedDocs, [path.resolve(summaryPath)]);
  assert.equal(vscode._state.shownDocs.length, 1);
  assert.ok(vscode._state.infos.some((m) => m.includes('4')));
});

test('AC-9 Update Wiki never passes --out and opens wiki/SUMMARY.md on exit 0', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const summaryPath = path.join('D:/work/acme', 'wiki', 'SUMMARY.md');
  const context = makeMockContext({ secrets: { [SECRET_KEY]: 'secret-key-value-123' } });
  const vscode = makeMockVscode({
    workspaceFolders: [ws],
    config: { outDir: 'custom-wiki' },
    quickPicks: [(items) => items.find((i) => i.source === 'D:/work/acme'), { label: 'zh' }],
    existingFiles: [summaryPath],
  });
  const { spawnFn, calls } = makeSpawnMock(({ child }) => {
    child.emit('close', 0, null);
  });
  activate(context, vscode, { spawnFn, baseEnv: {} });
  const result = await vscode._state.registered.get('moonwiki.update')();
  assert.equal(result.code, 0);
  assert.equal(calls[0].args[0], 'update');
  assert.equal(calls[0].args.includes('--out'), false);
  assert.deepEqual(vscode._state.openedDocs, [path.resolve(summaryPath)]);
  assert.equal(vscode._state.errors.length, 0);
});

test('AC-9 non-zero exit surfaces readable error via showErrorMessage with redacted stderr tail', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const key = 'sk-secret-should-never-leak-999';
  const context = makeMockContext({ secrets: { [SECRET_KEY]: key } });
  const vscode = makeMockVscode({
    workspaceFolders: [ws],
    quickPicks: [(items) => items.find((i) => i.source === 'D:/work/acme'), { label: 'zh' }],
    inputBoxes: ['wiki'],
  });
  const { spawnFn } = makeSpawnMock(({ child }) => {
    child.stderr.write(`provider rejected token ${key} with bad request\n`);
    child.emit('close', 7, null);
  });
  activate(context, vscode, { spawnFn, baseEnv: {} });
  const result = await vscode._state.registered.get('moonwiki.generate')();
  assert.equal(result.code, 7);
  assert.equal(vscode._state.openedDocs.length, 0);
  assert.equal(vscode._state.errors.length, 1);
  const errMsg = vscode._state.errors[0];
  assert.match(errMsg, /退出码 7/);
  assert.equal(errMsg.includes(key), false);
  const outputText = vscode._state.outputChannels[0].lines.join('\n');
  assert.equal(outputText.includes(key), false);
});

test('AC-9 spawn failure (binary missing) surfaces showErrorMessage and never throws', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const context = makeMockContext({ secrets: { [SECRET_KEY]: 'k-secret-1234' } });
  const vscode = makeMockVscode({
    workspaceFolders: [ws],
    quickPicks: [(items) => items.find((i) => i.source === 'D:/work/acme'), { label: 'zh' }],
    inputBoxes: ['wiki'],
  });
  const spawnFn = () => {
    const child = makeFakeChild();
    setImmediate(() => child.emit('error', new Error('spawn mw-test ENOENT')));
    return child;
  };
  activate(context, vscode, { spawnFn, baseEnv: {} });
  await vscode._state.registered.get('moonwiki.generate')();
  assert.equal(vscode._state.errors.length, 1);
  assert.match(vscode._state.errors[0], /ENOENT/);
});

test('AC-9 cancellation kills child and reports cancellation cleanly', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const context = makeMockContext({ secrets: { [SECRET_KEY]: 'k-secret-1234' } });
  let capturedChild = null;
  const vscode = makeMockVscode({
    workspaceFolders: [ws],
    quickPicks: [(items) => items.find((i) => i.source === 'D:/work/acme'), { label: 'zh' }],
    inputBoxes: ['wiki'],
    onProgressStart: (_opts, source) => {
      setImmediate(() => source.fire());
    },
  });
  const { spawnFn } = makeSpawnMock(({ child }) => {
    capturedChild = child;
  });
  // child.kill already schedules close(null, SIGTERM) via makeFakeChild default onKill
  activate(context, vscode, { spawnFn, baseEnv: {} });
  const result = await vscode._state.registered.get('moonwiki.generate')();
  assert.equal(capturedChild.killed, true);
  assert.equal(result.cancelled, true);
  assert.equal(vscode._state.errors.length, 0);
  assert.ok(vscode._state.infos.some((m) => m.includes('取消')));
});

test('AC-9 Open Wiki and Show Coverage Report open docs when present and show visible errors when absent', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const sumPath = path.resolve(path.join('D:/work/acme', 'wiki', 'SUMMARY.md'));
  const covPath = path.resolve(path.join('D:/work/acme', 'wiki', 'coverage.md'));
  const context = makeMockContext();
  const vscodeMissing = makeMockVscode({ workspaceFolders: [ws] });
  activate(context, vscodeMissing);
  await vscodeMissing._state.registered.get('moonwiki.openWiki')();
  await vscodeMissing._state.registered.get('moonwiki.showCoverageReport')();
  assert.equal(vscodeMissing._state.errors.length, 2);
  assert.equal(vscodeMissing._state.openedDocs.length, 0);

  const vscodePresent = makeMockVscode({
    workspaceFolders: [ws],
    existingFiles: [sumPath, covPath],
  });
  activate(context, vscodePresent);
  await vscodePresent._state.registered.get('moonwiki.openWiki')();
  await vscodePresent._state.registered.get('moonwiki.showCoverageReport')();
  assert.deepEqual(vscodePresent._state.openedDocs, [sumPath, covPath]);
  assert.equal(vscodePresent._state.errors.length, 0);
  // Thin client must never touch internal state files.
  const allLines = JSON.stringify(vscodePresent._state.openedDocs) + JSON.stringify(vscodePresent._state.shownDocs);
  assert.equal(allLines.includes('.moonwiki'), false);
});

test('openWiki prefers the last actually generated/updated directory over configured candidates', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const lastSummary = path.resolve('D:/last-run/wiki/SUMMARY.md');
  const workspaceSummary = path.resolve('D:/work/acme/wiki/SUMMARY.md');
  const context = makeMockContext({
    state: { 'moonwiki.lastWikiDir': 'D:/last-run/wiki' },
  });
  const vscode = makeMockVscode({
    workspaceFolders: [ws],
    existingFiles: [lastSummary, workspaceSummary],
  });
  activate(context, vscode);
  await vscode._state.registered.get('moonwiki.openWiki')();
  assert.deepEqual(vscode._state.openedDocs, [lastSummary]);
});

test('AC-9 Set Model / API Key stores key in SecretStorage (not globalState/config/argv) and uses it on later generate', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const summaryPath = path.join('D:/work/acme', 'wiki', 'SUMMARY.md');
  const newKey = 'glm-new-secret-key-xyz987654';
  const context = makeMockContext({ secrets: { [SECRET_KEY]: 'old-key-1111' } });
  const vscode = makeMockVscode({
    workspaceFolders: [ws],
    quickPicks: [
      // setModelApiKey action pick
      (items) => items.find((i) => i.value === 'set'),
      // subsequent generate picks
      (items) => items.find((i) => i.source === 'D:/work/acme'),
      { label: 'zh' },
    ],
    inputBoxes: [
      'glm-5.3-flash',
      'ARK_API_KEY',
      newKey,
      'wiki',
    ],
    existingFiles: [summaryPath],
  });
  const { spawnFn, calls } = makeSpawnMock(({ child }) => child.emit('close', 0, null));
  activate(context, vscode, { spawnFn, baseEnv: {} });

  const setResult = await vscode._state.registered.get('moonwiki.setModelApiKey')();
  assert.deepEqual(setResult, { model: 'glm-5.3-flash', tokenEnv: 'ARK_API_KEY' });
  assert.equal(context.secrets._map.get(SECRET_KEY), newKey);
  assert.equal(context.globalState.get('moonwiki.model'), 'glm-5.3-flash');
  assert.equal(context.globalState.get('moonwiki.tokenEnv'), 'ARK_API_KEY');
  for (const [k, v] of context.globalState._map.entries()) {
    assert.notEqual(String(v).includes(newKey), true, `secret leaked into globalState key ${k}`);
  }

  await vscode._state.registered.get('moonwiki.generate')();
  assert.equal(calls.length, 1);
  const args = calls[0].args;
  assert.ok(args.includes('--model'));
  assert.equal(args[args.indexOf('--model') + 1], 'glm-5.3-flash');
  assert.equal(args.some((a) => a.includes(newKey)), false);
  assert.equal(calls[0].opts.env.ARK_API_KEY, newKey);
});

test('Generate aborts before spawn when no API key exists and user cancels password prompt', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const context = makeMockContext();
  const vscode = makeMockVscode({
    workspaceFolders: [ws],
    quickPicks: [(items) => items.find((i) => i.source === 'D:/work/acme'), { label: 'zh' }],
    inputBoxes: ['wiki', undefined],
  });
  const { spawnFn, calls } = makeSpawnMock();
  activate(context, vscode, { spawnFn, baseEnv: {} });
  await vscode._state.registered.get('moonwiki.generate')();
  assert.equal(calls.length, 0);
  assert.equal(context.secrets._map.has(SECRET_KEY), false);
});

test('Generate rejects malicious -prefixed source without spawning', async () => {
  const context = makeMockContext({ secrets: { [SECRET_KEY]: 'k-secret-1234' } });
  const vscode = makeMockVscode({
    workspaceFolders: [],
    quickPicks: [
      (items) => items.find((i) => i.value === 'custom-path'),
      { label: 'zh' },
    ],
    inputBoxes: ['--bad-flag', 'wiki'],
  });
  const { spawnFn, calls } = makeSpawnMock();
  activate(context, vscode, { spawnFn, baseEnv: {} });
  await vscode._state.registered.get('moonwiki.generate')();
  assert.equal(calls.length, 0);
  assert.ok(vscode._state.errors.length >= 1);
});

function searchRunFinished(hitDetails, extra = {}) {
  return JSON.stringify(
    Object.assign(
      {
        kind: 'run_finished',
        run_id: 'moonwiki-search',
        command: 'search',
        query: 'alpha',
        hits: hitDetails.length,
        index_chunk_count: 3,
        partial: false,
        hit_details: hitDetails,
        index_source: 'prebuilt',
        warnings: [],
      },
      extra,
    ),
  );
}

test('moonwiki.search spawns zero-model CLI, shows symbol QuickPick and opens source at start_line', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const secret = 'sk-search-secret-never-inject-4444';
  const context = makeMockContext({ secrets: { [SECRET_KEY]: secret } });
  const vscode = makeMockVscode({
    workspaceFolders: [ws],
    quickPicks: [
      (items) => items.find((i) => i.source === 'D:/work/acme'),
      (items) => items.find((i) => i.hit && i.hit.path === 'src/a.mbt'),
    ],
    inputBoxes: ['alpha'],
  });
  const { spawnFn, calls } = makeSpawnMock(({ child }) => {
    child.stdout.write(
      ndjsonLine(
        JSON.parse(
          searchRunFinished([
            {
              id: 'src/a.mbt:12-14',
              path: 'src/a.mbt',
              start_line: 12,
              end_line: 14,
              score: 1.5,
              heading_path: ['Title'],
              snippet: 'pub fn alpha() -> Int',
              text: 'pub fn alpha() -> Int',
              content_hash: 'h1',
              symbol: 'alpha',
            },
            {
              id: 'README.md:1-1',
              path: 'README.md',
              start_line: 1,
              end_line: 1,
              score: 0.5,
              heading_path: [],
              snippet: 'alpha intro',
              text: 'alpha intro',
              content_hash: 'h2',
            },
          ]),
        ),
      ),
    );
    child.emit('close', 0, null);
  });
  activate(context, vscode, {
    spawnFn,
    baseEnv: { PATH: 'x', DEEPSEEK_API_KEY: 'base-env-secret-9999' },
  });

  const result = await vscode._state.registered.get('moonwiki.search')();
  assert.equal(result.code, 0);
  assert.equal(calls.length, 1);
  const call = calls[0];
  assert.equal(call.command, 'mw-test');
  assert.deepEqual(call.args, ['search', 'alpha', '--json', '--limit', '10']);
  assert.equal(call.opts.shell, false);
  assert.equal(call.opts.windowsHide, true);
  assert.equal(path.resolve(call.opts.cwd), path.resolve('D:/work/acme'));
  assert.equal(call.args.some((a) => a.includes(secret)), false);
  assert.equal(JSON.stringify(call.opts.env).includes(secret), false);
  assert.equal(call.opts.env.DEEPSEEK_API_KEY, undefined);
  assert.equal(vscode._state.errors.length, 0);
  assert.equal(vscode._state.quickPickCalls.length, 2);
  const resultItems = vscode._state.quickPickCalls[1].items;
  assert.equal(resultItems[0].label, 'src/a.mbt:12-14');
  assert.match(resultItems[0].description, /symbol=alpha/);
  assert.match(resultItems[0].description, /heading=Title/);
  assert.match(resultItems[0].detail, /pub fn alpha/);
  assert.equal(resultItems[1].label, 'README.md:1-1');
  assert.deepEqual(vscode._state.openedDocs, [path.resolve('D:/work/acme/src/a.mbt')]);
  assert.equal(vscode._state.shownDocs.length, 1);
  const opts = vscode._state.shownDocOptions[0];
  assert.equal(opts.selection.start.line, 11);
  assert.equal(opts.selection.end.line, 11);
  assert.equal(opts.preview, false);
  assert.equal(vscode._state.revealedRanges.length, 1);
  const outputText = vscode._state.outputChannels[0].lines.join('\n');
  assert.equal(outputText.includes(secret), false);
});

test('moonwiki.search handles hits without symbol and custom local directory', async () => {
  const dir = path.resolve('D:/work/local-repo');
  const context = makeMockContext();
  const vscode = makeMockVscode({
    workspaceFolders: [],
    quickPicks: [(items) => items[0]],
    inputBoxes: [dir, 'beta'],
  });
  const { spawnFn, calls } = makeSpawnMock(({ child }) => {
    child.stdout.write(
      ndjsonLine(
        JSON.parse(
          searchRunFinished(
            [
              {
                id: 'src/b.mbt:2-2',
                path: 'src/b.mbt',
                start_line: 2,
                end_line: 2,
                heading_path: ['B'],
                snippet: 'pub fn beta()',
              },
            ],
            { query: 'beta', hits: 1 },
          ),
        ),
      ),
    );
    child.emit('close', 0, null);
  });
  activate(context, vscode, { spawnFn, baseEnv: { PATH: 'x' } });
  const result = await vscode._state.registered.get('moonwiki.search')();
  assert.equal(result.code, 0);
  assert.equal(calls.length, 1);
  assert.equal(path.resolve(calls[0].opts.cwd), dir);
  assert.deepEqual(calls[0].args, ['search', 'beta', '--json', '--limit', '10']);
  assert.equal(calls[0].opts.env.ARK_API_KEY, undefined);
  assert.equal(vscode._state.inputBoxCalls.length, 2);
  const items = vscode._state.quickPickCalls[0].items;
  assert.equal(items[0].label, 'src/b.mbt:2-2');
  assert.match(items[0].description, /heading=B/);
  assert.equal(items[0].description.includes('symbol='), false);
  assert.deepEqual(vscode._state.openedDocs, [path.resolve('D:/work/local-repo/src/b.mbt')]);
  assert.equal(vscode._state.shownDocOptions[0].selection.start.line, 1);
  assert.equal(vscode._state.errors.length, 0);
});

test('moonwiki.search shows info and opens nothing when there are no hits', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const context = makeMockContext();
  const vscode = makeMockVscode({
    workspaceFolders: [ws],
    quickPicks: [(items) => items.find((i) => i.source === 'D:/work/acme')],
    inputBoxes: ['missing'],
  });
  const { spawnFn } = makeSpawnMock(({ child }) => {
    child.stdout.write(ndjsonLine(JSON.parse(searchRunFinished([], { query: 'missing' }))));
    child.emit('close', 0, null);
  });
  activate(context, vscode, { spawnFn, baseEnv: {} });
  const result = await vscode._state.registered.get('moonwiki.search')();
  assert.equal(result.code, 0);
  assert.equal(vscode._state.openedDocs.length, 0);
  assert.equal(vscode._state.quickPickCalls.length, 1);
  assert.equal(vscode._state.errors.length, 0);
  assert.ok(vscode._state.infos.some((m) => m.includes('无结果') || m.includes('未找到')));
});

test('moonwiki.search surfaces readable redacted errors for non-zero exit, ENOENT and invalid JSON', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const secret = 'sk-search-leak-canary-7777';
  const runCase = async (spawnFn) => {
    const context = makeMockContext({ secrets: { [SECRET_KEY]: secret } });
    const vscode = makeMockVscode({
      workspaceFolders: [ws],
      quickPicks: [(items) => items.find((i) => i.source === 'D:/work/acme')],
      inputBoxes: ['alpha'],
    });
    activate(context, vscode, { spawnFn, baseEnv: {} });
    await vscode._state.registered.get('moonwiki.search')();
    return vscode;
  };

  const nonzero = await runCase(() => {
    const child = makeFakeChild();
    setImmediate(() => {
      child.stderr.write(`fatal rejected token ${secret}\n`);
      child.emit('close', 2, null);
    });
    return child;
  });
  assert.equal(nonzero._state.errors.length, 1);
  assert.match(nonzero._state.errors[0], /退出码 2/);
  assert.equal(nonzero._state.errors[0].includes(secret), false);
  assert.equal(nonzero._state.outputChannels[0].lines.join('\n').includes(secret), false);
  assert.equal(nonzero._state.openedDocs.length, 0);

  const enoent = await runCase(() => {
    const child = makeFakeChild();
    setImmediate(() => child.emit('error', new Error('spawn mw-test ENOENT')));
    return child;
  });
  assert.equal(enoent._state.errors.length, 1);
  assert.match(enoent._state.errors[0], /ENOENT/);
  assert.equal(enoent._state.errors[0].includes(secret), false);

  const invalidJson = await runCase(() => {
    const child = makeFakeChild();
    setImmediate(() => {
      child.stdout.write(`not-json ${secret}\n`);
      child.emit('close', 0, null);
    });
    return child;
  });
  assert.equal(invalidJson._state.errors.length, 1);
  assert.match(invalidJson._state.errors[0], /无法解析|JSON/);
  assert.equal(invalidJson._state.errors[0].includes(secret), false);
  assert.equal(invalidJson._state.openedDocs.length, 0);
});

test('moonwiki.search rejects invalid queries before spawning and enforces workspace path boundary', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const context = makeMockContext();
  const badQueryVscode = makeMockVscode({
    workspaceFolders: [ws],
    quickPicks: [(items) => items.find((i) => i.source === 'D:/work/acme')],
    inputBoxes: ['--bad-flag'],
  });
  const badSpawn = makeSpawnMock();
  activate(context, badQueryVscode, { spawnFn: badSpawn.spawnFn, baseEnv: {} });
  await badQueryVscode._state.registered.get('moonwiki.search')();
  assert.equal(badSpawn.calls.length, 0);
  assert.ok(badQueryVscode._state.errors.length >= 1);
  assert.equal(badQueryVscode._state.inputBoxCalls.length, 1);

  const escapeVscode = makeMockVscode({
    workspaceFolders: [ws],
    quickPicks: [
      (items) => items.find((i) => i.source === 'D:/work/acme'),
      (items) => items[0],
    ],
    inputBoxes: ['alpha'],
  });
  const { spawnFn } = makeSpawnMock(({ child }) => {
    child.stdout.write(
      ndjsonLine(
        JSON.parse(
          searchRunFinished([
            {
              path: '../outside.txt',
              start_line: 1,
              end_line: 1,
              snippet: 'outside',
            },
          ]),
        ),
      ),
    );
    child.emit('close', 0, null);
  });
  activate(makeMockContext(), escapeVscode, { spawnFn, baseEnv: {} });
  await escapeVscode._state.registered.get('moonwiki.search')();
  assert.equal(escapeVscode._state.openedDocs.length, 0);
  assert.equal(escapeVscode._state.errors.length, 1);
  assert.match(escapeVscode._state.errors[0], /工作区|非法/);
});

test('moonwiki.search cancellation kills child and reports cancellation without errors', async () => {
  const ws = workspaceFolder('D:/work/acme');
  const context = makeMockContext();
  let capturedChild = null;
  const vscode = makeMockVscode({
    workspaceFolders: [ws],
    quickPicks: [(items) => items.find((i) => i.source === 'D:/work/acme')],
    inputBoxes: ['alpha'],
    onProgressStart: (_opts, source) => {
      setImmediate(() => source.fire());
    },
  });
  const { spawnFn } = makeSpawnMock(({ child }) => {
    capturedChild = child;
  });
  activate(context, vscode, { spawnFn, baseEnv: {} });
  const result = await vscode._state.registered.get('moonwiki.search')();
  assert.equal(capturedChild.killed, true);
  assert.equal(result.cancelled, true);
  assert.equal(vscode._state.errors.length, 0);
  assert.equal(vscode._state.openedDocs.length, 0);
  assert.ok(vscode._state.infos.some((m) => m.includes('取消')));
});
