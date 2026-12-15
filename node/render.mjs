// Persistent renderer: reads JSON lines on stdin, writes JSON lines on stdout.
//   in : {id, syntax, tex, width, ex, color, zoom, bold, out}
//        syntax = 'latex' (default) | 'typst', tex = the source in that syntax,
//        width = container width in output dots, ex = dots per ex, zoom = supersampling, out = png path
//   out: {id, ok, png, w, h, diag} | {id, ok:false, error, diags}
//        diag = MathJax error message; diags = Typst errors, [{message, lnum, col, end_lnum, end_col}],
//        0-based, columns in codepoints, no position when Typst gives none
// argv[2] is the syntax to warm up; the other engine is loaded when it is first needed.
import {createInterface} from 'node:readline';
import {writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {Resvg} from '@resvg/resvg-js';

// Math is drawn as paths. Loading the system fonts takes over 100 ms per image, so do it only for <text>,
// which MathJax emits for characters its own font lacks.
function writePng(svg, width, out) {
  const font = {loadSystemFonts: /<text[\s>]/.test(svg)};
  writeFileSync(out, new Resvg(svg, {font, fitTo: {mode: 'width', value: width}}).render().asPng());
}

async function loadLatex() {
  const {init} = await import('@mathjax/src');
  const MJ = await init({
    loader: {load: ['input/tex', 'output/svg', 'adaptors/liteDOM']},
    tex: {packages: {'[+]': ['ams']}},
    svg: {fontCache: 'none', displayOverflow: 'linebreak'},
  });
  const adaptor = MJ.startup.adaptor;

  return async ({tex, width, ex, color, zoom, bold = 0, out}) => {
    const node = await MJ.tex2svgPromise(tex, {display: true, containerWidth: width, ex});
    const raw = adaptor.outerHTML(adaptor.firstChild(node));
    // MathJax does not throw on bad TeX: it renders an error node (or red text for unknown commands)
    const dec = (t) => t.replace(/&quot;/g, '"').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
    let diag = null;
    const me = raw.match(/data-mjx-error="([^"]*)"/);
    const mu = raw.match(/data-mml-node="mtext" fill="red"[^>]*data-latex="([^"]*)"/);
    if (me) diag = dec(me[1]);
    else if (mu) diag = 'Undefined control sequence ' + dec(mu[1]);
    let svg = raw.replace(/currentColor/g, color)
      .replace(/stroke-width="0"/g, `stroke-width="${bold}"`); // thicken glyph outlines (font units, 1000/em)
    const px = (name) => {
      const m = svg.match(new RegExp(`${name}="([\\d.]+)ex"`));
      return m ? Math.max(1, Math.ceil(parseFloat(m[1]) * ex)) : 1;
    };
    const w = px('width'), h = px('height');
    svg = svg.replace(/width="[\d.]+ex"/, `width="${w}"`).replace(/height="[\d.]+ex"/, `height="${h}"`)
             .replace(/style="[^"]*"/, '');
    writePng(svg, w * zoom, out);
    return {ok: true, png: out, w, h, diag};
  };
}

async function loadTypst() {
  const {NodeCompiler} = await import('@myriaddreamin/typst-ts-node-compiler');
  const workspace = process.cwd();
  const compiler = NodeCompiler.create({workspace});
  const main = join(workspace, 'scratchmath.typ'); // in memory only: errors have positions only for a named source
  const PT = 0.75;        // pt per px
  const EX = 0.442;       // ex/em of New Computer Modern Math: gives the same size as MathJax
  const MARGIN = 2;       // pt, for ink outside the layout box
  const INK = '#010203';  // placeholder for `color`, which may be any SVG color and not only what rgb() takes

  return async ({tex, width, ex, color, zoom, bold = 0, out}) => {
    const size = ex / EX * PT;
    const avail = Math.max(10, width * PT - 2 * MARGIN);
    const before = [
      `#set page(width: auto, height: auto, margin: ${MARGIN}pt, fill: none)`,
      `#set text(size: ${size}pt, fill: rgb("${INK}"))`,
      '#let eq = $',
    ];
    // Typst never breaks a display equation. Too wide: set it as inline math, which does break, or shrink it
    // when there is nowhere to break (alignments, fractions, matrices). "bounds" keeps tall lines apart.
    const after = `$
#context {
  let avail = ${avail}pt
  let natural = measure(eq).width
  if natural <= avail { return eq }
  let flow = {
    set text(top-edge: "bounds", bottom-edge: "bounds")
    set par(leading: 0.5em)
    math.equation(block: false, math.display(eq.body))
  }
  if measure(flow, width: avail).height > measure(flow).height { block(width: avail, flow) }
  else { scale(avail / natural * 100%, reflow: true, eq) }
}`;
    compiler.addSource(main, [...before, tex, after].join('\n'));
    const res = compiler.compile({mainFilePath: main});
    compiler.evictCache(10);
    if (res.hasError()) {
      const last = tex.split('\n').length - 1;
      const diags = compiler.fetchDiagnostics(res.takeDiagnostics()).filter((d) => d.severity === 1).map((d) => {
        const diag = {message: d.message.replace(/, hints: /, '\nhint: ')};
        const lnum = d.range && d.path === main ? d.range.start.line - before.length : -1;
        if (lnum >= 0 && lnum <= last) {
          Object.assign(diag, {lnum, col: d.range.start.character,
            end_lnum: d.range.end.line - before.length, end_col: d.range.end.character});
        }
        return diag;
      });
      return {ok: false, error: diags.map((d) => d.message).join('\n') || 'Typst error', diags};
    }
    let svg = compiler.plainSvg(res.result);
    if (bold) { // same unit as MathJax: 1000/em
      svg = svg.replace(/<use ([^>]*)fill="([^"]*)"/g, `<use $1fill="$2" stroke="$2" stroke-width="${bold / 1000 * size}"`);
    }
    svg = svg.replaceAll(INK, color);
    const px = (name) => Math.max(1, Math.ceil(parseFloat(svg.match(new RegExp(` ${name}="([\\d.]+)pt"`))[1]) / PT));
    const w = px('width'), h = px('height');
    writePng(svg, w * zoom, out);
    return {ok: true, png: out, w, h, diag: null};
  };
}

const loaders = {latex: loadLatex, typst: loadTypst};
const engines = {};
const engine = (name) => engines[name] ??= loaders[name]();

if (loaders[process.argv[2]]) engine(process.argv[2]).catch(() => {}); // reported by the first request

for await (const line of createInterface({input: process.stdin})) {
  let req;
  try { req = JSON.parse(line); } catch { continue; }
  let res;
  try {
    res = await (await engine(req.syntax || 'latex'))(req);
  } catch (e) {
    res = {ok: false, error: String(e && e.message || e)};
  }
  process.stdout.write(JSON.stringify({id: req.id, ...res}) + '\n');
}
