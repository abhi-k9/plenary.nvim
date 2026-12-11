--- Translate Vim popup options to Neovim floating windows.
--- See POPUP.md for supported options and remaining gaps.

local Border = require "plenary.window.border"
local Window = require "plenary.window"
local utils = require "plenary.popup.utils"

local popup = {}

popup._pos_map = {
  topleft = "NW",
  topright = "NE",
  botleft = "SW",
  botright = "SE",
}

-- Keep track of popup borders, so we don't have to pass them between functions
popup._borders = {}

-- Callbacks to be called later by popup.execute_callback
popup._callbacks = {}

-- Convert the positional {vim_options} to compatible neovim options and add them to {win_opts}
-- If an option is not given in {vim_options}, fall back to {default_opts}
local function add_position_config(win_opts, vim_options, default_opts)
  default_opts = default_opts or {}

  local cursor_relative_pos = function(pos_str, dim)
    assert(string.find(pos_str, "^cursor"), "Invalid value for " .. dim)
    win_opts.relative = "cursor"
    local line = 0
    if (pos_str):match "cursor%+(%d+)" then
      line = line + tonumber((pos_str):match "cursor%+(%d+)")
    elseif (pos_str):match "cursor%-(%d+)" then
      line = line - tonumber((pos_str):match "cursor%-(%d+)")
    end
    return line
  end

  -- Bounds apply to the content area, excluding the border.
  local width = vim_options.width or default_opts.width
  local height = vim_options.height or default_opts.height
  win_opts.width = utils.bounded(width, vim_options.minwidth, vim_options.maxwidth)
  win_opts.height = utils.bounded(height, vim_options.minheight, vim_options.maxheight)

  -- Vim's numeric popup positions start at 1. Neovim's float coordinates
  -- start at 0. Cursor-relative strings already express an offset.
  if vim_options.line and vim_options.line ~= 0 then
    if type(vim_options.line) == "string" then
      win_opts.row = cursor_relative_pos(vim_options.line, "row")
    else
      win_opts.row = vim_options.line - 1
    end
  else
    win_opts.row = math.floor((vim.o.lines - win_opts.height) / 2)
  end

  if vim_options.col and vim_options.col ~= 0 then
    if type(vim_options.col) == "string" then
      win_opts.col = cursor_relative_pos(vim_options.col, "col")
    else
      win_opts.col = vim_options.col - 1
    end
  else
    win_opts.col = math.floor((vim.o.columns - win_opts.width) / 2)
  end

  -- The anchor selects which corner is placed at the computed coordinates.
  win_opts.anchor = popup._pos_map[vim_options.pos] or "NW"
end

--- Show a buffer number, a string, or a list of lines in a float. Text gets a
--- scratch buffer. Return the content window ID and a table with its border object.
function popup.create(what, vim_options)
  vim_options = utils.apply_defaults(vim_options, { width = 1, posinvert = true, zindex = 50 })
  assert(not vim_options.hidden, "Hidden popups are not supported")

  local bufnr
  if type(what) == "number" then
    bufnr = what
  else
    bufnr = vim.api.nvim_create_buf(false, true)
    assert(bufnr, "Failed to create buffer")

    vim.bo[bufnr].bufhidden = "wipe"
    vim.bo[bufnr].modifiable = true

    -- Treat a string as one line so it follows the same padding and sizing rules as a list.
    if type(what) == "string" then
      what = { what }
    else
      assert(type(what) == "table", '"what" must be a table')
    end

    -- padding    List with numbers, defining the padding
    --     above/right/below/left of the popup (similar to CSS).
    --     An empty list uses a padding of 1 all around.  The
    --     padding goes around the text, inside any border.
    --     Padding uses the 'wincolor' highlight.
    --     Example: [1, 2, 1, 3] has 1 line of padding above, 2
    --     columns on the right, 1 line below and 3 columns on
    --     the left.
    if vim_options.padding then
      local pad_top, pad_right, pad_below, pad_left
      if vim.tbl_isempty(vim_options.padding) then
        pad_top = 1
        pad_right = 1
        pad_below = 1
        pad_left = 1
      else
        local padding = vim_options.padding
        pad_top = padding[1] or 0
        pad_right = padding[2] or 0
        pad_below = padding[3] or 0
        pad_left = padding[4] or 0
      end

      local left_padding = string.rep(" ", pad_left)
      local right_padding = string.rep(" ", pad_right)
      for index = 1, #what do
        what[index] = string.format("%s%s%s", left_padding, what[index], right_padding)
      end

      for _ = 1, pad_top do
        table.insert(what, 1, "")
      end

      for _ = 1, pad_below do
        table.insert(what, "")
      end
    end

    vim.api.nvim_buf_set_lines(bufnr, 0, -1, true, what)
  end

  if type(what) == "number" then
    vim_options.height = vim.api.nvim_buf_line_count(what)
  else
    for _, v in ipairs(what) do
      vim_options.width = math.max(vim_options.width, #v)
    end
    vim_options.height = #what
  end

  local win_opts = {}
  win_opts.relative = "editor"
  win_opts.style = "minimal"
  win_opts.border = "none"

  -- Add positional and sizing config to win_opts
  add_position_config(win_opts, vim_options, { width = 1, height = 1 })

  -- Flip vertically if the popup would overflow and there is more room
  -- on the other side of the requested position.
  if vim_options.posinvert then
    if win_opts.anchor == "NW" or win_opts.anchor == "NE" then
      if win_opts.row + win_opts.height > vim.o.lines and win_opts.row * 2 > vim.o.lines then
        win_opts.row = win_opts.row - win_opts.height - 2
      end
    elseif win_opts.anchor == "SW" or win_opts.anchor == "SE" then
      if win_opts.row - win_opts.height < 0 and win_opts.row * 2 < vim.o.lines then
        win_opts.row = win_opts.row + win_opts.height + 2
      end
    end
  end

  win_opts.zindex = utils.bounded(vim_options.zindex, 1, 32000)
  win_opts.noautocmd = vim_options.noautocmd ~= false
  win_opts.focusable = vim_options.focusable or false

  local win_id = vim.api.nvim_open_win(bufnr, false, win_opts)
  -- Watch the originating buffer before focus can enter the popup.
  local close_on_move = vim_options.moved == "any"
  local close_event = vim.api.nvim_create_autocmd(close_on_move and { "CursorMoved", "CursorMovedI" } or "BufDelete", {
    buffer = close_on_move and vim.api.nvim_get_current_buf() or bufnr,
    once = true,
    nested = true,
    callback = function()
      Window.try_close(win_id)
    end,
  })

  if vim_options.time then
    vim.defer_fn(function()
      Window.try_close(win_id, false)
    end, vim_options.time)
  end

  if vim_options.cursorline then
    vim.wo[win_id][0].cursorline = true
  end

  if vim_options.wrap ~= nil then
    -- Restrict both the option and any OptionSet event to this window.
    vim.api.nvim_win_call(win_id, function()
      vim.cmd.setlocal {
        args = { vim_options.wrap and "wrap" or "nowrap" },
        mods = { noautocmd = win_opts.noautocmd },
      }
    end)
  end

  local should_show_border = vim_options.border or (vim_options.border == nil and vim_options.borderchars)
  local border_options = {}

  -- border    List with numbers, defining the border thickness
  --     above/right/below/left of the popup (similar to CSS).
  --     Only values of zero and non-zero are recognized.
  --     An empty list uses a border all around.
  if type(vim_options.border) == "table" and not vim.tbl_isempty(vim_options.border) then
    if #vim_options.border ~= 4 then
      error(string.format("Invalid configuration for border: %s", vim.inspect(vim_options.border)))
    end
    border_options.border_thickness = {
      top = utils.bounded(vim_options.border[1], 0, 1),
      right = utils.bounded(vim_options.border[2], 0, 1),
      bot = utils.bounded(vim_options.border[3], 0, 1),
      left = utils.bounded(vim_options.border[4], 0, 1),
    }
  end

  if should_show_border and vim_options.borderchars then
    -- borderchars  List with characters, defining the character to use
    --     for the top/right/bottom/left border.  Optionally
    --     followed by the character to use for the
    --     topleft/topright/botright/botleft corner.
    --     Example: ['-', '|', '-', '|', '┌', '┐', '┘', '└']
    --     When the list has one character it is used for all.
    --     When the list has two characters the first is used for
    --     the border lines, the second for the corners.
    local b_top, b_right, b_bot, b_left, b_topleft, b_topright, b_botright, b_botleft
    if #vim_options.borderchars == 1 then
      local b_char = vim_options.borderchars[1]
      b_top, b_right, b_bot, b_left, b_topleft, b_topright, b_botright, b_botleft =
        b_char, b_char, b_char, b_char, b_char, b_char, b_char, b_char
    elseif #vim_options.borderchars == 2 then
      local b_char = vim_options.borderchars[1]
      local c_char = vim_options.borderchars[2]
      b_top, b_right, b_bot, b_left, b_topleft, b_topright, b_botright, b_botleft =
        b_char, b_char, b_char, b_char, c_char, c_char, c_char, c_char
    elseif #vim_options.borderchars == 8 then
      b_top, b_right, b_bot, b_left, b_topleft, b_topright, b_botright, b_botleft = unpack(vim_options.borderchars)
    else
      error '"borderchars" must contain 1, 2, or 8 characters'
    end

    border_options.top = b_top
    border_options.bot = b_bot
    border_options.right = b_right
    border_options.left = b_left
    border_options.topleft = b_topleft
    border_options.topright = b_topright
    border_options.botright = b_botright
    border_options.botleft = b_botleft
  end

  local border
  if should_show_border then
    border_options.title = vim_options.title
    border_options.focusable = vim_options.border_focusable
    border_options.highlight = vim_options.borderhighlight and string.format("Normal:%s", vim_options.borderhighlight)
    border_options.titlehighlight = vim_options.titlehighlight
    border = Border:new(bufnr, win_id, win_opts, border_options)
    popup._borders[win_id] = border
  end

  if vim_options.highlight then
    vim.wo[win_id][0].winhl = string.format("Normal:%s,EndOfBuffer:%s", vim_options.highlight, vim_options.highlight)
  end

  if vim_options.enter ~= false then
    -- set focus after border creation so that it's properly placed (especially
    -- in relative cursor layout)
    if vim_options.noautocmd then
      vim.cmd("noautocmd lua vim.api.nvim_set_current_win(" .. win_id .. ")")
    else
      vim.api.nvim_set_current_win(win_id)
    end
  end

  local callback
  if vim_options.callback then
    callback = function()
      local row = vim.api.nvim_win_get_cursor(win_id)[1]
      local selection = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1]
      vim_options.callback(win_id, selection)
      Window.try_close(win_id)
    end
    popup._callbacks[bufnr] = callback
    vim.keymap.set("n", "<CR>", function()
      popup.execute_callback(bufnr)
    end, { buffer = bufnr })
  end

  -- A popup may close without a selection or cursor movement. Drop any
  -- state that would otherwise retain its buffer, border, or callback.
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win_id),
    once = true,
    callback = function()
      popup._borders[win_id] = nil
      if popup._callbacks[bufnr] == callback then
        popup._callbacks[bufnr] = nil
      end
      pcall(vim.api.nvim_del_autocmd, close_event)
    end,
  })

  if vim_options.finalize_callback then
    vim_options.finalize_callback(win_id, bufnr)
  end

  return win_id, {
    win_id = win_id,
    border = border,
  }
end

-- Move popup with window id {win_id} to the position specified with {vim_options}.
-- {vim_options} may contain the following items that determine the popup position/size:
-- - line
-- - col
-- - height
-- - width
-- - maxheight/minheight
-- - maxwidth/minwidth
-- - pos
-- Unimplemented vim options here include: fixed
function popup.move(win_id, vim_options)
  -- Create win_options
  local win_opts = {}
  win_opts.relative = "editor"

  local default_opts = {
    width = vim.api.nvim_win_get_width(win_id),
    height = vim.api.nvim_win_get_height(win_id),
  }

  -- Add positional and sizing config to win_opts
  add_position_config(win_opts, vim_options, default_opts)

  -- Update content window
  vim.api.nvim_win_set_config(win_id, win_opts)

  -- Update border window (if present)
  local border = popup._borders[win_id]
  if border ~= nil then
    border:move(win_opts, border._border_win_options)
  end
end

function popup.execute_callback(bufnr)
  local callback = popup._callbacks[bufnr]
  if callback then
    popup._callbacks[bufnr] = nil
    callback()
  end
end

return popup
