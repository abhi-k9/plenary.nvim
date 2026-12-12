local Window = require "plenary.window"
local api = vim.api
local selection = { active = {} }

local function enter_mapping()
  return vim.fn.maparg("<CR>", "n", false, true)
end

-- A keymap belongs to the buffer, but each popup has its own selection.
-- Save the original local map once, even when two popups share the buffer.
function selection.attach(buf, win, callback)
  local state = selection.active[buf]
  if not state then
    state = { windows = {} }
    selection.active[buf] = state
    local previous = api.nvim_buf_call(buf, enter_mapping)
    if previous.buffer == 1 then
      state.previous = previous
    end
    state.enter = function()
      selection.execute(buf)
    end
    vim.keymap.set("n", "<CR>", state.enter, { buffer = buf })
  end
  state.windows[win] = callback
end

function selection.detach(buf, win)
  local state = selection.active[buf]
  if not state then
    return
  end
  state.windows[win] = nil
  if next(state.windows) then
    return
  end
  selection.active[buf] = nil
  if not api.nvim_buf_is_loaded(buf) then
    return
  end
  api.nvim_buf_call(buf, function()
    -- Leave any mapping installed by the plugin during selection untouched.
    if enter_mapping().callback == state.enter then
      vim.keymap.del("n", "<CR>", { buffer = buf })
      if state.previous then
        vim.fn.mapset("n", false, state.previous)
      end
    end
  end)
end

function selection.execute(buf)
  local state = selection.active[buf]
  if not state then
    return
  end
  local win = api.nvim_get_current_win()
  if not state.windows[win] then
    win = next(state.windows)
  end
  local callback = state.windows[win]
  local row = api.nvim_win_get_cursor(win)[1]
  local text = api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
  selection.detach(buf, win)
  callback(win, text)
  Window.try_close(win)
end

return selection
