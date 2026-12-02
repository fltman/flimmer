#!/usr/bin/env node
// Lists every npm package in the standalone payload (the server the app bundles), with its
// version and licence, and keeps that list in THIRD_PARTY_NOTICES.md.
//
//   node Tools/third-party-notices.mjs <payload>            rewrite the generated section
//   node Tools/third-party-notices.mjs <payload> --check    fail if the section is out of date,
//                                                           if anything may not ship, or if a
//                                                           native library in the payload is
//                                                           not named in the notices
//   node Tools/third-party-notices.mjs <payload> --print    print the section, change nothing
//   node Tools/third-party-notices.mjs --words [<file>…]    only the wording check (below), on
//                                                           the notices or on the files given;
//                                                           needs no payload
//
// <payload> is what videoproducer's server/scripts/build-standalone-payload.sh builds
// (Tools/release.sh: build/local-payload). Each package's own licence file stays beside it in
// the bundle (Contents/Resources/server/node_modules/<name>/); the table names it.
//
// What may ship: MIT, ISC, BSD, Apache-2.0, LGPL and MPL. Other permissive licences are
// FLAGGED (listed for a person to read). GPL, AGPL, "UNLICENSED" and packages that state no
// licence are BLOCKERS: the script exits 1 and release.sh stops.
//
// Native code. The npm list says nothing about what a prebuilt add-on brings with it (canvas
// ships 30 libraries beside its add-on, each with its own licence). So --check also finds
// every Mach-O file in the payload, by content, and requires its file name to be written in
// the hand-written part of THIRD_PARTY_NOTICES.md, in backticks: the whole name
// (`canvas.node`, `libvips-cpp.8.17.3.dylib`) or, for a library, the name without `.dylib`
// (`libcairo.2`). A new library, or one whose version is in its name and changed, stops the
// release until a person has written down what it is and under which licence.
//
// Wording. The notices say what is known and how it was established, or that it is not
// known. They may not say that something is so "probably": --check (and --words) fails on
// "probably", "probable" and "troligen" in THIRD_PARTY_NOTICES.md and in
// Licenses/native/SOURCES.txt, outside quoted licence texts (fenced blocks and block quotes).
import { readdirSync, readFileSync, writeFileSync, existsSync, statSync, lstatSync, openSync, readSync, closeSync } from 'node:fs';
import { join, relative, dirname, basename } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const NOTICES = join(ROOT, 'THIRD_PARTY_NOTICES.md');
const BEGIN = '<!-- BEGIN GENERATED: npm packages (Tools/third-party-notices.mjs) -->';
const END = '<!-- END GENERATED: npm packages -->';

// MARK: - Wording

const WORDING_FILES = [NOTICES, join(ROOT, 'Licenses', 'native', 'SOURCES.txt')];
/** Lines of `text` that guess (`probably`, `probable`, `troligen`), outside fenced blocks and block quotes. */
function guesses(text) {
  const found = [];
  let fenced = false;
  text.split('\n').forEach((line, index) => {
    if (/^\s*(```|~~~)/.test(line)) { fenced = !fenced; return; }
    if (fenced || /^\s*>/.test(line)) return;
    const match = /\b(probabl[ey]|troligen)\b/i.exec(line);
    if (match) found.push({ line: index + 1, word: match[1], text: line.trim().slice(0, 120) });
  });
  return found;
}
/** Prints every guess in `files`; true when there is none. */
function wordingIsPlain(files) {
  let plain = true;
  for (const file of files) {
    if (!existsSync(file)) { console.error(`Wording check: ${file} does not exist.`); plain = false; continue; }
    for (const g of guesses(readFileSync(file, 'utf8'))) {
      console.error(`${relative(ROOT, file)}:${g.line}: "${g.word}": say what is known and how, or that it is not known. (${g.text})`);
      plain = false;
    }
  }
  return plain;
}

const args = process.argv.slice(2);
if (args.includes('--words')) {
  const files = args.filter((a) => !a.startsWith('--'));
  const plain = wordingIsPlain(files.length ? files : WORDING_FILES);
  if (plain) console.log(`wording: no "probably", "probable" or "troligen" in ${files.length ? files.length : WORDING_FILES.length} file(s)`);
  process.exit(plain ? 0 : 1);
}
const mode = args.includes('--check') ? 'check' : args.includes('--print') ? 'print' : 'write';
const payload = args.find((a) => !a.startsWith('--'));
if (!payload || !existsSync(join(payload, 'node_modules'))) {
  console.error('usage: third-party-notices.mjs <payload folder with node_modules> [--check|--print]');
  process.exit(2);
}

// MARK: - Licences

const OK = [/^MIT(-0)?$/, /^ISC$/, /^BSD-[23]-Clause(-Clear)?$/, /^0BSD$/, /^BSD$/, /^Apache-2\.0$/, /^LGPL-[\d.]+(-only|-or-later|\+)?$/, /^MPL-[\d.]+$/];
const BLOCK = [/^A?GPL/, /^UNLICENSED$/i, /^SEE LICEN[SC]E/i, /^UNKNOWN$/, /^$/];
/** 'ok' | 'flagged' | 'blocker' for one licence id. */
const classifyId = (id) => (OK.some((re) => re.test(id)) ? 'ok' : BLOCK.some((re) => re.test(id)) ? 'blocker' : 'flagged');
const worst = (a, b) => (['ok', 'flagged', 'blocker'].indexOf(a) > ['ok', 'flagged', 'blocker'].indexOf(b) ? a : b);
const best = (a, b) => (worst(a, b) === a ? b : a);
/** An SPDX expression: with OR the best alternative counts, with AND every part must pass. */
function classify(expression) {
  const text = expression.replace(/[()]/g, ' ').trim();
  if (!text) return 'blocker';
  return text.split(/\s+OR\s+/i).map((alternative) =>
    alternative.split(/\s+AND\s+/i).map((id) => classifyId(id.trim())).reduce(worst, 'ok')).reduce(best, 'blocker');
}
function licenceOf(pkg) {
  const raw = pkg.license ?? pkg.licence ?? pkg.licenses;
  if (typeof raw === 'string') return raw.trim();
  if (Array.isArray(raw)) return raw.map((l) => (typeof l === 'string' ? l : l?.type)).filter(Boolean).join(' OR ');
  if (raw && typeof raw === 'object' && raw.type) return String(raw.type);
  return '';
}

// MARK: - The packages in the payload

/** Every installed package: a folder in a node_modules (or in one of its @scopes) with a name and a version. */
function packages(nodeModules, found = []) {
  for (const entry of readdirSync(nodeModules).sort()) {
    if (entry.startsWith('.')) continue;
    const dir = join(nodeModules, entry);
    if (!statSync(dir).isDirectory()) continue;
    if (entry.startsWith('@')) {
      for (const scoped of readdirSync(dir).sort()) add(join(dir, scoped), found);
    } else add(dir, found);
  }
  return found;
}
function add(dir, found) {
  const manifest = join(dir, 'package.json');
  if (!existsSync(manifest)) return;
  let pkg;
  try { pkg = JSON.parse(readFileSync(manifest, 'utf8')); } catch { return; }
  if (pkg.name && pkg.version) {
    const files = readdirSync(dir).filter((f) => /^(LICEN[SC]E|COPYING|NOTICE|UNLICENSE)/i.test(f)).sort();
    found.push({ name: pkg.name, version: pkg.version, licence: licenceOf(pkg), dir: relative(payload, dir), files });
  }
  if (existsSync(join(dir, 'node_modules'))) packages(join(dir, 'node_modules'), found);
}

const all = packages(join(payload, 'node_modules'));
// The same name and version installed twice (nested) is one line.
const unique = [...new Map(all.map((p) => [`${p.name}@${p.version}`, p])).values()]
  .sort((a, b) => a.name.localeCompare(b.name, 'en') || a.version.localeCompare(b.version, 'en', { numeric: true }));
for (const p of unique) p.status = classify(p.licence);
const blockers = unique.filter((p) => p.status === 'blocker');
const flagged = unique.filter((p) => p.status === 'flagged');
const withoutFile = unique.filter((p) => p.files.length === 0);

// MARK: - Native libraries and add-ons

/** Is this file a Mach-O binary (thin, either byte order and width, or universal)? By content. */
function isMachO(file) {
  const head = Buffer.alloc(8);
  let fd;
  try { fd = openSync(file, 'r'); if (readSync(fd, head, 0, 8, 0) < 8) return false; } catch { return false; } finally { if (fd !== undefined) closeSync(fd); }
  const magic = head.readUInt32BE(0);
  if ([0xfeedface, 0xfeedfacf, 0xcefaedfe, 0xcffaedfe].includes(magic)) return true;
  // Universal: the same magic as a Java class file, which has a version where this has a small count.
  return (magic === 0xcafebabe || magic === 0xcafebabf) && head.readUInt32BE(4) > 0 && head.readUInt32BE(4) < 32;
}
/** Every Mach-O file under `dir`, as paths relative to the payload. Symbolic links are not followed. */
function machOFiles(dir, found = []) {
  for (const entry of readdirSync(dir).sort()) {
    const path = join(dir, entry);
    const stat = lstatSync(path);
    if (stat.isSymbolicLink()) continue;
    if (stat.isDirectory()) machOFiles(path, found);
    else if (stat.isFile() && stat.size >= 8 && isMachO(path)) found.push(relative(payload, path));
  }
  return found;
}
/** The names under which the notices may mention a native file: its file name, and a library's name without `.dylib`. */
function nativeNames(file) {
  const name = basename(file);
  return name.endsWith('.dylib') ? [name, name.slice(0, -'.dylib'.length)] : [name];
}
/** The native files whose name is not written, in backticks, in `text`. */
function unlistedNatives(files, text) {
  return files.filter((file) => !nativeNames(file).some((name) => text.includes(`\`${name}\``)));
}

// MARK: - The section

const counts = new Map();
for (const p of unique) counts.set(p.licence || '(none stated)', (counts.get(p.licence || '(none stated)') ?? 0) + 1);
const lines = [
  BEGIN,
  '',
  `${unique.length} packages. By licence: ${[...counts].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).map(([l, n]) => `${l} (${n})`).join(', ')}.`,
  '',
  blockers.length
    ? `**BLOCKERS, may not ship:** ${blockers.map((p) => `\`${p.name}@${p.version}\` (${p.licence || 'no licence stated'})`).join(', ')}.`
    : 'No package is under the GPL or AGPL, and none is without a stated licence.',
  '',
  flagged.length
    ? `Flagged, because the licence is not MIT, ISC, BSD, Apache-2.0, LGPL or MPL (each is read and described under "Flagged npm licences" above): ${flagged.map((p) => `\`${p.name}@${p.version}\` (${p.licence})`).join(', ')}.`
    : 'Every package is under MIT, ISC, BSD, Apache-2.0, LGPL or MPL.',
  '',
  withoutFile.length
    ? `Without a licence file of their own in the package (the licence is the one their \`package.json\` states; the standard texts follow this list): ${withoutFile.map((p) => `\`${p.name}\``).join(', ')}.`
    : 'Every package has its licence file beside it.',
  '',
  '| Package | Version | Licence | Licence file in `Contents/Resources/server/` |',
  '|---|---|---|---|',
  ...unique.map((p) => `| ${p.name} | ${p.version} | ${p.licence || '**none stated**'}${p.status === 'flagged' ? ' (flagged)' : p.status === 'blocker' ? ' (**BLOCKER**)' : ''} | ${p.files.length ? p.files.map((f) => `\`${p.dir}/${f}\``).join(', ') : 'none'} |`),
  '',
  END,
];
const section = lines.join('\n');

if (mode === 'print') { console.log(section); process.exit(blockers.length ? 1 : 0); }
const current = existsSync(NOTICES) ? readFileSync(NOTICES, 'utf8') : '';
const from = current.indexOf(BEGIN), to = current.indexOf(END);
if (from < 0 || to < from) { console.error(`THIRD_PARTY_NOTICES.md has no generated section (${BEGIN} … ${END}).`); process.exit(1); }
const updated = current.slice(0, from) + section + current.slice(to + END.length);
const summary = `${unique.length} npm packages: ${unique.length - flagged.length - blockers.length} under MIT/ISC/BSD/Apache-2.0/LGPL/MPL, ${flagged.length} flagged, ${blockers.length} blockers`;
if (mode === 'check') {
  let bad = false;
  if (updated !== current) {
    console.error('THIRD_PARTY_NOTICES.md does not match the payload. Run: node Tools/third-party-notices.mjs <payload>, read the difference, and commit.');
    bad = true;
  }
  // A flagged licence must have been read by a person: it is named in the hand-written part.
  const handWritten = current.slice(0, from);
  for (const p of flagged) {
    if (!handWritten.includes(`\`${p.name}\``)) { console.error(`Flagged and not described in THIRD_PARTY_NOTICES.md: ${p.name}@${p.version} (${p.licence}).`); bad = true; }
  }
  for (const p of blockers) { console.error(`BLOCKER: ${p.name}@${p.version} (${p.licence || 'no licence stated'}) may not ship.`); bad = true; }
  // Every native library and add-on in the payload is named in the hand-written part.
  const natives = machOFiles(payload);
  const unlisted = unlistedNatives(natives, handWritten);
  for (const file of unlisted) {
    console.error(`Native library not in THIRD_PARTY_NOTICES.md: ${file} (write \`${nativeNames(file).at(-1)}\` there, with what it is, its version and its licence).`);
    bad = true;
  }
  if (!wordingIsPlain(WORDING_FILES)) bad = true;
  if (natives.length === 0) { console.error('No native library or add-on found in the payload: sharp, canvas and bcrypt should be there.'); bad = true; }
  console.log(`${natives.length} native libraries and add-ons in the payload, ${natives.length - unlisted.length} named in the notices`);
  console.log(summary);
  process.exit(bad ? 1 : 0);
}
if (updated !== current) writeFileSync(NOTICES, updated);
console.log(`${summary}${updated !== current ? ' (THIRD_PARTY_NOTICES.md updated)' : ' (no change)'}`);
for (const p of blockers) console.error(`BLOCKER: ${p.name}@${p.version} (${p.licence || 'no licence stated'}) may not ship.`);
process.exit(blockers.length ? 1 : 0);
