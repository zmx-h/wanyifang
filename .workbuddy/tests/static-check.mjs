// 静态校验：index.json imports 相对引用 + 配置文件 JSON/JSON5 可解析性
import { readFileSync, existsSync, statSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const results = [];

function record(group, name, ok, detail = '') {
  results.push({ group, name, ok, detail });
  console.log(`${ok ? 'PASS' : 'FAIL'} [${group}] ${name}${detail ? ' :: ' + detail : ''}`);
}

// ---- 1. index.json imports 校验 ----
const indexPath = path.join(ROOT, '.workbuddy/code-index/index.json');
const idx = JSON.parse(readFileSync(indexPath, 'utf8'));
const srcRoot = path.join(ROOT, idx.root || 'entry/src/main/ets');

let importCount = 0;
for (const f of idx.files) {
  const filePath = path.join(srcRoot, f.path);
  record('index-file', f.path, existsSync(filePath) && statSync(filePath).isFile(),
    existsSync(filePath) ? '' : '索引文件不存在');
  for (const imp of (f.imports || [])) {
    importCount++;
    const target = path.resolve(srcRoot, imp);
    const ok = imp.endsWith('.ets') && existsSync(target) && statSync(target).isFile();
    record('index-import', `${f.path} -> ${imp}`, ok,
      ok ? '' : `目标不存在或非 .ets: ${target}`);
  }
}

// 从 index.json 的 lines 中交叉检查源码里真实相对 import 语句
const importLineRe = /^\s*import\s+(?:type\s+)?(?:.*?\s+from\s+)?['"](\.[^'"]+)['"]/;
let srcImportCount = 0;
for (const f of idx.files) {
  for (let i = 0; i < (f.lines || []).length; i++) {
    const m = f.lines[i].match(importLineRe);
    if (!m) continue;
    srcImportCount++;
    const spec = m[1];
    const base = path.resolve(path.dirname(path.join(srcRoot, f.path)), spec);
    const candidates = spec.endsWith('.ets') || spec.endsWith('.ts')
      ? [base]
      : [base + '.ets', base + '.ts', path.join(base, 'index.ets')];
    const hit = candidates.find(p => existsSync(p) && statSync(p).isFile());
    record('src-import', `${f.path}:${i + 1} -> ${spec}`, !!hit,
      hit ? '' : `解析失败: ${candidates.join(', ')}`);
  }
}

// ---- 2. JSON / JSON5 配置可解析 ----
// 轻量 JSON5 子集解析器：去注释、为裸键加引号、去尾逗号、单引号转双引号
function parseJson5(text) {
  let s = text.replace(/^\uFEFF/, '');
  // 移除 /* */ 与 // 注释（注意不要破坏字符串中的 //）
  let out = '';
  let inStr = false, quote = '', escaped = false;
  for (let i = 0; i < s.length; i++) {
    const c = s[i], n = s[i + 1];
    if (inStr) {
      out += c;
      if (escaped) escaped = false;
      else if (c === '\\') escaped = true;
      else if (c === quote) inStr = false;
      continue;
    }
    if (c === '"' || c === "'") { inStr = true; quote = c; out += (c === "'" ? '"' : c); continue; }
    if (c === '/' && n === '/') { while (i < s.length && s[i] !== '\n') i++; out += '\n'; continue; }
    if (c === '/' && n === '*') { i += 2; while (i < s.length && !(s[i] === '*' && s[i + 1] === '/')) i++; i++; continue; }
    out += c;
  }
  // 裸键加引号（行首或 {/, 后的标识符）
  out = out.replace(/([{,]\s*)([A-Za-z_$][A-Za-z0-9_$]*)(\s*:)/g, '$1"$2"$3');
  // 尾逗号
  out = out.replace(/,\s*([}\]])/g, '$1');
  return JSON.parse(out);
}

const configs = [
  'AppScope/app.json5',
  'entry/src/main/module.json5',
  'entry/src/main/resources/base/profile/main_pages.json',
  'oh-package.json5',
  'entry/oh-package.json5',
  'build-profile.json5',
  'code-linter.json5'
];
for (const rel of configs) {
  const full = path.join(ROOT, rel);
  try {
    const data = rel.endsWith('.json5') ? parseJson5(readFileSync(full, 'utf8')) : JSON.parse(readFileSync(full, 'utf8'));
    record('config', rel, data !== null && typeof data === 'object', `keys=${Object.keys(data).join(',')}`);
  } catch (e) {
    record('config', rel, false, String(e.message));
  }
}

const passed = results.filter(r => r.ok).length;
console.log(`\nSTATIC SUMMARY: total=${results.length} pass=${passed} fail=${results.length - passed} (index imports=${importCount}, src imports=${srcImportCount}, configs=${configs.length})`);
if (results.length - passed > 0) process.exitCode = 1;
