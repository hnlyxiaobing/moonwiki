'use strict';

const path = require('node:path');
const { StringDecoder } = require('node:string_decoder');

const TOKEN_ENV_RE = /^[A-Za-z_][A-Za-z0-9_]*$/;
const LANGUAGES = ['zh', 'en'];
const GENERATORS = ['llm', 'hybrid', 'deterministic'];
const SOURCE_LINKS = ['relative', 'remote', 'none'];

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
  if (source.includes('://') && !/^https:\/\//i.test(source) && !/^ssh:\/\//i.test(source)) {
    return '远程仓库 URL 仅允许 https:// 或 ssh:// 协议';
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
  EXIT_CODE_MESSAGES,
  validateSource,
  validateOutDir,
  validateTokenEnv,
  validateLang,
  buildGenerateArgs,
  buildUpdateArgs,
  buildChildEnv,
  redactSecrets,
  LineSplitter,
  formatProgressEvent,
  describeExitCode,
  runMwProcess,
};
