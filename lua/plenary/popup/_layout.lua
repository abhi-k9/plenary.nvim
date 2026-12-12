local utils = require "plenary.popup.utils"
local layout = {}

layout.anchors = {
  topleft = "NW",
  topright = "NE",
  botleft = "SW",
  botright = "SE",
}

-- Convert the positional {vim_options} to compatible neovim options and add them to {win_opts}
-- If an option is not given in {vim_options}, fall back to {default_opts}
function layout.position(win_opts, vim_options, default_opts)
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
  win_opts.anchor = layout.anchors[vim_options.pos] or "NW"
end

function layout.window(vim_options)
  local win_opts = {}
  win_opts.relative = "editor"
  win_opts.style = "minimal"
  win_opts.border = "none"

  -- Add positional and sizing config to win_opts
  layout.position(win_opts, vim_options, { width = 1, height = 1 })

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

  return win_opts
end

-- Validate border options before allocating either the buffer or the window.
function layout.border(opts)
  if not opts.border and (opts.border == false or not opts.borderchars) then
    return
  end
  local border = {
    title = opts.title,
    focusable = opts.border_focusable,
    highlight = opts.borderhighlight and string.format("Normal:%s", opts.borderhighlight),
    titlehighlight = opts.titlehighlight,
  }
  if type(opts.border) == "table" and not vim.tbl_isempty(opts.border) then
    assert(#opts.border == 4, "border must have four sides")
    border.border_thickness = {}
    for i, side in ipairs { "top", "right", "bot", "left" } do
      border.border_thickness[side] = utils.bounded(opts.border[i], 0, 1)
    end
  end

  -- Short lists repeat one glyph for all sides and optionally another
  -- for corners. Eight entries describe the sides then corners clockwise.
  local chars = opts.borderchars
  if chars then
    assert(#chars == 1 or #chars == 2 or #chars == 8, "borderchars must contain 1, 2, or 8 characters")
    local fields = { "top", "right", "bot", "left", "topleft", "topright", "botright", "botleft" }
    for i, field in ipairs(fields) do
      if #chars == 8 then
        border[field] = chars[i]
      else
        border[field] = i > 4 and chars[2] or chars[1]
      end
    end
  end
  return border
end

return layout
