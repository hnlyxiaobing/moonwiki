'use strict';

const path = require('node:path');
const { EventEmitter } = require('node:events');
const { PassThrough } = require('node:stream');

class CancellationTokenSource {
  constructor() {
    this.token = {
      isCancellationRequested: false,
      onCancellationRequested: (cb) => {
        this.listeners.push(cb);
        return { dispose: () => {} };
      },
    };
    this.listeners = [];
  }

  fire() {
    this.token.isCancellationRequested = true;
    for (const cb of this.listeners.slice()) cb();
  }
}

function makeFakeChild(onKill) {
  const child = new EventEmitter();
  child.stdout = new PassThrough();
  child.stderr = new PassThrough();
  child.killed = false;
  child.kill = () => {
    child.killed = true;
    if (onKill) onKill(child);
    return true;
  };
  return child;
}

function makeMockContext(seed) {
  const secretsMap = new Map(Object.entries((seed && seed.secrets) || {}));
  const stateMap = new Map(Object.entries((seed && seed.state) || {}));
  return {
    secrets: {
      async get(k) {
        return secretsMap.has(k) ? secretsMap.get(k) : undefined;
      },
      async store(k, v) {
        secretsMap.set(k, v);
      },
      async delete(k) {
        secretsMap.delete(k);
      },
      _map: secretsMap,
    },
    globalState: {
      get(k, d) {
        return stateMap.has(k) ? stateMap.get(k) : d;
      },
      async update(k, v) {
        if (v === undefined) stateMap.delete(k);
        else stateMap.set(k, v);
      },
      _map: stateMap,
    },
    subscriptions: [],
  };
}

function makeMockVscode(options = {}) {
  const workspaceFolders = options.workspaceFolders || [];
  const config = Object.assign(
    { mwPath: 'mw-test', outDir: 'wiki', tokenEnv: 'DEEPSEEK_API_KEY' },
    options.config || {},
  );
  const state = {
    registered: new Map(),
    disposables: [],
    quickPicks: (options.quickPicks || []).slice(),
    inputBoxes: (options.inputBoxes || []).slice(),
    quickPickCalls: [],
    inputBoxCalls: [],
    errors: [],
    infos: [],
    warnings: [],
    openedDocs: [],
    shownDocs: [],
    shownDocOptions: [],
    revealedRanges: [],
    progressReports: [],
    progressOptions: [],
    outputChannels: [],
    existingFiles: new Set((options.existingFiles || []).map((p) => path.resolve(p))),
    onProgressStart: options.onProgressStart || null,
    lastTokenSource: null,
    lastEditor: null,
  };

  const nextFromQueue = (queue, arg) => {
    if (queue.length === 0) return undefined;
    const head = queue.shift();
    return typeof head === 'function' ? head(arg) : head;
  };

  class Position {
    constructor(line, character) {
      this.line = line;
      this.character = character;
    }
  }

  class Range {
    constructor(start, endOrStartChar, endLine, endChar) {
      if (typeof start === 'number') {
        this.start = new Position(start, endOrStartChar);
        this.end = new Position(endLine, endChar);
      } else {
        this.start = start;
        this.end = endOrStartChar;
      }
    }
  }

  const mock = {
    ProgressLocation: { Notification: 15 },
    ConfigurationTarget: { Global: 1 },
    TextEditorRevealType: { Default: 0, InCenter: 2, InCenterIfOutsideViewport: 1, AtTop: 3 },
    Position,
    Range,
    Uri: {
      file(p) {
        return { scheme: 'file', fsPath: path.resolve(p) };
      },
    },
    commands: {
      registerCommand(id, handler) {
        state.registered.set(id, handler);
        const d = { dispose() {} };
        state.disposables.push(d);
        return d;
      },
    },
    workspace: {
      workspaceFolders,
      getConfiguration(section) {
        return {
          get(key, fallback) {
            return Object.prototype.hasOwnProperty.call(config, key) ? config[key] : fallback;
          },
          async update(key, value) {
            config[key] = value;
          },
        };
      },
      fs: {
        async stat(uri) {
          if (!state.existingFiles.has(path.resolve(uri.fsPath))) {
            const err = new Error('FileNotFound');
            err.code = 'FileNotFound';
            throw err;
          }
          return { type: 1 };
        },
      },
      async openTextDocument(uri) {
        state.openedDocs.push(uri.fsPath);
        return { uri, fileName: uri.fsPath };
      },
    },
    window: {
      createOutputChannel(name) {
        const ch = {
          name,
          lines: [],
          appendLine(line) {
            this.lines.push(line);
          },
          append(text) {
            this.lines.push(text);
          },
          show() {},
          dispose() {},
        };
        state.outputChannels.push(ch);
        return ch;
      },
      async showQuickPick(items, opts) {
        state.quickPickCalls.push({ items, opts });
        return nextFromQueue(state.quickPicks, items);
      },
      async showInputBox(opts) {
        state.inputBoxCalls.push(opts);
        return nextFromQueue(state.inputBoxes, opts);
      },
      async showErrorMessage(msg) {
        state.errors.push(String(msg));
        return undefined;
      },
      async showInformationMessage(msg) {
        state.infos.push(String(msg));
        return undefined;
      },
      async showWarningMessage(msg) {
        state.warnings.push(String(msg));
        return undefined;
      },
      async withProgress(opts, task) {
        state.progressOptions.push(opts);
        const source = new CancellationTokenSource();
        state.lastTokenSource = source;
        const progress = {
          report(value) {
            state.progressReports.push(value);
          },
        };
        if (state.onProgressStart) state.onProgressStart(opts, source, progress);
        return task(progress, source.token);
      },
      async showTextDocument(doc, options) {
        state.shownDocs.push(doc);
        state.shownDocOptions.push(options || null);
        const editor = {
          document: doc,
          selection: options && options.selection ? options.selection : null,
          revealRange(range, revealType) {
            state.revealedRanges.push({ range, revealType });
          },
        };
        state.lastEditor = editor;
        return editor;
      },
    },
    _state: state,
    _config: config,
  };
  return mock;
}

function workspaceFolder(fsPath, name = 'repo') {
  return { name, uri: { scheme: 'file', fsPath } };
}

module.exports = {
  CancellationTokenSource,
  makeFakeChild,
  makeMockContext,
  makeMockVscode,
  workspaceFolder,
};
