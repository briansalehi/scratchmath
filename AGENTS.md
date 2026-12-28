# scratchmath — agent guide

A Neovim plugin: type LaTeX or Typst math in a small floating pane and see it typeset, live, in a second floating
pane. Text from any buffer can be sent to it with an operator, a visual selection, or a range.
User-facing docs are `README.md` and `doc/scratchmath.txt`; this file is for whoever changes the code.

## Layout

```
lua/scratchmath/init.lua   the whole plugin (config, layout, rendering, backends, keymaps, diagnostics)
plugin/scratchmath.lua     :ScratchMath command (with range) + default keymaps when setup() was never called
syntax/scratchmath.vim     highlighting for LaTeX input (everything is math mode)
syntax/scratchmath_typst.vim   the same for Typst input
node/render.mjs            persistent renderer process: TeX (MathJax 4) or Typst -> SVG -> PNG
doc/scratchmath.txt        :help scratchmath
README.md                  user manual
package.json, package-lock.json   deps: @mathjax/src, @myriaddreamin/typst-ts-node-compiler, @resvg/resvg-js (node_modules is git-ignored)
```

## How it works

1. `M.open()` creates two floats: an input scratch buffer (`filetype=scratchmath`) and a preview buffer
   that is a terminal buffer (`nvim_open_term`), used for text output and errors.
2. `TextChanged/TextChangedI` → `schedule_render()` debounces → `render_now()` sends one JSON line to the
   node process (`vim.fn.jobstart`, `pty = false`).
3. `node/render.mjs` reads `{id, syntax, tex, width, ex, color, zoom, bold, out}` lines and answers
   `{id, ok, png, w, h, diag}` or `{id, ok:false, error, diags}`. Each engine is loaded on first use; argv names the
   one to warm up. MathJax lays the formula out for `width` px with
   automatic line breaking (`displayOverflow: 'linebreak'`, `containerWidth`), resvg rasterises to `out`.
   `diag` is a parse-error message (MathJax does not throw: it emits `data-mjx-error`, or red `mtext` for an
   undefined command). `diags` are Typst errors with positions relative to the user's text.
   Typst: the text is wrapped in `$ … $` inside a small document built in `loadTypst()`.
4. The Lua side drops stale responses (`id ~= S.seq`), turns `diag` into `vim.diagnostic` entries
   (namespace `scratchmath`), then shows the PNG through one of two backends:
   - **kitty**: `nvim_ui_send` writes a kitty-graphics-protocol sequence (`a=T,f=100,t=f`, file path,
     native pixel size, no scaling) after moving the terminal cursor to the preview float. Wrapped in the tmux
     passthrough envelope (`\ePtmux;` with every ESC doubled) when `$TMUX` is set. Deleted with `a=d,d=I`.
   - **glyph**: `chafa -f symbols` (braille/quad/half) into the terminal buffer. Fallback only.
5. Units: for kitty the container width is `win_width * cell_px_w`, `ex = cell_px_h * 0.4 * scale`, `zoom = 1`,
   `bold = 0`. For glyph it is `win_width * dots_per_cell`, with `ex/zoom/bold` from config.

## Things that were learned the hard way — do not undo

- **Sixel is a dead end here.** Ptyxis reports sixel, but under tmux 3.4 images become tmux's
  `SIXEL IMAGE` placeholder, with or without passthrough. Do not add a sixel backend without testing in tmux.
- **The user's Neovim config starts jobs in a pty**, which echoes each request line back (with `\r`).
  `jobstart` therefore sets `pty = false`, and `handle_line` ignores any line without an `ok` field and strips
  `\r`. Tests run with `-u NONE` do not reproduce this; run once without `-u NONE` too.
- **`nvim_win_get_position` of a bordered float is the outer corner.** The image placement adds 1 row and 1 col
  when the border is not `'none'`. The same applies to `layout()`: `row`/`col` are outer coordinates, while
  `width`/`height` are inner.
- **Under tmux, passthrough coordinates are absolute** on the real terminal, so `tmux_offset()` adds the pane's
  `pane_top`/`pane_left` (+1 when the status bar is on top). It is cached in `S.offset` and cleared on
  `VimResized`, `FocusGained`, and open.
- **The terminal cell size comes from `ioctl(TIOCGWINSZ)`** via LuaJIT ffi (`0x5413`, Linux only); falls back to
  `cell`, then to 10x20 with a one-time warning.
- **kitty images are drawn by the terminal, not Neovim.** Hence: delete on close, on `FocusLost` and before text
  output; re-place on `FocusGained`; re-render on `VimResized`.
- **The `<leader>m…` namespace belongs to the user's CMake mappings.** The default prefix is `<leader>M`.
  Do not move defaults onto `<leader>m`.
- **The stock `tex` filetype flags `^`/`_` as errors** outside math mode, so the input pane has its own
  filetype and syntax file. `filetype` is configurable.
- `:set rtp+=` after startup does not source `plugin/`; use `:runtime plugin/scratchmath.lua`.
- **resvg loads all system fonts per image by default (over 100 ms).** `writePng()` enables that only when the SVG
  contains `<text>`, which MathJax emits for characters missing from its font. Do not turn it off entirely.
- **Typst (package 0.7.0, compiler 0.14.2):** use `plainSvg()`, not `svg()`, which relies on CSS that resvg gets
  wrong. Errors have a range only when the source is added with `addSource` and compiled by `mainFilePath`.
  Columns are codepoints. Display equations never wrap, hence the inline fallback and the shrinking.
- **Typst draws nothing on an error**, and half-typed input is nearly always an error, so the preview keeps the
  last image (`S.good`). Anything that replaces the input or the layout must reset `S.good`.
- `noerrors` is not a MathJax 4 package; only `ams` is loaded.
- **Dependencies are checked by version, not by file time** (`deps_ok()`): every release bumps the version in
  `package-lock.json`, which would otherwise trigger a reinstall. A failed install is not retried until the
  panes are reopened, because `render_now()` runs after every edit.
- **The install cannot be a `PackChanged` hook in the plugin**: on a first install that event fires before the
  plugin is loaded. It runs on first open instead.

## Config

`M.config` at the top of `lua/scratchmath/init.lua` is the single source of truth for options. When you add,
rename or remove an option, update **all three**: that table, the `README.md` Configuration block, and
`doc/scratchmath.txt`.

Input language: `S.syntax` for the open panes, chosen by `detect_syntax()` (source filetype), else `config.syntax`;
per-language data is in the `SYNTAX` table.

Layout options: `position` (`right|left` stack the panes; `top|bottom` put them side by side; `center`
stacks them in a centered float sized by `center = { width, max_width, height }`), `size`, `center`,
`input_size` (fraction if <= 1, absolute inner cells if > 1), `border`, `focus`. `M.set_position(pos)`
switches position live when open or sets it for the next open (with `nil`, toggles between `center` and
the docked position). Selection entry points:
`M.operator(kind)` (operatorfunc), `M.visual()`, and `M.open({text=...})`; `strip_delims()` removes
`$..$`, `$$..$$`, `\(..\)`, `\[..\]` (Typst: only `$..$`) around the whole text.

## Development and testing

Requirements: Neovim 0.12 (uses `nvim_ui_send`, `vim.fn.getregion`, `vim.system`, `vim.base64`,
`virtual_lines`), `node` and `npm` (dependencies install on first open), `chafa` (glyph backend).

Run the plugin without installing it:

```
nvim --headless -u NONE -c "set rtp+=$PWD" -c "runtime plugin/scratchmath.lua" -c "luafile test.lua"
```

Headless testing works for: layout geometry (`nvim_win_get_config` on the floats; set `vim.o.columns/lines`
first), keymaps via `nvim_feedkeys(vim.keycode('<leader>Map'), 'x', false)`, the input buffer contents,
diagnostics (`vim.diagnostic.get`), glyph output (read the terminal buffer's lines), and the kitty escape
sequence (override `vim.api.nvim_ui_send` to capture it; pass `cell = {10, 22}` since there is no tty).
Call `setup({ keymaps = {...} })` explicitly in tests: a previous `keymaps = false` persists in `M.config`.

**What cannot be tested headlessly: how the image looks and where it lands.** That needs the user in kitty
(or another kitty-protocol terminal), inside tmux with `allow-passthrough on`. Say what you could not
verify instead of claiming it works.

Renderer in isolation:

```
echo '{"id":1,"tex":"\\frac{a}{b}","width":300,"ex":6,"color":"#ffffff","zoom":1,"bold":0,"out":"/tmp/x.png"}' | node node/render.mjs
```

Add `"syntax":"typst"` for Typst.

Put scratch files in the session scratchpad, not in the repo or `/tmp`.

## Releases

Versions are tags `vX.Y.Z`, matching `package.json`. Every change is tagged and gets a minor bump (major if
it breaks a user's config). Only when the user asks, after the change itself is committed:

```
npm version minor -m "Release v%s"        # bumps package.json + package-lock.json, commits, tags
git push --follow-tags github master && git push --follow-tags server master
gh release create vX.Y.Z --generate-notes
```

Never move a published tag.

## Conventions

- Plain Lua, no dependencies on other Neovim plugins. Keep everything in `init.lua` unless it grows past
  what one file can reasonably hold.
- The node process must stay a long-lived, line-oriented JSON server; MathJax start-up is the slow part.
- Do not commit unless the user asks. When they do: one-line message, no body, no attribution lines.
- Do not push unless asked. Remotes: `github` (`git@github.com:briansalehi/scratchmath.git`, the tracked one) and `server` (`fserver:projects/scratchmath`).
