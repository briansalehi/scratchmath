-- scratchmath: type LaTeX or Typst math in one float, see it rendered (as block/braille glyphs) in another.
local M = {}

local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':h:h:h')

M.config = {
  syntax = 'latex',     -- 'latex' | 'typst': input language, unless the source buffer is a TeX or Typst file
  filetype = 'scratchmath', -- filetype of the input pane ('tex' gives stock TeX highlighting, which flags ^ and _)
  backend = 'auto',     -- 'auto' | 'kitty' (real images, kitty graphics protocol) | 'glyph' (braille/blocks)
  scale = 1.3,          -- kitty backend: math size relative to your font size
  cell = nil,           -- kitty backend: override cell size in pixels, e.g. { 10, 22 }
  position = 'right',   -- 'right' | 'left' (panes stacked) | 'top' | 'bottom' (side by side) | 'center' (centered, stacked)
  size = 0.25,          -- extent of the pane group: fraction of editor width (right/left) or height (top/bottom);
                        -- a number > 1 is an absolute size in cells
  center = {            -- dimensions when position = 'center'
    width = 0.7,        -- fraction of editor width (<= 1), or columns (> 1)
    max_width = 110,    -- maximum inner width in columns
    height = 0.8,       -- fraction of editor height (<= 1), or lines (> 1)
  },
  input_size = nil,     -- input pane share of the group: fraction (<= 1) or absolute cells (> 1).
                        -- default: 6 rows (right/left/center), 0.4 of the width (top/bottom)
  focus = 'source',      -- after opening from a selection: 'input' (edit it) or 'source' (stay where you were)
  keymaps = {           -- set to false to define none; set any single key to false/nil to skip it
    operator = '<leader>M',   -- <leader>M{motion}: render the text covered by the motion (ap, iw, i$, ...)
    line = '<leader>MM',      -- render the current line
    visual = '<leader>M',     -- visual mode: render the selection
    open = '<leader>Mo',      -- toggle the empty panes
    position = '<leader>Mw',  -- toggle between centered and docked layout (live when open)
    syntax = '<Tab>',         -- input pane, normal mode: switch between LaTeX and Typst
  },
  border = 'rounded',
  debounce = 120,       -- ms
  symbols = 'braille',  -- 'braille' (2x4 dots/cell) | 'quad' (2x2) | 'half' (1x2)
  ex = 5,               -- dots per ex: bigger = larger, crisper math, fewer chars per line
  bold = 40,            -- stroke added to glyph outlines (0 = none); thicker reads better as dots
  zoom = 4,             -- supersampling factor before chafa downsamples
  color = nil,          -- math color; default: Normal's foreground
  auto_install = true,  -- run `npm ci` in the plugin directory when the node dependencies are missing or outdated
  node = 'node',
  npm = 'npm',
  chafa = 'chafa',
  chafa_args = {},      -- extra args for chafa
}

local DOTS = { braille = { 2, 4 }, quad = { 2, 2 }, half = { 1, 2 } }

-- input languages; vim = syntax file, ft = filetypes of source buffers that select it
local SYNTAX = {
  latex = { title = ' LaTeX ', vim = 'scratchmath', comment = '%% %s', ft = { tex = true, plaintex = true, latex = true } },
  typst = { title = ' Typst ', vim = 'scratchmath_typst', comment = '// %s', ft = { typst = true } },
}

local POSITIONS = { right = true, left = true, top = true, bottom = true, center = true }

local ns = vim.api.nvim_create_namespace('scratchmath')
vim.diagnostic.config({ virtual_text = false, virtual_lines = true, underline = true, signs = false }, ns)

-- S.syntax: language of the open panes. S.good: the preview shows an earlier state of the current input
local S = { seq = 0, pending = {}, buf = {}, win = {}, timer = nil, job = nil, tmp = nil, out = '' }

local function valid(w) return w and vim.api.nvim_win_is_valid(w) end


-- ---------------------------------------------------------------- renderer process

local function color()
  if M.config.color then return M.config.color end
  local fg = vim.api.nvim_get_hl(0, { name = 'Normal', link = false }).fg
  return fg and string.format('#%06x', fg) or '#ffffff'
end

local function handle_line(line)
  local ok, msg = pcall(vim.json.decode, (line:gsub('\r$', '')))
  -- only real responses carry `ok`; ignore anything else (e.g. a pty echoing our request)
  if not ok or type(msg) ~= 'table' or msg.ok == nil then return end
  local cb = S.pending[msg.id]
  S.pending[msg.id] = nil
  if cb then cb(msg) end
end

local function ensure_job()
  if S.job then return true end
  S.tmp = S.tmp or vim.fn.tempname()
  vim.fn.mkdir(S.tmp, 'p')
  S.out = ''
  S.job = vim.fn.jobstart({ M.config.node, root .. '/node/render.mjs', S.syntax or M.config.syntax }, {
    cwd = root,
    pty = false,
    on_stdout = function(_, data)
      -- data is a list of chunks split on \n; first element continues the previous partial line
      for i, chunk in ipairs(data) do
        S.out = S.out .. chunk
        if i < #data then
          local line = S.out
          S.out = ''
          if line ~= '' then vim.schedule(function() handle_line(line) end) end
        end
      end
    end,
    on_stderr = function(_, data)
      local msg = vim.trim(table.concat(data, '\n'))
      if msg ~= '' then vim.schedule(function() vim.notify('scratchmath: ' .. msg, vim.log.levels.WARN) end) end
    end,
    on_exit = function(id) if S.job == id then S.job = nil end end, -- a restarted job may already have replaced it
  })
  if S.job <= 0 then
    S.job = nil
    vim.notify('scratchmath: could not start `' .. M.config.node .. '`', vim.log.levels.ERROR)
    return false
  end
  return true
end


-- ---------------------------------------------------------------- kitty graphics backend

local IMG_ID = 7391

local function backend()
  local b = M.config.backend
  if b ~= 'auto' then return b end
  local e = vim.env
  local term = e.TERM or ''
  if e.KITTY_WINDOW_ID or e.GHOSTTY_RESOURCES_DIR or e.WEZTERM_EXECUTABLE or term:match('kitty') or term:match('ghostty') then
    return 'kitty'
  end
  if e.TMUX then
    local r = vim.system({ 'tmux', 'display-message', '-p', '#{client_termname}' }, { text = true }):wait()
    local t = r.stdout or ''
    if t:match('kitty') or t:match('ghostty') then return 'kitty' end
  end
  return 'glyph'
end

-- cell size in pixels: from the tty (ioctl), else config, else a guess
local function cell_px()
  if M.config.cell then return M.config.cell[1], M.config.cell[2] end
  local ok, ffi = pcall(require, 'ffi')
  if ok then
    pcall(ffi.cdef, 'typedef struct { unsigned short row, col, xpixel, ypixel; } scratchmath_winsize; int ioctl(int, unsigned long, ...);')
    local ws = ffi.new('scratchmath_winsize')
    if ffi.C.ioctl(1, 0x5413, ws) == 0 and ws.xpixel > 0 and ws.col > 0 then
      return ws.xpixel / ws.col, ws.ypixel / ws.row
    end
  end
  if not S.warned_cell then
    S.warned_cell = true
    vim.notify('scratchmath: terminal did not report pixel size; assuming 10x20 cells (set `cell = { w, h }`)', vim.log.levels.WARN)
  end
  return 10, 20
end

-- where this tmux pane's top-left sits on the real terminal screen (0-based row, col)
local function tmux_offset()
  if not vim.env.TMUX then return 0, 0 end
  if S.offset then return S.offset[1], S.offset[2] end
  local function sh(args) return vim.trim(vim.system(args, { text = true }):wait().stdout or '') end
  local pane = vim.env.TMUX_PANE
  local pos = sh({ 'tmux', 'display-message', '-p', '-t', pane, '#{pane_top} #{pane_left}' })
  local top, left = pos:match('(%d+)%s+(%d+)')
  top, left = tonumber(top) or 0, tonumber(left) or 0
  if sh({ 'tmux', 'show-options', '-Av', 'status' }) ~= 'off' and sh({ 'tmux', 'show-options', '-Av', 'status-position' }) == 'top' then
    top = top + 1
  end
  S.offset = { top, left }
  return top, left
end

local function passthrough(seq)
  if vim.env.TMUX then return '\27Ptmux;' .. seq:gsub('\27', '\27\27') .. '\27\\' end
  return seq
end

local function kitty_delete()
  if S.shown then
    S.shown = false
    vim.api.nvim_ui_send(passthrough(('\27_Ga=d,d=I,i=%d,q=2\27\\'):format(IMG_ID)))
  end
end

local function kitty_place(png, w, h)
  if not valid(S.win.preview) then return end
  S.last = { png, w, h }
  local cw, ch = cell_px()
  local pos = vim.api.nvim_win_get_position(S.win.preview)
  local r0, c0 = tmux_offset()
  local b = M.config.border
  local bw = (b == 'none' or b == '' or b == false) and 0 or 1 -- position is the outer corner: step inside the border
  pos = { pos[1] + bw, pos[2] + bw }
  local maxw = math.floor(vim.api.nvim_win_get_width(S.win.preview) * cw)
  local maxh = math.floor(vim.api.nvim_win_get_height(S.win.preview) * ch)
  local ctl = ('a=T,f=100,t=f,i=%d,p=1,C=1,q=2,w=%d,h=%d'):format(IMG_ID, math.min(w, maxw), math.min(h, maxh))
  local seq = ('\0277\27[%d;%dH\27_G%s;%s\27\\\0278'):format(
    r0 + pos[1] + 1, c0 + pos[2] + 1, ctl, vim.base64.encode(png))
  vim.api.nvim_ui_send(passthrough(seq))
  S.shown = true
end

-- ---------------------------------------------------------------- diagnostics (parse errors)

local function set_diag(msg, lines)
  local b = S.buf.input
  if not b or not vim.api.nvim_buf_is_valid(b) then return end
  if not msg or msg == vim.NIL then vim.diagnostic.reset(ns, b); return end
  local lnum, col, end_col
  local tok = msg:match('\\%a+') -- point at the offending command if the message names one
  if tok then
    for i, l in ipairs(lines) do
      local a = l:find(tok, 1, true)
      if a then lnum, col, end_col = i - 1, a - 1, a - 1 + #tok; break end
    end
  end
  if not lnum then -- no position info from MathJax: mark the last non-empty line
    for i = #lines, 1, -1 do
      if lines[i]:match('%S') then lnum, col, end_col = i - 1, 0, #lines[i]; break end
    end
  end
  vim.diagnostic.set(ns, b, { { lnum = lnum or 0, col = col or 0, end_col = end_col or 0,
    severity = vim.diagnostic.severity.ERROR, source = 'MathJax', message = msg } })
end

-- Typst reports positions, with columns in codepoints
local function set_typst_diags(diags, lines)
  local b = S.buf.input
  if not b or not vim.api.nvim_buf_is_valid(b) then return end
  local function byte(l, col) return vim.str_byteindex(lines[l + 1] or '', 'utf-32', col, false) end
  local out = {}
  for _, d in ipairs(diags) do
    local e = { lnum = math.max(0, #lines - 1), col = 0, severity = vim.diagnostic.severity.ERROR,
      source = 'Typst', message = d.message }
    if d.lnum then
      e.lnum, e.col = d.lnum, byte(d.lnum, d.col)
      if d.end_lnum < #lines then e.end_lnum, e.end_col = d.end_lnum, byte(d.end_lnum, d.end_col) end
    end
    out[#out + 1] = e
  end
  vim.diagnostic.set(ns, b, out)
end

-- ---------------------------------------------------------------- preview output

local function preview_write(text, hl)
  kitty_delete()
  S.last = nil -- or FocusGained would draw the old image over the text
  local b = S.buf.preview
  if not b or not vim.api.nvim_buf_is_valid(b) then return end
  text = text:gsub('\r?\n$', ''):gsub('\r?\n', '\r\n')
  if hl then text = hl .. text .. '\27[0m' end
  vim.api.nvim_chan_send(S.chan, '\27[2J\27[3J\27[H' .. text)
end

local function show_png(png, w, h, id)
  local c = M.config
  if backend() == 'kitty' then
    if id == S.seq then
      local b = S.buf.preview
      if b and vim.api.nvim_buf_is_valid(b) then vim.api.nvim_chan_send(S.chan, '\27[2J\27[3J\27[H') end
      kitty_place(png, w, h)
    end
    return
  end
  local dx, dy = unpack(DOTS[c.symbols] or DOTS.braille)
  local cols, rows = math.ceil(w / dx), math.ceil(h / dy)
  local avail = valid(S.win.preview) and vim.api.nvim_win_get_width(S.win.preview) or cols
  if cols > avail then -- cannot wrap any further: shrink to fit instead of letting the terminal wrap it
    rows = math.max(1, math.floor(rows * avail / cols + 0.5))
    cols = avail
  end
  local args = {
    c.chafa, '-f', 'symbols', '--symbols', c.symbols, '-c', 'full', '--fg-only', '--bg=000000',
    '--stretch', '--animate=off', '-s', cols .. 'x' .. rows,
  }
  vim.list_extend(args, c.chafa_args)
  args[#args + 1] = png
  vim.system(args, { text = true }, function(r)
    vim.schedule(function()
      if id ~= S.seq then return end -- a newer request superseded this one
      if r.code ~= 0 then
        preview_write('chafa failed: ' .. (r.stderr or ''), '\27[31m')
      else
        preview_write(r.stdout)
      end
    end)
  end)
end

-- ---------------------------------------------------------------- node dependencies

local INSTALLING = 'Installing dependencies (npm ci)...'

-- Does node_modules match package-lock.json? npm writes node_modules/.package-lock.json last, so a missing
-- one also means an interrupted install. Versions are compared rather than file times, because every release
-- touches package-lock.json.
local function deps_ok()
  local function packages(path)
    local f = io.open(root .. path)
    if not f then return end
    local ok, t = pcall(vim.json.decode, f:read('*a'))
    f:close()
    return ok and type(t) == 'table' and t.packages or nil
  end
  local want, have = packages('/package-lock.json'), packages('/node_modules/.package-lock.json')
  if not have then return false end
  for name, p in pairs(want or {}) do
    if name ~= '' then -- '' is this plugin itself
      local h = have[name]
      if h and h.version ~= p.version then return false end
      if not h and not p.optional then return false end -- optional: binaries for other platforms
    end
  end
  return true
end

--- install the node dependencies (asynchronously), then render if the panes are open
function M.install()
  if S.installing then return end
  local function fail(msg)
    S.install_error = msg
    vim.notify('scratchmath: ' .. msg, vim.log.levels.ERROR)
    preview_write(msg, '\27[31m')
  end
  local npm = M.config.npm
  if vim.fn.executable(npm) == 0 then
    return fail('`' .. npm .. '` not found. Install Node.js and npm, then run :ScratchMath install')
  end
  if S.job then -- it loads files from node_modules, which is about to be replaced
    vim.fn.jobstop(S.job)
    S.job = nil
  end
  S.installing, S.install_error = true, nil
  S.seq = S.seq + 1 -- drop renders still in flight
  vim.notify('scratchmath: installing node dependencies', vim.log.levels.INFO)
  preview_write(INSTALLING)
  -- `ci`, not `install`: exact locked versions, and package-lock.json is never modified
  vim.system({ npm, 'ci', '--no-audit', '--no-fund' }, { cwd = root, text = true }, vim.schedule_wrap(function(r)
    S.installing = false
    if r.code ~= 0 then
      return fail('npm ci failed in ' .. root .. '\n' .. vim.trim(r.stderr or ''))
    end
    vim.notify('scratchmath: node dependencies installed', vim.log.levels.INFO)
    if M.is_open() then M._render() end
  end))
end

-- true when the renderer can start; otherwise installs, or says in the preview what is wrong
local function ensure_deps()
  if S.job then return true end
  if S.installing then preview_write(INSTALLING); return false end
  if S.install_error then preview_write(S.install_error, '\27[31m'); return false end -- no retry on every keystroke
  if deps_ok() then return true end
  if M.config.auto_install then
    M.install()
  else
    preview_write('Node dependencies are missing or outdated.\nRun :ScratchMath install', '\27[31m')
  end
  return false
end

local function render_now()
  if not valid(S.win.input) or not valid(S.win.preview) then return end
  if not ensure_deps() then return end
  local lines = vim.api.nvim_buf_get_lines(S.buf.input, 0, -1, false)
  local tex = table.concat(lines, '\n')
  if vim.trim(tex) == '' then
    S.seq = S.seq + 1
    S.good = false
    set_diag(nil, lines)
    preview_write('')
    return
  end
  if not ensure_job() then return end
  local c = M.config
  local dx = (DOTS[c.symbols] or DOTS.braille)[1]
  local ex, zoom, bold, unit = c.ex, c.zoom, c.bold, dx
  if backend() == 'kitty' then
    local cw, ch = cell_px()
    ex, zoom, bold, unit = ch * 0.4 * c.scale, 1, 0, cw
  end
  S.seq = S.seq + 1
  local id = S.seq
  S.pending[id] = function(msg)
    if id ~= S.seq then return end
    if msg.ok then
      S.good = true
      set_diag(msg.diag, lines)
      show_png(msg.png, msg.w, msg.h, id)
    elseif msg.diags then -- Typst draws nothing on an error: keep the last image while the user is typing
      set_typst_diags(msg.diags, lines)
      if not S.good then preview_write(msg.error, '\27[31m') end
    else
      set_diag(nil, lines)
      preview_write(msg.error or 'render error', '\27[31m')
    end
  end
  local width_cols = vim.api.nvim_win_get_width(S.win.preview)
  vim.fn.chansend(S.job, vim.json.encode({
    id = id, syntax = S.syntax, tex = tex, width = math.floor(width_cols * unit), ex = ex, color = color(), zoom = zoom, bold = bold,
    out = S.tmp .. '/' .. id .. '.png',
  }) .. '\n')
  -- old PNGs: keep only the last few
  pcall(os.remove, S.tmp .. '/' .. (id - 4) .. '.png')
end

M._render = render_now -- for M.install(), defined above it

local function schedule_render()
  if S.timer then S.timer:stop() else S.timer = assert(vim.uv.new_timer()) end
  S.timer:start(M.config.debounce, 0, vim.schedule_wrap(render_now))
end

-- ---------------------------------------------------------------- input text / selections

-- `$x$`, `$$x$$`, `\(x\)` and `\[x\]` -> `x`, so math can be taken straight out of a .tex file
-- (Typst has only `$x$`)
local function strip_delims(t)
  t = vim.trim(t)
  if S.syntax == 'typst' then return vim.trim(t:match('^%$(.-)%$$') or t) end
  for _, pat in ipairs({ '^%$%$(.-)%$%$$', '^%$(.-)%$$', '^\\%((.-)\\%)$', '^\\%[(.-)\\%]$' }) do
    local inner = t:match(pat)
    if inner then return vim.trim(inner) end
  end
  return t
end

local function set_text(text)
  if not (S.buf.input and vim.api.nvim_buf_is_valid(S.buf.input)) then return end
  vim.api.nvim_buf_set_lines(S.buf.input, 0, -1, false, vim.split(strip_delims(text), '\n', { plain = true }))
  S.good = false
  schedule_render()
end

-- ---------------------------------------------------------------- input language

-- the language that the current buffer's filetype stands for, if any
local function detect_syntax()
  local b = vim.api.nvim_get_current_buf()
  if b == S.buf.input then return end
  for name, s in pairs(SYNTAX) do
    if s.ft[vim.bo[b].filetype] then return name end
  end
end

local function apply_syntax(name)
  S.syntax = name
  S.good = false
  local b, s = S.buf.input, SYNTAX[name]
  vim.bo[b].syntax = s.vim
  vim.bo[b].commentstring = s.comment
  if valid(S.win.input) then vim.api.nvim_win_set_config(S.win.input, { title = s.title, title_pos = 'center' }) end
end

--- set the input language of the open panes: 'latex' | 'typst', or nil for the other one. The text is not translated.
function M.set_syntax(name)
  if not M.is_open() then return end
  name = name or (S.syntax == 'latex' and 'typst' or 'latex')
  if not SYNTAX[name] then
    vim.notify('scratchmath: unknown syntax ' .. tostring(name), vim.log.levels.ERROR)
    return
  end
  if name == S.syntax then return end
  apply_syntax(name)
  schedule_render()
end

-- ---------------------------------------------------------------- layout / lifecycle

local function active_position()
  return S.position or M.config.position
end

local function docked_position()
  if S.docked then return S.docked end
  return M.config.position ~= 'center' and M.config.position or 'right'
end

local function layout()
  local c = M.config
  local cols = vim.o.columns
  local top = (vim.o.showtabline == 2 or (vim.o.showtabline == 1 and #vim.api.nvim_list_tabpages() > 1)) and 1 or 0
  local bottom = vim.o.cmdheight + (vim.o.laststatus > 0 and 1 or 0)
  local avail = vim.o.lines - top - bottom
  local bd = c.border
  local pad = (bd == 'none' or bd == '' or bd == false) and 0 or 2 -- border cells per axis
  -- outer extent: fraction of `total`, or absolute inner cells plus border
  local function outer(v, total)
    if v <= 1 then return math.floor(total * v + 0.5) end
    return math.floor(v) + pad
  end
  local function clamp(v, lo, hi) return math.max(lo, math.min(v, hi)) end
  local pos = active_position()
  local i, p
  if pos == 'center' then
    local ctr = c.center or {}
    local max_ow = ctr.max_width and (math.floor(ctr.max_width) + pad) or cols
    local ow = clamp(math.min(outer(ctr.width or 0.7, cols), max_ow), 12 + pad, cols)
    local oh = clamp(outer(ctr.height or 0.8, avail), 5 + 2 * pad, avail)
    local oh1 = clamp(outer(c.input_size or 6, oh), 2 + pad, oh - (3 + pad))
    local col = math.floor((cols - ow) / 2)
    local row = top + math.floor((avail - oh) / 2)
    i = { relative = 'editor', row = row, col = col, width = ow - pad, height = oh1 - pad }
    p = { relative = 'editor', row = row + oh1, col = col, width = ow - pad, height = math.max(1, oh - oh1 - pad) }
  elseif pos == 'left' or pos == 'right' then
    local ow = clamp(outer(c.size, cols), 12 + pad, cols - 10)
    local oh1 = clamp(outer(c.input_size or 6, avail), 2 + pad, avail - (3 + pad))
    local col = pos == 'right' and (cols - ow) or 0
    i = { relative = 'editor', row = top, col = col, width = ow - pad, height = oh1 - pad }
    p = { relative = 'editor', row = top + oh1, col = col, width = ow - pad, height = avail - oh1 - pad }
  else -- 'top' | 'bottom'
    local oh = clamp(outer(c.size, avail), 3 + pad, avail - 4)
    local ow1 = clamp(outer(c.input_size or 0.4, cols), 8 + pad, cols - (8 + pad))
    local row = pos == 'bottom' and (top + avail - oh) or top
    i = { relative = 'editor', row = row, col = 0, width = ow1 - pad, height = oh - pad }
    p = { relative = 'editor', row = row, col = ow1, width = cols - ow1 - pad, height = oh - pad }
  end
  return i, p
end

local function relayout(immediate)
  if not M.is_open() then return end
  S.offset = nil
  kitty_delete()
  S.last = nil
  S.good = false -- an image laid out for the old size is not worth keeping
  local a, b = layout()
  vim.api.nvim_win_set_config(S.win.input, a)
  vim.api.nvim_win_set_config(S.win.preview, b)
  if immediate then
    if S.timer then S.timer:stop() end
    render_now()
  else
    schedule_render()
  end
end

--- set the pane layout position ('right' | 'left' | 'top' | 'bottom' | 'center'),
--- or nil to toggle between 'center' and the docked position. Relayouts live when open.
function M.set_position(pos)
  pos = pos or (active_position() == 'center' and docked_position() or 'center')
  if not POSITIONS[pos] then
    vim.notify('scratchmath: unknown position ' .. tostring(pos), vim.log.levels.ERROR)
    return
  end
  if pos ~= 'center' then S.docked = pos end
  if pos == active_position() then return end
  S.position = pos
  if M.is_open() then
    relayout(true)
  else
    vim.notify('scratchmath: position ' .. pos, vim.log.levels.INFO)
  end
end

function M.is_open() return valid(S.win.input) end

function M.close()
  -- first, or our own WinClosed autocmd schedules a second close that hits panes reopened right away
  if S.aug then pcall(vim.api.nvim_del_augroup_by_id, S.aug); S.aug = nil end
  if S.timer then S.timer:stop() end
  kitty_delete()
  if S.buf.input and vim.api.nvim_buf_is_valid(S.buf.input) then vim.diagnostic.reset(ns, S.buf.input) end
  S.last = nil
  S.seq = S.seq + 1
  for _, k in ipairs({ 'input', 'preview' }) do
    if valid(S.win[k]) then pcall(vim.api.nvim_win_close, S.win[k], true) end
    if S.buf[k] and vim.api.nvim_buf_is_valid(S.buf[k]) then pcall(vim.api.nvim_buf_delete, S.buf[k], { force = true }) end
  end
  S.win, S.buf = {}, {}
  if S.back and valid(S.back) then vim.api.nvim_set_current_win(S.back) end
end

--- opts.text: initial input. opts.syntax: its language; default: by the current buffer's filetype.
--- opts.position: override layout position ('right'|'left'|'top'|'bottom'|'center').
function M.open(opts)
  opts = opts or {}
  if opts.position then
    if not POSITIONS[opts.position] then
      vim.notify('scratchmath: unknown position ' .. tostring(opts.position), vim.log.levels.ERROR)
      return
    end
    if opts.position ~= 'center' then S.docked = opts.position end
    S.position = opts.position
  end
  local syntax = opts.syntax or detect_syntax()
  if M.is_open() then
    if opts.position then relayout(true) end
    if syntax and (opts.text or opts.syntax) then M.set_syntax(syntax) end
    if opts.text then set_text(opts.text) end
    vim.api.nvim_set_current_win(S.win.input)
    return
  end
  local c = M.config
  syntax = syntax or c.syntax
  if not SYNTAX[syntax] then
    vim.notify('scratchmath: unknown syntax ' .. tostring(syntax), vim.log.levels.ERROR)
    return
  end
  S.back = vim.api.nvim_get_current_win()
  S.offset = nil
  local li, lp = layout()

  S.buf.input = vim.api.nvim_create_buf(false, true)
  vim.bo[S.buf.input].filetype = c.filetype
  apply_syntax(syntax)
  vim.bo[S.buf.input].bufhidden = 'wipe'
  S.buf.preview = vim.api.nvim_create_buf(false, true)
  S.chan = vim.api.nvim_open_term(S.buf.preview, {})

  S.win.preview = vim.api.nvim_open_win(S.buf.preview, false, vim.tbl_extend('force', lp,
    { style = 'minimal', border = c.border, title = ' Preview ', title_pos = 'center', focusable = false }))
  S.win.input = vim.api.nvim_open_win(S.buf.input, true, vim.tbl_extend('force', li,
    { style = 'minimal', border = c.border, title = SYNTAX[syntax].title, title_pos = 'center' }))
  vim.wo[S.win.input].wrap = true
  vim.wo[S.win.input].linebreak = true

  S.aug = vim.api.nvim_create_augroup('scratchmath', { clear = true })
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    group = S.aug, buffer = S.buf.input, callback = schedule_render,
  })
  vim.api.nvim_create_autocmd('VimResized', {
    group = S.aug, callback = function() relayout(false) end,
  })
  vim.api.nvim_create_autocmd('FocusLost', { group = S.aug, callback = kitty_delete })
  vim.api.nvim_create_autocmd('FocusGained', {
    group = S.aug, callback = function()
      S.offset = nil
      if S.last and backend() == 'kitty' then kitty_place(unpack(S.last)) end
    end,
  })
  vim.api.nvim_create_autocmd('WinClosed', {
    group = S.aug, pattern = tostring(S.win.input), once = true, callback = function() vim.schedule(M.close) end,
  })
  vim.api.nvim_create_autocmd('VimLeavePre', {
    group = S.aug, callback = function() if S.job then vim.fn.jobstop(S.job) end end,
  })
  vim.keymap.set('n', 'q', M.close, { buffer = S.buf.input, desc = 'Close scratchmath' })

  local sk = c.keymaps and c.keymaps.syntax
  if sk then
    vim.keymap.set('n', sk, function() M.set_syntax() end, { buffer = S.buf.input, desc = 'ScratchMath: switch LaTeX/Typst' })
  end

  S.install_error = nil -- reopening retries a failed install
  if ensure_deps() then ensure_job() end -- warm up the renderer while the user starts typing
  if opts.text then
    set_text(opts.text)
    if c.focus == 'source' and valid(S.back) then vim.api.nvim_set_current_win(S.back)
    else vim.cmd.stopinsert() end
  else
    vim.cmd.startinsert()
  end
end

function M.toggle() if M.is_open() then M.close() else M.open() end end

-- ---------------------------------------------------------------- selections and keymaps

--- operatorfunc: render the text covered by a motion
function M.operator(kind)
  local t = ({ line = 'V', char = 'v', block = '\22' })[kind] or 'v'
  local lines = vim.fn.getregion(vim.fn.getpos("'["), vim.fn.getpos("']"), { type = t })
  M.open({ text = table.concat(lines, '\n') })
end

--- render the current visual selection
function M.visual()
  local lines = vim.fn.getregion(vim.fn.getpos('v'), vim.fn.getpos('.'), { type = vim.fn.mode() })
  vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
  M.open({ text = table.concat(lines, '\n') })
end

local function map_keys()
  for _, m in ipairs(S.maps or {}) do pcall(vim.keymap.del, m[1], m[2]) end
  S.maps = {}
  local k = M.config.keymaps
  if not k then return end
  local function map(mode, lhs, rhs, desc, expr)
    if not lhs then return end
    vim.keymap.set(mode, lhs, rhs, { desc = 'ScratchMath: ' .. desc, expr = expr })
    S.maps[#S.maps + 1] = { mode, lhs }
  end
  local function op(keys)
    return function()
      vim.o.operatorfunc = "v:lua.require'scratchmath'.operator"
      return keys
    end
  end
  map('n', k.operator, op('g@'), 'render {motion}', true)
  map('n', k.line, op('g@_'), 'render line', true)
  map('x', k.visual, M.visual, 'render selection')
  map('n', k.open, M.toggle, 'toggle')
  map('n', k.position, function() M.set_position() end, 'toggle centered/docked layout')
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend('force', M.config, opts or {})
  S.position, S.docked = nil, nil
  S.configured = true
  map_keys()
end

--- called by plugin/ when the user never called setup()
function M.default_keymaps()
  if not S.configured then map_keys() end
end

return M
