if vim.g.loaded_scratchmath then return end
vim.g.loaded_scratchmath = true

vim.api.nvim_create_user_command('ScratchMath', function(a)
  local sm = require('scratchmath')
  if a.range > 0 then -- :'<,'>ScratchMath renders the selected lines
    sm.open({ text = table.concat(vim.api.nvim_buf_get_lines(0, a.line1 - 1, a.line2, false), '\n') })
    return
  end
  local act = a.args ~= '' and a.args or 'toggle'
  if act == 'open' or act == 'close' or act == 'toggle' or act == 'install' then sm[act]()
  elseif act == 'latex' or act == 'typst' then -- switch the open panes, or open them in that language
    if sm.is_open() then sm.set_syntax(act) else sm.open({ syntax = act }) end
  elseif act == 'position' then sm.set_position()
  elseif act == 'center' or act == 'right' or act == 'left' or act == 'top' or act == 'bottom' then
    sm.set_position(act)
  else vim.notify('ScratchMath: unknown action ' .. act, vim.log.levels.ERROR) end
end, {
  nargs = '?', range = true,
  complete = function()
    return { 'open', 'close', 'toggle', 'install', 'latex', 'typst', 'position', 'center', 'right', 'left', 'top', 'bottom' }
  end,
})

-- default keymaps, unless the user configures them through setup()
require('scratchmath').default_keymaps()
