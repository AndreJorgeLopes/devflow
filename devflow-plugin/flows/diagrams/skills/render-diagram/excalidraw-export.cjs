#!/usr/bin/env node
/**
 * excalidraw-export.cjs — render a .excalidraw file to PNG (and SVG) with ZERO
 * browser / headless-Chromium / MCP dependency.
 *
 * Pipeline:  .excalidraw JSON
 *              -> excalidraw-to-svg (jsdom + node-canvas for text metrics) -> SVG
 *              -> @resvg/resvg-js (prebuilt Rust N-API rasteriser)          -> PNG
 *
 * Why CommonJS (.cjs): global npm deps are resolved via NODE_PATH, which Node
 * consults for `require()` but NOT for ESM `import`. The devflow CLI invokes this
 * with `NODE_PATH="$(npm root -g)"` so the globally-installed deps resolve.
 *
 * Usage:  node excalidraw-export.cjs <input.excalidraw> [output-basename] [--width N]
 *   - output-basename defaults to the input path minus the .excalidraw extension.
 *   - writes <basename>.svg and <basename>.png next to each other.
 *   - prints the PNG path (last line of stdout) for callers to capture.
 */
'use strict';

const fs = require('fs');
const path = require('path');

// ── arg parsing ──────────────────────────────────────────────────────────────
const args = process.argv.slice(2);
if (args.length === 0 || args[0] === '-h' || args[0] === '--help') {
  console.error('usage: excalidraw-export.cjs <input.excalidraw> [output-basename] [--width N] [--bg COLOR]');
  process.exit(args.length === 0 ? 1 : 0);
}
let width = 1600;
let bgOverride = null;
const positional = [];
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--width') { width = parseInt(args[++i], 10) || width; }
  else if (args[i] === '--bg') { bgOverride = args[++i]; }
  else positional.push(args[i]);
}
const inputPath = path.resolve(positional[0]);
const baseName = path.resolve(positional[1] || positional[0].replace(/\.excalidraw$/i, ''));
const svgPath = baseName + '.svg';
const pngPath = baseName + '.png';

if (!fs.existsSync(inputPath)) {
  console.error(`excalidraw-export: input not found: ${inputPath}`);
  process.exit(1);
}

// ── suppress known non-fatal jsdom resource noise ──────────────────────────────
// excalidraw-to-svg's internal jsdom tries to preload a couple of embedded
// data-URI icon images that have no intrinsic width/height. These surface as
// loud "Could not load img" / "Width and height must be set" jsdomError lines
// on console.error but do NOT affect the rendered shapes/text/arrows. Drop only
// those specific lines; let every other diagnostic through untouched.
const NOISE = [
  'Could not load img',
  'Width and height must be set on the svg element',
];
const origError = console.error.bind(console);
console.error = (...a) => {
  const s = a.map((x) => (x && x.message) ? x.message : String(x)).join(' ');
  if (NOISE.some((n) => s.includes(n))) return;
  origError(...a);
};

// ── deps (resolved via NODE_PATH for global installs) ──────────────────────────
let toSvg = require('excalidraw-to-svg');
if (toSvg && toSvg.default) toSvg = toSvg.default;
const { Resvg } = require('@resvg/resvg-js');

// ── normalize text: supply the legacy `baseline`, re-center bound labels ────────
// Two separate corrections, both applied before handing the scene to exportToSvg.
//
// 1) `baseline`. @excalidraw/utils 0.1.2 lays each line of a text element out at
//    `(i + 1) * (height / lines) - (height - element.baseline)`. `baseline` is a legacy
//    element field (distance from the text block's top to the LAST line's baseline) that
//    modern Excalidraw no longer writes, so the expression evaluates to NaN and every
//    line is emitted as y="NaN". Renderers clamp that to 0, which parks every line on the
//    element's own origin: single-line text looks plausible by accident, multi-line text
//    overprints all its lines on one another. Computing `baseline` here restores real
//    per-line spacing AND makes `y` mean what the Excalidraw format says it means (the top
//    of the text block), for bound and standalone text alike. Files hand-authored with a
//    `baseline` of their own render today, so this deliberately OVERWRITES it: a computed
//    value keeps mixed-provenance scenes centered consistently instead of honouring one
//    author's metrics in one box and the app's in the next.
//
// 2) Bound-label centering. exportToSvg renders each text element at its LITERAL x/y and
//    lays its lines out across the text element's OWN height — it does NOT live-recenter
//    bound text inside its container the way the Excalidraw app does. So a hand-authored
//    file whose bound text drifted from its container renders the label off-centre. This
//    pass recomputes each bound text's box from its container so labels center reliably
//    and font-metric-independently: text-anchor=middle handles horizontal centering, while
//    an exact line-block height + a centered y handles vertical. It is a no-op on diagrams
//    that were already correct.
//
//    It only RE-POSITIONS the text; it never grows the container. Growing a box would
//    move its edge away from any bound arrow and visually disconnect it, so when a label
//    is taller than its box we warn instead of resizing.

// Fraction of fontSize from a line box's text top to its baseline, i.e. the font's ascent
// ratio. Measured against rendered PNGs across fontSize 12-28 and lineHeight 1.0/1.25,
// using the system font resvg actually resolves for "Virgil, Segoe UI Emoji" (a Helvetica/
// Arial-class fallback on a machine without Virgil installed), not Virgil itself.
const ASCENT_RATIO = 0.8;

function normalizeText(json) {
  const els = Array.isArray(json.elements) ? json.elements : [];
  const byId = new Map(els.map((e) => [e.id, e]));
  const CONTAINERS = new Set(['rectangle', 'ellipse', 'diamond']);
  for (const t of els) {
    if (!t || t.type !== 'text' || t.isDeleted) continue;
    const fontSize = t.fontSize || 16;
    const lineHeight = t.lineHeight || 1.25;
    // exportToSvg splits `text`, so the line count MUST come from `text` too: Excalidraw
    // stores the wrap-applied string there and the unwrapped one in `originalText`, and a
    // count taken from the wrong one makes the height disagree with the renderer's split.
    const str = (t.text != null && t.text !== '' ? t.text : t.originalText) || '';
    const lines = String(str).replace(/\r\n?/g, '\n').split('\n').length;
    const lineBox = fontSize * lineHeight;
    const blockH = lines * lineBox;

    const c = t.containerId ? byId.get(t.containerId) : null;
    if (c && CONTAINERS.has(c.type)) {
      t.textAlign = t.textAlign || 'center';
      t.verticalAlign = 'middle';
      t.x = c.x;
      t.width = c.width;
      t.height = blockH;
      t.y = c.y + (c.height - blockH) / 2;
      if (blockH > c.height + 0.5) {
        origError(
          `excalidraw-export: WARN label "${String(str).replace(/\n/g, ' ').slice(0, 40)}" ` +
          `is ${Math.round(blockH)}px tall but its box (${c.id}) is only ${c.height}px — ` +
          `text will overflow; enlarge the box in the source.`
        );
      }
    } else {
      // Standalone text keeps its authored x/y. Only its height has to match the line
      // count, so the per-line advance (height / lines) comes out right.
      t.height = blockH;
    }

    // Last line's baseline, measured from the block top. Earlier lines are derived from
    // it by exportToSvg, one `height / lines` step apart each.
    t.baseline = (lines - 1) * lineBox + fontSize * ((lineHeight - 1) / 2 + ASCENT_RATIO);
  }
}

(async () => {
  const json = JSON.parse(fs.readFileSync(inputPath, 'utf8'));
  if (!json || !Array.isArray(json.elements)) {
    throw new Error(`not a valid .excalidraw file (missing elements[]): ${inputPath}`);
  }

  // Supply `baseline` and re-center container-bound labels (see normalizeText).
  normalizeText(json);

  // Background: explicit --bg wins, else the file's own canvas colour (so dark-mode
  // diagrams render on their dark canvas instead of a forced white sheet), else white.
  const bg = bgOverride
    || (json.appState && json.appState.viewBackgroundColor)
    || 'white';

  // excalidraw-to-svg loads @excalidraw/utils' dist bundle via a CWD-RELATIVE
  // path ("./node_modules/@excalidraw/utils/dist/excalidraw-utils.min.js"). With
  // globally-installed deps that breaks unless cwd contains the matching
  // node_modules. Find a base dir where that relative path exists and chdir to
  // it. (Input/output paths were resolved to absolute above, so chdir is safe.)
  const REL = 'node_modules/@excalidraw/utils/dist/excalidraw-utils.min.js';
  const gm = process.env.EXCAL_NODE_MODULES || '';
  let base = null;
  for (const t of [path.dirname(gm), path.join(gm, 'excalidraw-to-svg')]) {
    if (t && fs.existsSync(path.join(t, REL))) { base = t; break; }
  }
  if (!base) {
    // Distinguish "not installed" from "installed, but the ESM layout". @excalidraw/utils
    // 0.1.4+ is "type": "module" and ships dist/prod/index.js instead of the flat UMD
    // bundle. excalidraw-to-svg injects that file as a classic <script> into jsdom, so the
    // ESM build cannot be loaded at all (renaming it to the old filename just moves the
    // failure to a later "svg was not created after expected period"). devflow pins 0.1.2
    // in lib/render-deps.sh — EXCAL_UTILS_PIN is the source of truth, and the two version
    // literals in the messages below are copies of it.
    const ESM_REL = 'node_modules/@excalidraw/utils/dist/prod/index.js';
    const PKG_REL = 'node_modules/@excalidraw/utils/package.json';
    for (const t of [path.dirname(gm), path.join(gm, 'excalidraw-to-svg')]) {
      if (!t || !fs.existsSync(path.join(t, ESM_REL))) continue;
      let ver = 'unknown';
      try { ver = JSON.parse(fs.readFileSync(path.join(t, PKG_REL), 'utf8')).version || ver; } catch (_) {}
      throw new Error(
        `@excalidraw/utils ${ver} at ${path.join(t, 'node_modules/@excalidraw/utils')} ships the ` +
        'ESM layout (dist/prod/index.js); this pipeline needs the UMD bundle from 0.1.2. ' +
        `Repin it: npm install --prefix ${JSON.stringify(t)} @excalidraw/utils@0.1.2`
      );
    }
    throw new Error(
      `cannot locate ${REL} under ${gm || '(EXCAL_NODE_MODULES unset)'} — ` +
      'the render deps are missing or incomplete; re-run the render so devflow reprovisions ' +
      '~/.devflow/render-deps (lib/render-deps.sh), or delete that cache and retry.'
    );
  }
  process.chdir(base);

  // 1) .excalidraw -> SVG (DOM-based, via jsdom)
  const svgEl = await toSvg(json);
  const svg = svgEl.outerHTML
    || (svgEl.documentElement && svgEl.documentElement.outerHTML)
    || String(svgEl);
  fs.writeFileSync(svgPath, svg);

  // 2) SVG -> PNG (resvg, prebuilt; system fonts for any text)
  const resvg = new Resvg(svg, {
    fitTo: { mode: 'width', value: width },
    background: bg,
    font: { loadSystemFonts: true },
  });
  const png = resvg.render().asPng();
  fs.writeFileSync(pngPath, png);

  // machine-readable result: SVG path, then PNG path as the final line
  console.log('SVG ' + path.resolve(svgPath));
  console.log('PNG ' + path.resolve(pngPath));
})().catch((e) => {
  origError('excalidraw-export FAILED: ' + (e && e.message ? e.message : e));
  process.exit(1);
});
