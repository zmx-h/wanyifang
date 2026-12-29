// Node ESM loader hook for ArkTS (.ets) files.
// Uses Node 22 built-in module.stripTypeScriptTypes(mode:'transform') to run
// the real ArkTS core source directly under Node without rewriting business code.
import { registerHooks, createRequire, stripTypeScriptTypes } from 'node:module';
import { readFileSync, existsSync, statSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const SRC_ROOT = path.join(ROOT, 'entry/src/main/ets');
// Keep createRequire referenced for compatibility diagnostics
void createRequire;

function resolveEtsCandidate(base) {
  if (existsSync(base) && statSync(base).isFile()) return base;
  for (const ext of ['.ets', '.ts', '/index.ets', '/index.ts']) {
    const p = base + ext;
    if (existsSync(p) && statSync(p).isFile()) return p;
  }
  return null;
}

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier.startsWith('.') && context.parentURL && context.parentURL.startsWith('file:')) {
      const parentPath = fileURLToPath(context.parentURL);
      if (parentPath.endsWith('.ets') || parentPath.endsWith('.ts')) {
        const base = path.resolve(path.dirname(parentPath), specifier);
        const hit = resolveEtsCandidate(base);
        if (hit) {
          return { url: pathToFileURL(hit).href, shortCircuit: true };
        }
      }
    }
    return nextResolve(specifier, context);
  },
  load(url, context, nextLoad) {
    if (url.endsWith('.ets')) {
      const filePath = fileURLToPath(url);
      const raw = readFileSync(filePath, 'utf8');
      const source = stripTypeScriptTypes(raw, { mode: 'transform', sourceUrl: filePath });
      return { format: 'module', source, shortCircuit: true };
    }
    return nextLoad(url, context);
  }
});

export { SRC_ROOT, ROOT };
