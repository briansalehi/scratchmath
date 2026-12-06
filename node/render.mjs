// Persistent renderer: reads JSON lines on stdin, writes JSON lines on stdout.
//   in : {id, tex, width, ex, color, zoom, out}
//        width = container width in output dots, ex = dots per ex, zoom = supersampling, out = png path
//   out: {id, ok, png, w, h} | {id, ok:false, error}
import {createInterface} from 'node:readline';
import {init} from '@mathjax/src';
import {Resvg} from '@resvg/resvg-js';

const MJ = await init({
  loader: {load: ['input/tex', 'output/svg', 'adaptors/liteDOM']},
  tex: {packages: {'[+]': ['ams']}},
  svg: {fontCache: 'none', displayOverflow: 'linebreak'},
});
const adaptor = MJ.startup.adaptor;

async function render({tex, width, ex, color, zoom, bold = 0, out}) {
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
  const png = new Resvg(svg, {fitTo: {mode: 'width', value: w * zoom}}).render().asPng();
  (await import('node:fs')).writeFileSync(out, png);
  return {w, h, diag};
}

for await (const line of createInterface({input: process.stdin})) {
  let req;
  try { req = JSON.parse(line); } catch { continue; }
  try {
    const {w, h, diag} = await render(req);
    process.stdout.write(JSON.stringify({id: req.id, ok: true, png: req.out, w, h, diag}) + '\n');
  } catch (e) {
    process.stdout.write(JSON.stringify({id: req.id, ok: false, error: String(e && e.message || e)}) + '\n');
  }
}
