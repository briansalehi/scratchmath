# scratchmath

Type LaTeX in a small Neovim pane and see it **typeset** in the pane next to it, as you type.
Select math in any buffer (a `.tex` file, Markdown, a code comment) and preview it with one key.

- Real typeset output, rendered by [MathJax 4](https://www.mathjax.org/), including automatic line breaking
  so long formulas wrap to the pane width.
- Shows the result as a real image inside Neovim (kitty graphics protocol), or as braille/block
  characters on terminals without image support.
- Works inside tmux.
- Surround-style keys: `<leader>Map` renders a paragraph, `<leader>Miw` a word, and so on.
- Syntax highlighting for math, and MathJax parse errors shown as diagnostics.

## Requirements

| Needed | For |
|---|---|
| A recent Neovim (developed and tested on **0.12**) | everything |
| `node` and `npm` (tested with Node 25) | the MathJax renderer |
| A terminal with the kitty graphics protocol (kitty, Ghostty, WezTerm) | image output (recommended) |
| [`chafa`](https://hpjansson.org/chafa/) | the fallback output (braille/block characters) |
| tmux with `set -g allow-passthrough on` | only when running inside tmux |

If your terminal has no image protocol the plugin still works using `chafa`, but the result is
low resolution. For good output use kitty, Ghostty, or WezTerm.

## Installation

The plugin has a Node dependency, so run `npm install` once in the plugin directory.

**lazy.nvim**

```lua
{
  'briansalehi/scratchmath',           -- or dir = '/path/to/scratchmath'
  build = 'npm install',
  opts = {},                          -- see Configuration
}
```

**Native packages** (no plugin manager)

```sh
git clone https://github.com/briansalehi/scratchmath.git ~/.local/share/nvim/site/pack/dev/start/scratchmath
cd ~/.local/share/nvim/site/pack/dev/start/scratchmath && npm install
```

**`vim.pack`**: add the repository, then run `npm install` inside its directory.

Optionally generate the help tags: `:helptags ALL`.

### tmux

Images are passed through tmux to the terminal, which needs one line in `~/.tmux.conf`:

```
set -g allow-passthrough on
```

Also set `set -g focus-events on`, so the image is hidden when you switch tmux windows.

## Usage

### Opening

| Keys | Does |
|---|---|
| `<leader>Mo` | Toggle the empty panes. You start typing LaTeX in insert mode. |
| `<leader>M{motion}` | Render the text covered by a motion: `<leader>Map` (paragraph), `<leader>Miw` (word), `<leader>Mi(` (inside parentheses), `<leader>M3j` (this line and three below), ... |
| `<leader>MM` | Render the current line. |
| `<leader>M` in visual mode | Render the selection (`v`, `V`, or block). |
| `:ScratchMath` | Toggle. Also `:ScratchMath open` and `:ScratchMath close`. |
| `:'<,'>ScratchMath` | Render the lines of a range. |

Math delimiters are removed for you. A selection that is wrapped in `$…$`, `$$…$$`,
`\(…\)` or `\[…\]` is rendered without the delimiters. Select a whole `$$ … $$` block across
several lines and only the formula is previewed.

> Only a delimiter around the **whole** selection is stripped. A line such as
> `Euler: $e^{i\pi}+1=0$ is nice` is rendered as it stands, text included.
> Select just the formula in visual mode to preview only the math.

### In the panes

Two floating windows appear: **LaTeX** (input) and **Preview**.

- Type in the input pane. The preview updates about 120 ms after you stop typing.
- When opened from a selection, the cursor stays in your document (`focus = 'source'`). Press
  `<leader>Mo` to close, or set `focus = 'input'` to be placed in the input pane to edit the LaTeX.
- In the input pane, press `q` in normal mode to close both panes. `:ScratchMath close` and
  `<leader>Mo` also close them from anywhere.
- Opening from a selection while the panes are already open replaces the input text.

### Highlighting and errors

The input pane has filetype `scratchmath`. The whole buffer is treated as math mode, so `^`, `_`
and `&` are never flagged as errors. Commands, delimiters, numbers and `%` comments get their own
highlight groups (`smCommand`, `smDelim`, `smNumber`, `smComment`, ...), which link to standard groups.

MathJax's own parse errors are shown as Neovim diagnostics in the input pane, with an underline and
the message below the line. For example:

| Input | Message |
|---|---|
| `a + \foo{x}` | Undefined control sequence \foo |
| `\frac{a}` | Missing argument for \frac |
| `a_{` | Extra open brace or missing close brace |
| `\begin{pmatrix} a` | Missing \end{pmatrix} |

The underline sits on the offending command when the message names one; otherwise it marks the
last non-empty line. The preview still shows what MathJax could render, including its error box.

## Configuration

Call `setup()` with any of these. Everything is optional; the values below are the defaults.

```lua
require('scratchmath').setup({
  -- Layout
  position   = 'right',  -- 'right' | 'left' (panes stacked vertically)
                         -- 'top'   | 'bottom' (panes side by side)
  size       = 0.25,     -- size of the pane group. A fraction of the editor width (right/left)
                         -- or height (top/bottom); a number > 1 is an absolute size in cells.
  input_size = nil,      -- size of the input pane inside the group: a fraction (<= 1) or absolute
                         -- cells (> 1). Default: 6 rows (right/left), 0.4 of the width (top/bottom).
  border     = 'rounded',-- any 'winborder' style, or 'none'
  focus      = 'source', -- cursor after opening from a selection: 'source' | 'input'

  -- Keymaps (false disables all; set one key to false to skip it)
  keymaps = {
    operator = '<leader>M',    -- <leader>M{motion}
    line     = '<leader>MM',   -- current line
    visual   = '<leader>M',    -- visual selection
    open     = '<leader>Mo',   -- toggle empty panes
  },

  -- Rendering
  backend  = 'auto',     -- 'auto' | 'kitty' | 'glyph'   (see below)
  scale    = 1.3,        -- kitty backend: math size relative to your font size
  cell     = nil,        -- kitty backend: cell size in pixels, e.g. { 10, 22 } (normally detected)
  color    = nil,        -- math color, e.g. '#ffffff'. Default: the foreground of Normal
  debounce = 120,        -- ms to wait after typing before rendering
  filetype = 'scratchmath', -- filetype of the input pane ('tex' for stock TeX highlighting)

  -- Glyph backend only
  symbols    = 'braille',-- 'braille' (finest) | 'quad' | 'half'
  ex         = 5,        -- dots per ex: larger = bigger math, fewer characters per line
  bold       = 40,       -- stroke thickness added to the glyphs (0 = none)
  zoom       = 4,        -- supersampling before downscaling
  chafa_args = {},       -- extra arguments passed to chafa

  -- Executables
  node  = 'node',
  chafa = 'chafa',
})
```

Layout examples:

```lua
-- A horizontal strip along the bottom, 30% of the screen height, input on the left half
require('scratchmath').setup({ position = 'bottom', size = 0.3, input_size = 0.5 })

-- A fixed 50-column panel on the left with a 10-row input
require('scratchmath').setup({ position = 'left', size = 50, input_size = 10 })

-- Different keys
require('scratchmath').setup({ keymaps = { operator = '<leader>tm', line = '<leader>tt',
                                           visual = '<leader>tm', open = '<leader>to' } })
```

Without a `setup()` call the defaults apply, including the keymaps. You can also bind your own
keys to the public functions: `require('scratchmath').open({ text = '...' })`, `.close()`,
`.toggle()`, `.visual()`, and `.operator(kind)`.

## Output backends

| Backend | Output | Needs |
|---|---|---|
| `kitty` | A real image at your font's pixel size, anti-aliased, wrapped to the pane width | A terminal with the kitty graphics protocol |
| `glyph` | Braille or block characters drawn with colors | `chafa`; works on any Unicode terminal |

`backend = 'auto'` selects `kitty` when it recognises kitty, Ghostty or WezTerm from the environment
(`KITTY_WINDOW_ID`, `GHOSTTY_RESOURCES_DIR`, `WEZTERM_EXECUTABLE`, or `TERM`) or, under tmux, from the
client terminal name. Otherwise it uses `glyph`. Force one with `backend = 'kitty'` or `'glyph'`.

The glyph output is a fallback. It is readable for simple expressions but cannot match a real image.

## How it works

```
input pane --(debounced edits)--> Node process (MathJax 4: TeX -> SVG, with line breaking)
                                       |
                                       v   resvg: SVG -> PNG at the pane's pixel width
                                  PNG file
                                       |
            kitty backend: transmitted to the terminal and placed over the preview pane
            glyph backend: converted by chafa to colored characters in a terminal buffer
```

The Node process starts the first time you open the panes and stays running until you quit Neovim,
so the first render takes about half a second and later ones are fast. Under tmux the image escape
sequences are wrapped for passthrough, and the position is offset by the pane's location.

## Troubleshooting

**The preview shows glyphs instead of an image.**
Set `backend = 'kitty'`. If you are in tmux, check that `tmux show -g allow-passthrough` says `on`.
Verify your terminal with `kitten icat some.png` (kitty) outside Neovim.

**Nothing appears in the preview.**
Run `:messages`. A `scratchmath:` warning usually means `node` was not found or `npm install` was not run
in the plugin directory.

**The image is misplaced, or too large or small.**
The plugin reads the terminal's cell size from the tty. If it cannot, it warns and assumes 10x20 pixels;
set `cell = { width, height }` to your real cell size. Adjust `scale` to change the math size.
After resizing your terminal the layout and the image are recomputed automatically.

**The image stays visible after I switch tmux windows.**
The plugin hides it on `FocusLost`, which needs `set -g focus-events on` in tmux.

**Sixel terminals.**
Sixel is not used. Under tmux it did not work reliably, and the kitty protocol is more widely supported.

## Limitations

- The image is drawn by the terminal over Neovim's text. Another floating window overlapping the preview
  will sit beneath the image.
- The kitty backend sends the image as a file path, so Neovim and the terminal must be on the same machine
  (it does not work over SSH).
- One preview at a time.
- Only MathJax's TeX math input with the `ams` package is loaded. Other TeX packages (for example
  `physics` or `mhchem`) are not enabled.
- Positions for MathJax errors are approximate, because MathJax does not report them.

## Files

```
lua/scratchmath/init.lua   the plugin
plugin/scratchmath.lua     the :ScratchMath command and default keymaps
syntax/scratchmath.vim     highlighting for the input pane
node/render.mjs            the MathJax renderer process
doc/scratchmath.txt        :help scratchmath
```
