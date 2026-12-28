'use strict';

const path = require('node:path');
const os = require('node:os');
const cp = require('node:child_process');
const core = require('./lib/core');

const SECRET_KEY = 'moonwiki.apiKey';
const MODEL_KEY = 'moonwiki.model';
const TOKEN_ENV_STATE_KEY = 'moonwiki.tokenEnv';
const LAST_WIKI_DIR_KEY = 'moonwiki.lastWikiDir';

const COMMAND_IDS = [
  'moonwiki.generate',
  'moonwiki.update',
  'moonwiki.openWiki',
  'moonwiki.showCoverageReport',
  'moonwiki.setModelApiKey',
  'moonwiki.search',
];

function getTokenEnv(context, vscode) {
  return (
    context.globalState.get(TOKEN_ENV_STATE_KEY) ||
    vscode.workspace.getConfiguration('moonwiki').get('tokenEnv', 'DEEPSEEK_API_KEY')
  );
}

function getConfiguredOutDir(vscode) {
  const configured = vscode.workspace.getConfiguration('moonwiki').get('outDir', 'wiki');
  return configured && String(configured).trim() ? String(configured) : 'wiki';
}

function getMwPath(vscode) {
  const configured = vscode.workspace.getConfiguration('moonwiki').get('mwPath', 'mw');
  return configured && String(configured).trim() ? String(configured) : 'mw';
}

async function ensureApiKey(context, vscode, tokenEnv, baseEnv) {
  const stored = await context.secrets.get(SECRET_KEY);
  if (stored) return stored;
  if (baseEnv && baseEnv[tokenEnv]) return '';
  const input = await vscode.window.showInputBox({
    title: 'MoonWiki API Key',
    prompt: `输入模型 API Key（仅通过环境变量 ${tokenEnv} 传给 mw 子进程，保存在 SecretStorage，绝不写入 argv/日志）`,
    password: true,
    ignoreFocusOut: true,
  });
  if (input === undefined || input === null) return undefined;
  if (!input.trim()) {
    await vscode.window.showErrorMessage('未提供 API Key，已取消本次运行');
    return undefined;
  }
  await context.secrets.store(SECRET_KEY, input.trim());
  return input;
}

async function pickSource(context, vscode, forUpdate) {
  const folders = (vscode.workspace.workspaceFolders || []).map((f) => ({
    label: f.name || f.uri.fsPath,
    description: '当前工作区目录',
    source: f.uri.fsPath,
    cwd: f.uri.fsPath,
  }));
  const customPathItem = { label: '$(folder) 输入本地目录绝对路径…', value: 'custom-path' };
  const customUrlItem = { label: '$(globe) 输入 Git 仓库 URL (https://)…', value: 'custom-url' };
  const items = folders.concat([customPathItem, customUrlItem]);
  const picked = await vscode.window.showQuickPick(items, {
    title: forUpdate ? 'MoonWiki: Update Wiki' : 'MoonWiki: Generate Wiki',
    placeHolder: '选择要处理的仓库目录或输入远程仓库地址',
  });
  if (!picked) return undefined;
  let source = picked.source;
  let cwd = picked.cwd;
  if (!source) {
    const isUrl = picked.value === 'custom-url';
    const input = await vscode.window.showInputBox({
      title: isUrl ? 'Git 仓库 URL' : '本地仓库目录',
      prompt: isUrl ? '输入 https:// 开头的 Git 仓库 URL' : '输入本地 Git 仓库绝对路径',
      ignoreFocusOut: true,
    });
    if (input === undefined) return undefined;
    source = input.trim();
    const err = core.validateSource(source);
    if (err) {
      await vscode.window.showErrorMessage(err);
      return undefined;
    }
    if (isUrl) {
      cwd = folders.length > 0 ? folders[0].cwd : os.tmpdir();
    } else {
      cwd = source;
    }
  }
  return { source, cwd };
}

async function pickSearchDirectory(vscode) {
  const folders = (vscode.workspace.workspaceFolders || []).map((f) => ({
    label: f.name || f.uri.fsPath,
    description: '当前工作区目录',
    source: f.uri.fsPath,
    cwd: f.uri.fsPath,
  }));
  if (folders.length > 0) {
    const customPathItem = { label: '$(folder) 输入本地目录绝对路径…', value: 'custom-path' };
    const picked = await vscode.window.showQuickPick(folders.concat([customPathItem]), {
      title: 'MoonWiki: Search Repository',
      placeHolder: '选择要检索的本地工作区目录',
    });
    if (!picked) return undefined;
    if (picked.source) return picked.source;
  }
  const input = await vscode.window.showInputBox({
    title: 'MoonWiki: Search Repository 本地目录',
    prompt: '输入本地目录绝对路径（零模型只读检索）',
    ignoreFocusOut: true,
    validateInput: (value) => core.validateLocalDirectory(value) || null,
  });
  if (input === undefined) return undefined;
  const dir = input.trim();
  const err = core.validateLocalDirectory(dir);
  if (err) {
    await vscode.window.showErrorMessage(err);
    return undefined;
  }
  return dir;
}

async function pickLanguage(vscode) {
  const picked = await vscode.window.showQuickPick(
    [
      { label: 'zh', description: '中文' },
      { label: 'en', description: 'English' },
    ],
    { title: '选择 Wiki 语言', placeHolder: 'zh / en' },
  );
  return picked ? picked.label : undefined;
}

async function openExistingFile(vscode, candidates, missingHint) {
  for (const filePath of candidates) {
    const uri = vscode.Uri.file(filePath);
    try {
      await vscode.workspace.fs.stat(uri);
    } catch (_) {
      continue;
    }
    const doc = await vscode.workspace.openTextDocument(uri);
    await vscode.window.showTextDocument(doc);
    return true;
  }
  await vscode.window.showErrorMessage(missingHint);
  return false;
}

function activate(context, injectedVscode, deps) {
  const vscode = injectedVscode || require('vscode');
  const spawnFn = (deps && deps.spawnFn) || cp.spawn;
  const baseEnv = (deps && deps.baseEnv) || process.env;
  const output = vscode.window.createOutputChannel('MoonWiki');
  context.subscriptions.push(output);

  const runWikiCommand = async (kind) => {
    const isGenerate = kind === 'generate';
    const picked = await pickSource(context, vscode, !isGenerate);
    if (!picked) return undefined;
    const lang = await pickLanguage(vscode);
    if (!lang) return undefined;

    let outDir = 'wiki';
    if (isGenerate) {
      const defaultOut = getConfiguredOutDir(vscode);
      const outInput = await vscode.window.showInputBox({
        title: '输出目录',
        prompt: '相对路径（如 wiki）或绝对路径；绝对路径自动使用 --source-links none',
        value: defaultOut,
      });
      if (outInput === undefined) return undefined;
      outDir = outInput.trim() || defaultOut;
      const outErr = core.validateOutDir(outDir);
      if (outErr) {
        await vscode.window.showErrorMessage(outErr);
        return undefined;
      }
    }

    const tokenEnv = getTokenEnv(context, vscode);
    const tokenErr = core.validateTokenEnv(tokenEnv);
    if (tokenErr) {
      await vscode.window.showErrorMessage(tokenErr);
      return undefined;
    }

    let args;
    const model = context.globalState.get(MODEL_KEY, '');
    try {
      args = isGenerate
        ? core.buildGenerateArgs({ source: picked.source, outDir, lang, model: model || undefined })
        : core.buildUpdateArgs({ source: picked.source, lang, model: model || undefined });
    } catch (err) {
      await vscode.window.showErrorMessage(err.message);
      return undefined;
    }

    const apiKey = await ensureApiKey(context, vscode, tokenEnv, baseEnv);
    if (apiKey === undefined) return undefined;

    const mwPath = getMwPath(vscode);
    output.appendLine(`[MoonWiki] running ${mwPath} ${args.join(' ')}`);

    const runFinishedSummary = { lastProgress: '' };
    const result = await vscode.window.withProgress(
      {
        location: vscode.ProgressLocation.Notification,
        title: isGenerate ? 'MoonWiki: Generate Wiki' : 'MoonWiki: Update Wiki',
        cancellable: true,
      },
      (progress, cancellationToken) =>
        core.runMwProcess({
          spawnFn,
          command: mwPath,
          args,
          cwd: picked.cwd,
          baseEnv,
          tokenEnv,
          apiKey,
          cancellationToken,
          onEvent: (evt) => {
            const formatted = core.formatProgressEvent(evt);
            if (formatted) {
              progress.report({ message: formatted.message });
              runFinishedSummary.lastProgress = formatted.message;
            }
            output.appendLine(`[event] ${core.redactSecrets(JSON.stringify(evt), [apiKey])}`);
          },
          onLog: (line, isStderr) => {
            output.appendLine(`${isStderr ? '[stderr]' : '[stdout]'} ${line}`);
          },
        }),
    );

    const wikiDir = path.resolve(picked.cwd, isGenerate ? outDir : 'wiki');

    if (result.spawnError) {
      const msg = `MoonWiki 启动 mw 进程失败：${core.redactSecrets(result.spawnError, [apiKey])}`;
      output.appendLine(`[error] ${msg}`);
      await vscode.window.showErrorMessage(msg);
      return result;
    }

    if (result.cancelled) {
      await vscode.window.showInformationMessage('MoonWiki 任务已取消');
      return result;
    }

    if (result.code !== 0) {
      const lastLines = result.stderrTail ? result.stderrTail.split('\n').slice(-3).join(' | ') : '';
      const detail = lastLines
        ? `；日志尾部：${core.redactSecrets(lastLines, [apiKey])}`
        : runFinishedSummary.lastProgress
          ? `（${core.redactSecrets(runFinishedSummary.lastProgress, [apiKey])}）`
          : '';
      const msg = `MoonWiki ${isGenerate ? 'Generate Wiki' : 'Update Wiki'} 失败：${core.describeExitCode(result.code)}${detail}`;
      output.appendLine(`[error] ${msg}`);
      await vscode.window.showErrorMessage(msg);
      return result;
    }

    await context.globalState.update(LAST_WIKI_DIR_KEY, wikiDir);
    const rf = result.runFinished;
    const summaryMsg =
      rf && rf.pages_accepted !== undefined
        ? `MoonWiki ${isGenerate ? '生成' : '更新'}完成：接受 ${rf.pages_accepted} 页`
        : `MoonWiki ${isGenerate ? '生成' : '更新'}完成`;
    await vscode.window.showInformationMessage(summaryMsg);

    await openExistingFile(
      vscode,
      [path.join(wikiDir, 'SUMMARY.md')],
      `未找到 ${path.join(wikiDir, 'SUMMARY.md')}，请检查产物目录`,
    );
    return result;
  };

  const disposables = [
    vscode.commands.registerCommand('moonwiki.generate', () => runWikiCommand('generate')),
    vscode.commands.registerCommand('moonwiki.update', () => runWikiCommand('update')),
    vscode.commands.registerCommand('moonwiki.openWiki', async () => {
      const relOut = getConfiguredOutDir(vscode);
      const candidates = [];
      // Prefer the directory of the most recently executed Generate/Update:
      // `mw update` always writes ./wiki even when relOut is a custom dir, so
      // a stale configured path must not shadow the freshly updated artifact.
      const lastDir = context.globalState.get(LAST_WIKI_DIR_KEY);
      if (lastDir) candidates.push(path.join(lastDir, 'SUMMARY.md'));
      for (const f of vscode.workspace.workspaceFolders || []) {
        candidates.push(path.join(f.uri.fsPath, relOut, 'SUMMARY.md'));
        candidates.push(path.join(f.uri.fsPath, 'wiki', 'SUMMARY.md'));
      }
      return openExistingFile(
        vscode,
        Array.from(new Set(candidates)),
        '未找到 Wiki（SUMMARY.md），请先运行 MoonWiki: Generate Wiki',
      );
    }),
    vscode.commands.registerCommand('moonwiki.showCoverageReport', async () => {
      const relOut = getConfiguredOutDir(vscode);
      const candidates = [];
      const lastDir = context.globalState.get(LAST_WIKI_DIR_KEY);
      if (lastDir) candidates.push(path.join(lastDir, 'coverage.md'));
      for (const f of vscode.workspace.workspaceFolders || []) {
        candidates.push(path.join(f.uri.fsPath, relOut, 'coverage.md'));
        candidates.push(path.join(f.uri.fsPath, 'wiki', 'coverage.md'));
      }
      return openExistingFile(
        vscode,
        Array.from(new Set(candidates)),
        '未找到覆盖率报告（coverage.md），请先运行 MoonWiki: Generate Wiki',
      );
    }),
    vscode.commands.registerCommand('moonwiki.search', async () => {
    const dir = await pickSearchDirectory(vscode);
    if (!dir) return undefined;
    const queryInput = await vscode.window.showInputBox({
      title: 'MoonWiki: Search Repository',
      prompt: `输入只读检索查询词（零模型，不调用 API；最多 ${core.SEARCH_QUERY_MAX_CHARS} 字符）`,
      ignoreFocusOut: true,
      validateInput: (value) => core.validateSearchQuery(value) || null,
    });
    if (queryInput === undefined) return undefined;
    const queryErr = core.validateSearchQuery(queryInput);
    if (queryErr) {
      await vscode.window.showErrorMessage(queryErr);
      return undefined;
    }
    const query = queryInput.trim();
    let args;
    try {
      args = core.buildSearchArgs({ query, limit: core.SEARCH_LIMIT_DEFAULT });
    } catch (err) {
      await vscode.window.showErrorMessage(err.message);
      return undefined;
    }

    const mwPath = getMwPath(vscode);
    const searchEnv = core.buildSearchEnv(baseEnv, getTokenEnv(context, vscode));
    const storedSecret = await context.secrets.get(SECRET_KEY);
    const redactList = storedSecret ? [storedSecret] : [];
    const stdoutLines = [];
    output.appendLine(`[MoonWiki] running ${mwPath} ${args.join(' ')}`);
    const result = await vscode.window.withProgress(
      {
        location: vscode.ProgressLocation.Notification,
        title: 'MoonWiki: Search Repository',
        cancellable: true,
      },
      (progress, cancellationToken) =>
        core.runMwProcess({
          spawnFn,
          command: mwPath,
          args,
          cwd: dir,
          baseEnv: searchEnv,
          tokenEnv: 'DEEPSEEK_API_KEY',
          apiKey: '',
          cancellationToken,
          onLog: (line, isStderr) => {
            const safe = core.redactSecrets(line, redactList);
            if (!isStderr) stdoutLines.push(safe);
            output.appendLine(`${isStderr ? '[stderr]' : '[stdout]'} ${safe}`);
          },
        }),
    );

    if (result.spawnError) {
      const msg = `MoonWiki 启动 mw 进程失败：${core.redactSecrets(result.spawnError, redactList)}`;
      output.appendLine(`[error] ${msg}`);
      await vscode.window.showErrorMessage(msg);
      return result;
    }
    if (result.cancelled) {
      await vscode.window.showInformationMessage('MoonWiki 检索已取消');
      return result;
    }
    if (result.code !== 0) {
      const lastLines = result.stderrTail ? result.stderrTail.split('\n').slice(-3).join(' | ') : '';
      const detail = lastLines
        ? `；日志尾部：${core.redactSecrets(lastLines, redactList)}`
        : '';
      const msg = `MoonWiki 检索失败：${core.describeExitCode(result.code)}${detail}`;
      output.appendLine(`[error] ${msg}`);
      await vscode.window.showErrorMessage(msg);
      return result;
    }

    const parsed = core.parseSearchOutput(stdoutLines);
    if (!parsed.ok) {
      const msg = `MoonWiki 检索失败：无法解析 mw search --json 输出（${parsed.error}）`;
      output.appendLine(`[error] ${msg}`);
      await vscode.window.showErrorMessage(msg);
      return result;
    }
    for (const warning of parsed.warnings) {
      output.appendLine(`[warning] ${warning}`);
    }
    if (parsed.hitDetails.length === 0) {
      await vscode.window.showInformationMessage(`MoonWiki 检索无结果：未找到与“${query}”匹配的条目`);
      return result;
    }

    const items = core.buildSearchQuickPickItems(parsed.hitDetails);
    const picked = await vscode.window.showQuickPick(items, {
      title: `MoonWiki: Search Repository（${items.length} 条结果）`,
      placeHolder: '选择结果以打开源文件对应行',
      matchOnDescription: true,
      matchOnDetail: true,
    });
    if (!picked) return result;

    const absPath = core.resolveWorkspaceFile(dir, picked.hit.path);
    if (!absPath) {
      const msg = `MoonWiki 检索结果路径不在工作区内或非法：${String(picked.hit.path || '')}`;
      output.appendLine(`[error] ${msg}`);
      await vscode.window.showErrorMessage(msg);
      return result;
    }
    const startLineRaw = Number(picked.hit.start_line);
    const lineIndex = Number.isInteger(startLineRaw) && startLineRaw > 1 ? startLineRaw - 1 : 0;
    try {
      const uri = vscode.Uri.file(absPath);
      const doc = await vscode.workspace.openTextDocument(uri);
      let selection;
      if (typeof vscode.Range === 'function' && typeof vscode.Position === 'function') {
        const pos = new vscode.Position(lineIndex, 0);
        selection = new vscode.Range(pos, pos);
      } else if (typeof vscode.Range === 'function') {
        selection = new vscode.Range(lineIndex, 0, lineIndex, 0);
      }
      const showOptions = selection ? { selection, preview: false } : { preview: false };
      const editor = await vscode.window.showTextDocument(doc, showOptions);
      if (editor && selection && typeof editor.revealRange === 'function') {
        const revealType =
          vscode.TextEditorRevealType && vscode.TextEditorRevealType.InCenter;
        editor.revealRange(selection, revealType);
      }
    } catch (err) {
      const msg = `MoonWiki 无法打开源文件：${core.redactSecrets(String(err && err.message ? err.message : err), redactList)}`;
      output.appendLine(`[error] ${msg}`);
      await vscode.window.showErrorMessage(msg);
    }
    return result;
  }),
  vscode.commands.registerCommand('moonwiki.setModelApiKey', async () => {
      const currentModel = context.globalState.get(MODEL_KEY, '');
      const modelInput = await vscode.window.showInputBox({
        title: 'MoonWiki 模型',
        prompt: '模型名称（如 deepseek-chat、glm-5.3-flash；留空表示跟随用户级 ~/.moonwiki/config.toml）',
        value: currentModel,
      });
      if (modelInput === undefined) return undefined;

      const envInput = await vscode.window.showInputBox({
        title: 'Token 环境变量名',
        prompt: '传给 CLI --token-env 的环境变量名（仅变量名，不是 Key 值）',
        value: getTokenEnv(context, vscode),
      });
      if (envInput === undefined) return undefined;
      const envName = envInput.trim();
      const envErr = core.validateTokenEnv(envName);
      if (envErr) {
        await vscode.window.showErrorMessage(envErr);
        return undefined;
      }

      const action = await vscode.window.showQuickPick(
        [
          { label: '设置新 API Key', value: 'set' },
          { label: '保留当前 Key 不变', value: 'keep' },
          { label: '清除已存 API Key', value: 'clear' },
        ],
        { title: 'API Key 存储操作' },
      );
      if (!action) return undefined;

      if (action.value === 'set') {
        const keyInput = await vscode.window.showInputBox({
          title: 'MoonWiki API Key',
          prompt: 'API Key（保存到 VS Code SecretStorage）',
          password: true,
          ignoreFocusOut: true,
        });
        if (keyInput === undefined) return undefined;
        if (!keyInput.trim()) {
          await vscode.window.showErrorMessage('API Key 不能为空');
          return undefined;
        }
        await context.secrets.store(SECRET_KEY, keyInput);
      } else if (action.value === 'clear') {
        await context.secrets.delete(SECRET_KEY);
      }

      await context.globalState.update(MODEL_KEY, modelInput.trim());
      await context.globalState.update(TOKEN_ENV_STATE_KEY, envName);
      await vscode.window.showInformationMessage('MoonWiki 模型与 API Key 设置已保存（Key 仅存 SecretStorage）');
      return { model: modelInput.trim(), tokenEnv: envName };
    }),
  ];

  for (const d of disposables) context.subscriptions.push(d);

  return { context, disposables, commandIds: COMMAND_IDS.slice() };
}

function deactivate() {}

module.exports = {
  SECRET_KEY,
  MODEL_KEY,
  TOKEN_ENV_STATE_KEY,
  LAST_WIKI_DIR_KEY,
  COMMAND_IDS,
  activate,
  deactivate,
};
