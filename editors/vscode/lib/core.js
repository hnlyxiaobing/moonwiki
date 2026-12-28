'use strict';

const path = require('node:path');
const { StringDecoder } = require('node:string_decoder');

const TOKEN_ENV_RE = /^[A-Za-z_][A-Za-z0-9_]*$/;
const LANGUAGES = ['zh', 'en'];
const GENERATORS = ['llm', 'hybrid', 'deterministic'];
const SOURCE_LINKS = ['relative', 'remote', 'none'];
const SEARCH_QUERY_MAX_CHARS = 512;
const SEARCH_LIMIT_MIN = 1;
const SEARCH_LIMIT_MAX = 50;
const SEARCH_LIMIT_DEFAULT = 10;

const EXIT_CODE_MESSAGES = {
  0: '成功',
  2: '参数或配置错误（如路径/预算参数非法、缺少 source-base 或绝对输出目录与 relative 链接冲突）',
  3: '仓库访问失败（无法读取仓库或 commit）',
  4: '仓库超限或显式页数/范围收缩未允许 partial',
  5: '预算耗尽（已保留完成的页面）',
  6: '严格质量校验失败',
  7: '模型生成失败或页面全部被扣留（如引用不在白名单）',
  8: '内部错误（锁冲突、取消或状态损坏）',
};

function hasControlChars(s) {
  return /[\u0000-\u001f\u007f]/.test(s);
}

function validateSource(source) {
  if (typeof source !== 'string' || source.trim().length === 0) {
    return '仓库路径或 URL 不能为空';
  }
  if (hasControlChars(source)) {
    return '仓库路径或 URL 不能包含控制字符';
  }
  if (source.startsWith('-')) {
    return '仓库路径或 URL 不能以 "-" 开头（防止被解释为命令行参数）';
  }
  if (source.includes('://') && !/^https:\/\//i.test(source)) {
    return '远程仓库 URL 仅支持 https:// 协议（CLI 当前拒绝 ssh://、git:// 与明文 http:// 远程地址）';
  }
  return null;
}

function validateOutDir(outDir) {
  if (typeof outDir !== 'string' || outDir.trim().length === 0) {
    return '输出目录不能为空';
  }
  if (hasControlChars(outDir)) {
    return '输出目录不能包含控制字符';
  }
  if (outDir.startsWith('-')) {
    return '输出目录不能以 "-" 开头';
  }
  return null;
}

function validateTokenEnv(name) {
  if (typeof name !== 'string' || !TOKEN_ENV_RE.test(name)) {
    return 'token 环境变量名必须是合法标识符（如 DEEPSEEK_API_KEY）';
  }
  return null;
}

function validateLang(lang) {
  return LANGUAGES.includes(lang) ? null : `不支持的语言 ${lang}（仅支持 zh/en）`;
}

function pushOptionalIntFlag(args, flag, value, min, max) {
  if (value === undefined || value === null || value === '') {
    return;
  }
  const n = Number(value);
  if (!Number.isInteger(n) || n < min || n > max) {
    throw new Error(`${flag} 必须是 ${min}..${max} 的整数`);
  }
  args.push(flag, String(n));
}

function buildGenerateArgs(options) {
  const sourceErr = validateSource(options.source);
  if (sourceErr) throw new Error(sourceErr);
  const outDir = options.outDir === undefined ? 'wiki' : options.outDir;
  const outErr = validateOutDir(outDir);
  if (outErr) throw new Error(outErr);
  const lang = options.lang || 'zh';
  const langErr = validateLang(lang);
  if (langErr) throw new Error(langErr);
  const sourceLinks = options.sourceLinks || (path.isAbsolute(outDir) ? 'none' : 'relative');
  if (!SOURCE_LINKS.includes(sourceLinks)) {
    throw new Error(`非法 source-links: ${sourceLinks}`);
  }
  const args = [
    'generate',
    options.source,
    '--out',
    outDir,
    '--lang',
    lang,
    '--output-format',
    'json',
    '--source-links',
    sourceLinks,
    '--json',
  ];
  if (options.model) {
    const m = String(options.model).trim();
    if (m.startsWith('-') || hasControlChars(m)) throw new Error('model 名称非法');
    args.push('--model', m);
  }
  if (options.generator) {
    if (!GENERATORS.includes(options.generator)) throw new Error(`非法 generator: ${options.generator}`);
    args.push('--generator', options.generator);
  }
  if (options.reasoningEffort) {
    args.push('--reasoning-effort', String(options.reasoningEffort));
  }
  pushOptionalIntFlag(args, '--max-tokens', options.maxTokens, 1, 1_000_000_000);
  return args;
}

// CLI `update` fixes output to wiki/ and rejects --out; never emit --out here.
function buildUpdateArgs(options) {
  const sourceErr = validateSource(options.source);
  if (sourceErr) throw new Error(sourceErr);
  const lang = options.lang || 'zh';
  const langErr = validateLang(lang);
  if (langErr) throw new Error(langErr);
  const sourceLinks = options.sourceLinks || 'relative';
  if (!SOURCE_LINKS.includes(sourceLinks)) {
    throw new Error(`非法 source-links: ${sourceLinks}`);
  }
  const args = [
    'update',
    options.source,
    '--lang',
    lang,
    '--output-format',
    'json',
    '--source-links',
    sourceLinks,
    '--json',
  ];
  if (options.model) {
    const m = String(options.model).trim();
    if (m.startsWith('-') || hasControlChars(m)) throw new Error('model 名称非法');
    args.push('--model', m);
  }
  if (options.generator) {
    if (!GENERATORS.includes(options.generator)) throw new Error(`非法 generator: ${options.generator}`);
    args.push('--generator', options.generator);
  }
  if (options.reasoningEffort) {
    args.push('--reasoning-effort', String(options.reasoningEffort));
  }
  pushOptionalIntFlag(args, '--max-tokens', options.maxTokens, 1, 1_000_000_000);
  return args;
}

function validateSearchQuery(query) {
  if (typeof query !== 'string' || query.trim().length === 0) {
    return '检索词不能为空';
  }
  if (hasControlChars(query)) {
    return '检索词不能包含控制字符';
  }
  const trimmed = query.trim();
  if (trimmed.startsWith('-')) {
    return '检索词不能以 "-" 开头（防止被解释为命令行参数）';
  }
  if (trimmed.length > SEARCH_QUERY_MAX_CHARS) {
    return `检索词过长（最多 ${SEARCH_QUERY_MAX_CHARS} 字符）`;
  }
  return null;
}

function validateLocalDirectory(dir) {
  if (typeof dir !== 'string' || dir.trim().length === 0) {
    return '本地目录路径不能为空';
  }
  if (hasControlChars(dir)) {
    return '本地目录路径不能包含控制字符';
  }
  const trimmed = dir.trim();
  if (trimmed.startsWith('-')) {
    return '本地目录路径不能以 "-" 开头（防止被解释为命令行参数）';
  }
  if (trimmed.includes('://') || trimmed.startsWith('git@')) {
    return '检索仅支持本地目录，不支持远程 URL';
  }
  if (!path.isAbsolute(trimmed)) {
    return '请输入本地目录的绝对路径';
  }
  return null;
}

function buildSearchArgs(options) {
  const opts = options || {};
  const queryErr = validateSearchQuery(opts.query);
  if (queryErr) throw new Error(queryErr);
  let limit = SEARCH_LIMIT_DEFAULT;
  if (opts.limit !== undefined && opts.limit !== null && opts.limit !== '') {
    const n = Number(opts.limit);
    if (!Number.isInteger(n) || n < SEARCH_LIMIT_MIN || n > SEARCH_LIMIT_MAX) {
      throw new Error(
        `检索 limit 必须是 ${SEARCH_LIMIT_MIN}..${SEARCH_LIMIT_MAX} 的整数`,
      );
    }
    limit = n;
  }
  return ['search', opts.query.trim(), '--json', '--limit', String(limit)];
}

function buildSearchEnv(baseEnv, tokenEnv) {
  const env = Object.assign({}, baseEnv || {});
  delete env.DEEPSEEK_API_KEY;
  if (typeof tokenEnv === 'string' && tokenEnv.length > 0) {
    delete env[tokenEnv];
  }
  return env;
}

function parseSearchOutput(input) {
  let lines = [];
  if (Array.isArray(input)) {
    lines = input;
  } else if (typeof input === 'string') {
    lines = input.split(/\r?\n/);
  }
  let found = null;
  let sawContent = false;
  let lastProblem = 'missing run_finished JSON';
  for (const raw of lines) {
    if (typeof raw !== 'string') continue;
    const line = raw.trim();
    if (!line) continue;
    sawContent = true;
    let parsed;
    try {
      parsed = JSON.parse(line);
    } catch (_) {
      lastProblem = 'invalid JSON';
      continue;
    }
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      lastProblem = 'JSON line is not an object';
      continue;
    }
    if (
      parsed.kind === 'run_finished' ||
      parsed.command === 'search' ||
      Array.isArray(parsed.hit_details)
    ) {
      found = parsed;
    } else {
      lastProblem = 'unexpected JSON event';
    }
  }
  if (!found) {
    return {
      ok: false,
      error: sawContent ? lastProblem : 'empty search output',
      query: '',
      hits: 0,
      hitDetails: [],
      warnings: [],
      indexSource: '',
      partial: false,
    };
  }
  const rawHits = Array.isArray(found.hit_details) ? found.hit_details : [];
  const hitDetails = [];
  for (const hit of rawHits) {
    if (hit && typeof hit === 'object' && !Array.isArray(hit)) {
      hitDetails.push(hit);
    }
  }
  const warnings = Array.isArray(found.warnings)
    ? found.warnings.filter((w) => typeof w === 'string')
    : [];
  const hitCount =
    typeof found.hits === 'number' && Number.isFinite(found.hits)
      ? found.hits
      : hitDetails.length;
  return {
    ok: true,
    error: null,
    query: typeof found.query === 'string' ? found.query : '',
    hits: hitCount,
    hitDetails,
    warnings,
    indexSource: typeof found.index_source === 'string' ? found.index_source : '',
    partial: found.partial === true,
  };
}

function sanitizeSnippet(text) {
  if (typeof text !== 'string') return '';
  return text.replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' ').trim();
}

function formatSearchHitItem(hit) {
  const safeHit = hit && typeof hit === 'object' ? hit : {};
  const relPath = typeof safeHit.path === 'string' ? safeHit.path : '';
  const startLine = Number(safeHit.start_line);
  const endLine = Number(safeHit.end_line);
  const start = Number.isInteger(startLine) && startLine > 0 ? startLine : 0;
  const end = Number.isInteger(endLine) && endLine >= start ? endLine : start;
  const symbol = typeof safeHit.symbol === 'string' ? safeHit.symbol.trim() : '';
  const heading = Array.isArray(safeHit.heading_path)
    ? safeHit.heading_path
        .filter((h) => typeof h === 'string' && h.trim().length > 0)
        .join(' > ')
    : '';
  const extras = [];
  if (symbol) extras.push(`symbol=${symbol}`);
  if (heading) extras.push(`heading=${heading}`);
  const snippet = sanitizeSnippet(safeHit.snippet || safeHit.text || '');
  return {
    label: `${relPath}:${start}-${end}`,
    description: extras.join(' | '),
    detail: snippet.length > 160 ? `${snippet.slice(0, 157)}...` : snippet,
    hit: safeHit,
  };
}

function buildSearchQuickPickItems(hitDetails) {
  const items = [];
  for (const hit of Array.isArray(hitDetails) ? hitDetails : []) {
    items.push(formatSearchHitItem(hit));
  }
  return items;
}

function resolveWorkspaceFile(root, relPath) {
  if (typeof root !== 'string' || root.trim().length === 0) return null;
  if (typeof relPath !== 'string' || relPath.length === 0) return null;
  if (hasControlChars(relPath)) return null;
  if (relPath.includes('\\')) return null;
  if (relPath.startsWith('/') || /^[A-Za-z]:/.test(relPath)) return null;
  const segments = relPath.split('/');
  for (const seg of segments) {
    if (!seg || seg === '.' || seg === '..') return null;
    if (seg === '.moonwiki' || seg === '.git') return null;
  }
  const rootAbs = path.resolve(root);
  const abs = path.resolve(rootAbs, ...segments);
  const rel = path.relative(rootAbs, abs);
  if (!rel || rel.startsWith('..') || path.isAbsolute(rel)) return null;
  return abs;
}

function buildChildEnv(baseEnv, tokenEnv, apiKey) {
  const err = validateTokenEnv(tokenEnv);
  if (err) throw new Error(err);
  const env = Object.assign({}, baseEnv || {});
  if (typeof apiKey === 'string' && apiKey.length > 0) {
    env[tokenEnv] = apiKey;
  }
  return env;
}

function redactSecrets(text, secrets) {
  let out = String(text === undefined || text === null ? '' : text);
  for (const s of secrets || []) {
    if (typeof s === 'string' && s.length >= 4 && out.includes(s)) {
      out = out.split(s).join('***');
    }
  }
  return out;
}

class LineSplitter {
  constructor() {
    this.decoder = new StringDecoder('utf8');
    this.tail = '';
  }

  push(chunk) {
    const buf = typeof chunk === 'string' ? Buffer.from(chunk, 'utf8') : chunk;
    const text = this.tail + this.decoder.write(buf);
    const parts = text.split('\n');
    this.tail = parts.pop();
    const lines = [];
    for (const raw of parts) {
      lines.push(raw.endsWith('\r') ? raw.slice(0, -1) : raw);
    }
    return lines;
  }

  flush() {
    const text = this.tail + this.decoder.end();
    this.tail = '';
    const rest = text.endsWith('\r') ? text.slice(0, -1) : text;
    return rest.length > 0 ? [rest] : [];
  }
}

function formatProgressEvent(evt) {
  if (!evt || typeof evt !== 'object' || typeof evt.kind !== 'string') {
    return null;
  }
  const payload = evt.payload || {};
  switch (evt.kind) {
    case 'generate.start':
      return { message: '开始生成 Wiki…' };
    case 'generate.phase.start':
      return { message: `阶段开始：${payload.stage || payload.text || ''}` };
    case 'page.start':
      return { message: `正在生成页面：${payload.text || ''}` };
    case 'page.done':
      return { message: `页面完成：${payload.text || ''}` };
    case 'model.attempt':
      return { message: `模型调用：${payload.text || ''}` };
    case 'run_finished': {
      const acc = evt.pages_accepted !== undefined ? evt.pages_accepted : '?';
      const fail = evt.pages_failed !== undefined ? evt.pages_failed : 0;
      return { message: `结束（退出码 ${evt.exit_status}）：接受 ${acc} 页，失败/扣留 ${fail} 页`, runFinished: evt };
    }
    default:
      return null;
  }
}

function describeExitCode(code) {
  if (Object.prototype.hasOwnProperty.call(EXIT_CODE_MESSAGES, code)) {
    return `退出码 ${code}：${EXIT_CODE_MESSAGES[code]}`;
  }
  return `进程异常结束（退出码 ${code === null ? '无' : String(code)}）`;
}

function runMwProcess(opts) {
  const {
    spawnFn,
    command,
    args,
    cwd,
    baseEnv,
    tokenEnv = 'DEEPSEEK_API_KEY',
    apiKey = '',
    onEvent,
    onLog,
    cancellationToken,
    maxTailLines = 40,
  } = opts;

  const secrets = [apiKey];
  return new Promise((resolve) => {
    let env;
    try {
      env = buildChildEnv(baseEnv || process.env, tokenEnv, apiKey);
    } catch (err) {
      resolve({ code: -1, signal: null, cancelled: false, spawnError: err.message, stderrTail: '', runFinished: null });
      return;
    }

    let child;
    try {
      child = spawnFn(command, args, {
        cwd,
        env,
        shell: false,
        windowsHide: true,
      });
    } catch (err) {
      resolve({ code: -1, signal: null, cancelled: false, spawnError: String(err.message || err), stderrTail: '', runFinished: null });
      return;
    }

    let cancelled = false;
    let settled = false;
    let runFinished = null;
    const tail = [];
    const outSplitter = new LineSplitter();
    const errSplitter = new LineSplitter();

    const pushLine = (line, isStderr) => {
      const redacted = redactSecrets(line, secrets);
      if (isStderr && redacted.trim().length > 0) {
        tail.push(redacted.trim());
        while (tail.length > maxTailLines) tail.shift();
      }
      if (onLog) onLog(redacted, isStderr);
      if (!isStderr) {
        let evt = null;
        try {
          const parsed = JSON.parse(line);
          if (parsed && typeof parsed === 'object') evt = parsed;
        } catch (_) {
          evt = null;
        }
        if (evt) {
          if (evt.kind === 'run_finished') runFinished = evt;
          if (onEvent) onEvent(evt);
        }
      }
    };

    if (child.stdout && child.stdout.on) {
      child.stdout.on('data', (chunk) => {
        for (const line of outSplitter.push(chunk)) pushLine(line, false);
      });
    }
    if (child.stderr && child.stderr.on) {
      child.stderr.on('data', (chunk) => {
        for (const line of errSplitter.push(chunk)) pushLine(line, true);
      });
    }

    const killChild = () => {
      cancelled = true;
      try {
        child.kill();
      } catch (_) {
        // ignore process-already-exited races
      }
    };

    let disposeToken = null;
    if (cancellationToken) {
      if (cancellationToken.isCancellationRequested) {
        killChild();
      } else if (typeof cancellationToken.onCancellationRequested === 'function') {
        const sub = cancellationToken.onCancellationRequested(killChild);
        disposeToken = () => {
          if (sub && typeof sub.dispose === 'function') sub.dispose();
        };
      }
    }

    const finish = (result) => {
      if (settled) return;
      settled = true;
      if (disposeToken) disposeToken();
      resolve(result);
    };

    child.on('error', (err) => {
      finish({
        code: -1,
        signal: null,
        cancelled,
        spawnError: redactSecrets(String(err.message || err), secrets),
        stderrTail: tail.join('\n'),
        runFinished,
      });
    });

    child.on('close', (code, signal) => {
      for (const line of outSplitter.flush()) pushLine(line, false);
      for (const line of errSplitter.flush()) pushLine(line, true);
      finish({
        code: typeof code === 'number' ? code : code === null && cancelled ? -15 : code,
        signal: signal || null,
        cancelled,
        spawnError: null,
        stderrTail: tail.join('\n'),
        runFinished,
      });
    });
  });
}

module.exports = {
  TOKEN_ENV_RE,
  LANGUAGES,
  GENERATORS,
  SOURCE_LINKS,
  SEARCH_QUERY_MAX_CHARS,
  SEARCH_LIMIT_MIN,
  SEARCH_LIMIT_MAX,
  SEARCH_LIMIT_DEFAULT,
  EXIT_CODE_MESSAGES,
  validateSource,
  validateOutDir,
  validateTokenEnv,
  validateLang,
  validateSearchQuery,
  validateLocalDirectory,
  buildGenerateArgs,
  buildUpdateArgs,
  buildSearchArgs,
  buildSearchEnv,
  buildChildEnv,
  parseSearchOutput,
  formatSearchHitItem,
  buildSearchQuickPickItems,
  resolveWorkspaceFile,
  redactSecrets,
  LineSplitter,
  formatProgressEvent,
  describeExitCode,
  runMwProcess,
};
