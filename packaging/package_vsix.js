#!/usr/bin/env node
'use strict';

const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const zlib = require('node:zlib');

const REPO_ROOT = path.resolve(__dirname, '..');
const DEFAULT_EXT_DIR = path.join(REPO_ROOT, 'editors', 'vscode');
const REQUIRED_FILES = ['package.json', 'extension.js', 'lib/core.js', 'README.md'];
const EXCLUDED_DIRS = new Set(['.git', 'node_modules', 'test', 'dist', 'coverage']);
const EXCLUDED_FILES = new Set([
  '.gitignore',
  '.vscodeignore',
  '.DS_Store',
  'Thumbs.db',
  'package-lock.json',
  'yarn.lock',
  'pnpm-lock.yaml',
]);
const EXCLUDED_SUFFIXES = ['.test.js', '.vsix'];

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) {
      c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    table[n] = c >>> 0;
  }
  return table;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) {
    c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function xmlEscape(value) {
  return String(value === undefined || value === null ? '' : value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

function readJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

function readRepoVersion(root) {
  const modPath = path.join(root, 'moon.mod');
  if (!fs.existsSync(modPath)) return null;
  const text = fs.readFileSync(modPath, 'utf8');
  const match = /^\s*version\s*=\s*"([^"]+)"/m.exec(text);
  return match ? match[1] : null;
}

function validatePackageJson(pkg, extDir) {
  const fail = (msg) => {
    throw new Error(`invalid extension package.json: ${msg}`);
  };
  if (!pkg || typeof pkg !== 'object' || Array.isArray(pkg)) fail('not an object');
  for (const field of ['name', 'publisher', 'version', 'main', 'license']) {
    if (typeof pkg[field] !== 'string' || !pkg[field].trim()) {
      fail(`missing string field "${field}"`);
    }
  }
  if (!/^[a-z0-9][a-z0-9-]*$/.test(pkg.name)) fail(`invalid name "${pkg.name}"`);
  if (!/^[a-z0-9][a-z0-9-]*$/.test(pkg.publisher)) fail(`invalid publisher "${pkg.publisher}"`);
  if (!/^\d+\.\d+\.\d+$/.test(pkg.version)) fail(`version must be X.Y.Z numeric semver, got "${pkg.version}"`);
  if (!pkg.engines || typeof pkg.engines.vscode !== 'string' || !pkg.engines.vscode.trim()) {
    fail('missing engines.vscode');
  }
  if (pkg.license !== 'Apache-2.0') fail(`license must be Apache-2.0, got "${pkg.license}"`);
  if ((pkg.dependencies && Object.keys(pkg.dependencies).length > 0) ||
      (pkg.devDependencies && Object.keys(pkg.devDependencies).length > 0)) {
    fail('third-party dependencies are not allowed in the zero-dependency extension');
  }
  const mainAbs = path.resolve(extDir, pkg.main);
  const rel = path.relative(path.resolve(extDir), mainAbs);
  if (!rel || rel.startsWith('..') || path.isAbsolute(rel)) fail(`main escapes extension dir: ${pkg.main}`);
  if (!fs.existsSync(mainAbs)) fail(`main file missing: ${pkg.main}`);
  return { mainRel: rel.split(path.sep).join('/') };
}

function collectExtensionFiles(extDir) {
  const out = [];
  const walk = (dir, rel) => {
    const names = fs.readdirSync(dir, { withFileTypes: true })
      .map((entry) => entry.name)
      .sort();
    for (const name of names) {
      const abs = path.join(dir, name);
      const relPath = rel ? `${rel}/${name}` : name;
      const stat = fs.lstatSync(abs);
      if (stat.isSymbolicLink()) {
        throw new Error(`symbolic link is not allowed in extension package: ${relPath}`);
      }
      if (stat.isDirectory()) {
        if (EXCLUDED_DIRS.has(name)) continue;
        walk(abs, relPath);
        continue;
      }
      if (!stat.isFile()) continue;
      if (name.startsWith('.')) continue;
      if (EXCLUDED_FILES.has(name)) continue;
      if (EXCLUDED_SUFFIXES.some((suffix) => name.endsWith(suffix))) continue;
      out.push({ name: relPath, data: fs.readFileSync(abs) });
    }
  };
  walk(extDir, '');
  for (const required of REQUIRED_FILES) {
    if (!out.some((entry) => entry.name === required)) {
      throw new Error(`required extension file missing: ${required}`);
    }
  }
  out.sort((a, b) => a.name.localeCompare(b.name));
  return out;
}

function buildManifestXml(pkg) {
  const tags = Array.isArray(pkg.keywords) ? pkg.keywords.join(',') : '';
  const categories = Array.isArray(pkg.categories) ? pkg.categories.join(',') : '';
  return [
    '<?xml version="1.0" encoding="utf-8"?>',
    '<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011" xmlns:d="http://schemas.microsoft.com/developer/vsx-schema-design/2011">',
    '  <Metadata>',
    `    <Identity Language="en-US" Id="${xmlEscape(pkg.name)}" Version="${xmlEscape(pkg.version)}" Publisher="${xmlEscape(pkg.publisher)}" />`,
    `    <DisplayName>${xmlEscape(pkg.displayName || pkg.name)}</DisplayName>`,
    `    <Description xml:space="preserve">${xmlEscape(pkg.description || '')}</Description>`,
    `    <Tags>${xmlEscape(tags)}</Tags>`,
    `    <Categories>${xmlEscape(categories)}</Categories>`,
    '    <GalleryFlags>Public</GalleryFlags>',
    '    <Properties>',
    `      <Property Id="Microsoft.VisualStudio.Code.Engine" Value="${xmlEscape(pkg.engines.vscode)}" />`,
    '      <Property Id="Microsoft.VisualStudio.Code.ExtensionDependencies" Value="" />',
    '      <Property Id="Microsoft.VisualStudio.Code.ExtensionPack" Value="" />',
    '      <Property Id="Microsoft.VisualStudio.Code.ExtensionKind" Value="workspace" />',
    '      <Property Id="Microsoft.VisualStudio.Code.LocalizedLanguages" Value="" />',
    '    </Properties>',
    '    <License>extension/LICENSE.txt</License>',
    '  </Metadata>',
    '  <Installation>',
    '    <InstallationTarget Id="Microsoft.VisualStudio.Code" />',
    '  </Installation>',
    '  <Dependencies />',
    '  <Assets>',
    '    <Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true" />',
    '    <Asset Type="Microsoft.VisualStudio.Services.Content.Details" Path="extension/README.md" Addressable="true" />',
    '    <Asset Type="Microsoft.VisualStudio.Services.Content.License" Path="extension/LICENSE.txt" Addressable="true" />',
    '  </Assets>',
    '</PackageManifest>',
    '',
  ].join('\n');
}

function buildContentTypesXml() {
  return [
    '<?xml version="1.0" encoding="utf-8"?>',
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">',
    '  <Default Extension=".json" ContentType="application/json" />',
    '  <Default Extension=".js" ContentType="application/javascript" />',
    '  <Default Extension=".md" ContentType="text/markdown" />',
    '  <Default Extension=".txt" ContentType="text/plain" />',
    '  <Default Extension=".vsixmanifest" ContentType="text/xml" />',
    '</Types>',
    '',
  ].join('\n');
}

function writeZip(entries) {
  const localParts = [];
  const centralParts = [];
  let offset = 0;
  const dosTime = 0;
  const dosDate = 0x0021;
  for (const entry of entries) {
    const nameBuf = Buffer.from(entry.name, 'utf8');
    const data = Buffer.isBuffer(entry.data) ? entry.data : Buffer.from(entry.data);
    const compressed = zlib.deflateRawSync(data, { level: 9 });
    const crc = crc32(data);
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt16LE(0x0800, 6);
    local.writeUInt16LE(8, 8);
    local.writeUInt16LE(dosTime, 10);
    local.writeUInt16LE(dosDate, 12);
    local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(compressed.length, 18);
    local.writeUInt32LE(data.length, 22);
    local.writeUInt16LE(nameBuf.length, 26);
    local.writeUInt16LE(0, 28);
    localParts.push(local, nameBuf, compressed);

    const central = Buffer.alloc(46);
    central.writeUInt32LE(0x02014b50, 0);
    central.writeUInt16LE(20, 4);
    central.writeUInt16LE(20, 6);
    central.writeUInt16LE(0x0800, 8);
    central.writeUInt16LE(8, 10);
    central.writeUInt16LE(dosTime, 12);
    central.writeUInt16LE(dosDate, 14);
    central.writeUInt32LE(crc, 16);
    central.writeUInt32LE(compressed.length, 20);
    central.writeUInt32LE(data.length, 24);
    central.writeUInt16LE(nameBuf.length, 28);
    central.writeUInt16LE(0, 30);
    central.writeUInt16LE(0, 32);
    central.writeUInt16LE(0, 34);
    central.writeUInt16LE(0, 36);
    central.writeUInt32LE(0, 38);
    central.writeUInt32LE(offset, 42);
    centralParts.push(central, nameBuf);
    offset += local.length + nameBuf.length + compressed.length;
  }
  const centralBuf = Buffer.concat(centralParts);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(0, 4);
  eocd.writeUInt16LE(0, 6);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(centralBuf.length, 12);
  eocd.writeUInt32LE(offset, 16);
  eocd.writeUInt16LE(0, 20);
  return Buffer.concat([...localParts, centralBuf, eocd]);
}

function readZip(buf) {
  let eocd = -1;
  for (let i = buf.length - 22; i >= 0; i--) {
    if (buf.readUInt32LE(i) === 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw new Error('zip: EOCD not found');
  const count = buf.readUInt16LE(eocd + 10);
  const cdSize = buf.readUInt32LE(eocd + 12);
  const cdOffset = buf.readUInt32LE(eocd + 16);
  if (cdOffset + cdSize > buf.length) throw new Error('zip: central directory out of range');
  const entries = new Map();
  let pos = cdOffset;
  for (let i = 0; i < count; i++) {
    if (buf.readUInt32LE(pos) !== 0x02014b50) throw new Error('zip: bad central directory header');
    const method = buf.readUInt16LE(pos + 10);
    const crc = buf.readUInt32LE(pos + 16);
    const compSize = buf.readUInt32LE(pos + 20);
    const uncompSize = buf.readUInt32LE(pos + 24);
    const nameLen = buf.readUInt16LE(pos + 28);
    const extraLen = buf.readUInt16LE(pos + 30);
    const commentLen = buf.readUInt16LE(pos + 32);
    const localOffset = buf.readUInt32LE(pos + 42);
    const name = buf.subarray(pos + 46, pos + 46 + nameLen).toString('utf8');
    if (buf.readUInt32LE(localOffset) !== 0x04034b50) throw new Error('zip: bad local file header');
    const localNameLen = buf.readUInt16LE(localOffset + 26);
    const localExtraLen = buf.readUInt16LE(localOffset + 28);
    const dataStart = localOffset + 30 + localNameLen + localExtraLen;
    const comp = buf.subarray(dataStart, dataStart + compSize);
    let data;
    if (method === 0) data = Buffer.from(comp);
    else if (method === 8) data = zlib.inflateRawSync(comp);
    else throw new Error(`zip: unsupported compression method ${method}`);
    if (data.length !== uncompSize) throw new Error(`zip: size mismatch for ${name}`);
    if (crc32(data) !== crc) throw new Error(`zip: crc mismatch for ${name}`);
    entries.set(name, data);
    pos += 46 + nameLen + extraLen + commentLen;
  }
  return entries;
}

function buildVsix(options) {
  const opts = options || {};
  const root = path.resolve(opts.root || REPO_ROOT);
  const extDir = path.resolve(opts.extDir || DEFAULT_EXT_DIR);
  const pkg = readJson(path.join(extDir, 'package.json'));
  validatePackageJson(pkg, extDir);
  const allowMismatch = options.allowVersionMismatch === true;
  const expectVersion = options.expectVersion || null;
  if (expectVersion && pkg.version !== expectVersion) {
    throw new Error(`version mismatch: package.json=${pkg.version} expected=${expectVersion}`);
  }
  const repoVersion = readRepoVersion(root);
  if (!allowMismatch && repoVersion && repoVersion !== pkg.version) {
    throw new Error(
      `version sync failed: extension package.json=${pkg.version} but moon.mod=${repoVersion} (use --allow-version-mismatch to override)`,
    );
  }
  const licensePath = path.join(root, 'LICENSE');
  if (!fs.existsSync(licensePath)) throw new Error(`root LICENSE not found at ${licensePath}`);
  const files = collectExtensionFiles(extDir);
  if (!files.some((entry) => entry.name === 'package.json')) {
    throw new Error('package.json missing from collected files');
  }
  const entries = [
    { name: '[Content_Types].xml', data: Buffer.from(buildContentTypesXml(), 'utf8') },
    { name: 'extension.vsixmanifest', data: Buffer.from(buildManifestXml(pkg), 'utf8') },
  ];
  for (const entry of files) {
    entries.push({ name: `extension/${entry.name}`, data: entry.data });
  }
  entries.push({ name: 'extension/LICENSE.txt', data: fs.readFileSync(licensePath) });
  entries.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  for (let i = 1; i < entries.length; i++) {
    if (entries[i].name === entries[i - 1].name) {
      throw new Error(`duplicate VSIX entry: ${entries[i].name}`);
    }
  }
  const zip = writeZip(entries);
  const outPath = path.resolve(
    opts.outPath || path.join(root, 'packaging', 'dist', `${pkg.name}-${pkg.version}.vsix`),
  );
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, zip);
  const sha256 = crypto.createHash('sha256').update(zip).digest('hex');
  return {
    outPath,
    bytes: zip.length,
    sha256,
    version: pkg.version,
    name: pkg.name,
    publisher: pkg.publisher,
    entries: entries.map((entry) => entry.name),
  };
}

function selfTest() {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'moonwiki-vsix-'));
  try {
    const outA = path.join(tmp, 'a.vsix');
    const outB = path.join(tmp, 'b.vsix');
    const first = buildVsix({ outPath: outA });
    const second = buildVsix({ outPath: outB });
    const bufA = fs.readFileSync(outA);
    const bufB = fs.readFileSync(outB);
    if (!bufA.equals(bufB)) throw new Error('self-test: VSIX output is not deterministic');
    if (first.sha256 !== second.sha256) throw new Error('self-test: sha256 differs between builds');
    const entries = readZip(bufA);
    for (const required of [
      '[Content_Types].xml',
      'extension.vsixmanifest',
      'extension/package.json',
      'extension/extension.js',
      'extension/lib/core.js',
      'extension/README.md',
      'extension/LICENSE.txt',
    ]) {
      if (!entries.has(required)) throw new Error(`self-test: missing VSIX entry ${required}`);
    }
    for (const name of entries.keys()) {
      if (name.startsWith('extension/test/') || name.includes('.test.js') ||
          name.includes('node_modules/') || name.endsWith('.vsix') || name.includes('.gitignore')) {
        throw new Error(`self-test: forbidden VSIX entry ${name}`);
      }
    }
    const packagedPkg = JSON.parse(entries.get('extension/package.json').toString('utf8'));
    if (packagedPkg.name !== first.name || packagedPkg.version !== first.version) {
      throw new Error('self-test: packaged package.json mismatch');
    }
    if (packagedPkg.license !== 'Apache-2.0') throw new Error('self-test: packaged license mismatch');
    if (!entries.get('extension/LICENSE.txt').equals(fs.readFileSync(path.join(REPO_ROOT, 'LICENSE')))) {
      throw new Error('self-test: packaged LICENSE differs from root LICENSE');
    }
    const manifest = entries.get('extension.vsixmanifest').toString('utf8');
    if (!manifest.includes(`Id="${first.name}" Version="${first.version}" Publisher="${first.publisher}"`)) {
      throw new Error('self-test: manifest identity mismatch');
    }
    if (!manifest.includes('Microsoft.VisualStudio.Code.Manifest') ||
        !manifest.includes('Microsoft.VisualStudio.Services.Content.License')) {
      throw new Error('self-test: manifest assets missing');
    }
    const contentTypes = entries.get('[Content_Types].xml').toString('utf8');
    if (!contentTypes.includes('application/json') || !contentTypes.includes('.vsixmanifest')) {
      throw new Error('self-test: content types incomplete');
    }
    const badRoot = path.join(tmp, 'bad');
    const badExt = path.join(badRoot, 'ext');
    fs.mkdirSync(badExt, { recursive: true });
    fs.writeFileSync(path.join(badRoot, 'LICENSE'), 'license\n');
    fs.writeFileSync(path.join(badRoot, 'moon.mod'), 'version = "9.9.9"\n');
    fs.writeFileSync(
      path.join(badExt, 'package.json'),
      JSON.stringify({
        name: 'bad', publisher: 'bad', version: '9.9.9', license: 'Apache-2.0',
        engines: { vscode: '^1.85.0' }, main: './missing.js',
      }),
    );
    let failed = false;
    try {
      buildVsix({ root: badRoot, extDir: badExt, outPath: path.join(tmp, 'bad.vsix') });
    } catch (err) {
      failed = /main file missing/.test(String(err && err.message ? err.message : err));
    }
    if (!failed) throw new Error('self-test: missing main file was not rejected');
    console.log(`self-test OK (${first.name}-${first.version}.vsix entries=${entries.size} sha256=${first.sha256})`);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

function usage() {
  console.log([
    'usage: node packaging/package_vsix.js [--out <file>] [--out-dir <dir>] [--extension-dir <dir>]',
    '                                       [--expect-version <X.Y.Z>] [--allow-version-mismatch]',
    '       node packaging/package_vsix.js --self-test',
  ].join('\n'));
}

function parseArgs(argv) {
  const opts = {};
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === '--self-test') opts.selfTest = true;
    else if (arg === '--help' || arg === '-h') opts.help = true;
    else if (arg === '--out') opts.outPath = argv[++i];
    else if (arg === '--out-dir') opts.outDir = argv[++i];
    else if (arg === '--extension-dir') opts.extDir = argv[++i];
    else if (arg === '--expect-version') opts.expectVersion = argv[++i];
    else if (arg === '--allow-version-mismatch') opts.allowVersionMismatch = true;
    else throw new Error(`unknown argument: ${arg}`);
    if ((arg === '--out' || arg === '--out-dir' || arg === '--extension-dir' || arg === '--expect-version') &&
        !argv[i]) {
      throw new Error(`missing value for ${arg}`);
    }
  }
  return opts;
}

function main() {
  let opts;
  try {
    opts = parseArgs(process.argv.slice(2));
  } catch (err) {
    console.error(err.message);
    usage();
    return 1;
  }
  if (opts.help) {
    usage();
    return 0;
  }
  try {
    if (opts.selfTest) {
      selfTest();
      return 0;
    }
    if (opts.outPath && opts.outDir) throw new Error('use either --out or --out-dir, not both');
    const extDir = opts.extDir ? path.resolve(opts.extDir) : DEFAULT_EXT_DIR;
    let outPath = opts.outPath ? path.resolve(opts.outPath) : null;
    if (!outPath) {
      const pkg = readJson(path.join(extDir, 'package.json'));
      const outDir = opts.outDir ? path.resolve(opts.outDir) : path.join(REPO_ROOT, 'packaging', 'dist');
      outPath = path.join(outDir, `${pkg.name}-${pkg.version}.vsix`);
    }
    const result = buildVsix({
      extDir,
      outPath,
      expectVersion: opts.expectVersion || null,
      allowVersionMismatch: opts.allowVersionMismatch === true,
    });
    console.log(`vsix: ${result.outPath}`);
    console.log(`extension: ${result.publisher}.${result.name}@${result.version}`);
    console.log(`bytes: ${result.bytes}`);
    console.log(`sha256: ${result.sha256}`);
    console.log(`entries: ${result.entries.length}`);
    return 0;
  } catch (err) {
    console.error(`package_vsix: ${err && err.message ? err.message : err}`);
    return 1;
  }
}

if (require.main === module) {
  process.exitCode = main();
}

module.exports = { buildVsix, readZip, crc32, validatePackageJson };
