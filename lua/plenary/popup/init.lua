--- Translate Vim popup options to Neovim floating windows.
--- See POPUP.md for supported options and remaining gaps.

local Border = require "plenary.window.border"
local Window = require "plenary.window"
local utils = require "plenary.popup.utils"

local layout = require "plenary.popup._layout"
local selection = require "plenary.popup._selection"

local popup = { _pos_map = layout.anchors, _callbacks = selection.active }

-- Keep track of popup borders, so we don't have to pass them between functions
popup._borders = {}

-- Build a fresh list so adding padding never changes the caller's text.
local function content(what, opts)
  if type(what) == "number" then
    local buf = what == 0 and vim.api.nvim_get_current_buf() or what
    opts.height = vim.api.nvim_buf_line_count(buf)
    return buf
  end
  local source = type(what) == "string" and { what } or what
  assert(type(source) == "table", "Expected text, lines or a buffer number")
  local padding = opts.padding or {}
  if opts.padding and vim.tbl_isempty(padding) then
    padding = { 1, 1, 1, 1 }
  end
  local left = string.rep(" ", padding[4] or 0)
  local right = string.rep(" ", padding[2] or 0)
  local lines = {}
  for _ = 1, padding[1] or 0 do
    lines[#lines + 1] = ""
  end
  for _, line in ipairs(source) do
    local text = left .. line .. right
    lines[#lines + 1] = text
    opts.width = math.max(opts.width, vim.fn.strdisplaywidth(text))
  end
  for _ = 1, padding[3] or 0 do
    lines[#lines + 1] = ""
  end
  opts.height = math.max(1, #lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, true, lines)
  return buf
end

local function watch_close(win_id, bufnr, opts)
  local source = opts.moved == "any"
  local event = vim.api.nvim_create_autocmd(source and { "CursorMoved", "CursorMovedI" } or "BufDelete", {
    buffer = source and vim.api.nvim_get_current_buf() or bufnr,
    once = true,
    nested = true,
    callback = function()
      Window.try_close(win_id)
    end,
  })

  local timer
  if opts.time then
    timer = vim.defer_fn(function()
      Window.try_close(win_id, false)
    end, opts.time)
  end

  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win_id),
    once = true,
    callback = function()
      popup._borders[win_id] = nil
      pcall(vim.api.nvim_del_autocmd, event)
      if timer and not timer:is_closing() then
        timer:close()
      end
      selection.detach(bufnr, win_id)
    end,
  })
end

---@class PlenaryPopupOptions
---@field line? number|string
---@field col? number|string
---@field pos? string
---@field width? integer
---@field height? integer
---@field minwidth? integer
---@field maxwidth? integer
---@field minheight? integer
---@field maxheight? integer
---@field border? boolean|integer[]
---@field borderchars? string[]
---@field title? string|table[]
---@field titlehighlight? string
---@field borderhighlight? string
---@field highlight? string
---@field padding? integer[]
---@field enter? boolean
---@field focusable? boolean
---@field noautocmd? boolean
---@field wrap? boolean
---@field cursorline? boolean
---@field time? integer
---@field moved? string
---@field callback? fun(win_id: integer, selection: string)
---@field finalize_callback? fun(win_id: integer, bufnr: integer)

--- Open a popup from text or an existing buffer. Scratch buffers are wiped on close.
---@param what string|string[]|integer
---@param vim_options? PlenaryPopupOptions
---@return integer win_id, {win_id: integer, border: table?} details
function popup.create(what, vim_options)
  vim_options = utils.apply_defaults(vim_options, { width = 1, posinvert = true, zindex = 50 })
  assert(not vim_options.hidden, "Hidden popups are not supported")
  local border_options = layout.border(vim_options)
  local bufnr = content(what, vim_options)
  local win_opts = layout.window(vim_options)
  local win_id = vim.api.nvim_open_win(bufnr, false, win_opts)
  -- Register the source buffer before focus can enter the popup.
  watch_close(win_id, bufnr, vim_options)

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

  local border
  if border_options then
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

  if vim_options.callback then
    selection.attach(bufnr, win_id, vim_options.callback)
  end

  if vim_options.finalize_callback then
    vim_options.finalize_callback(win_id, bufnr)
  end

  return win_id, {
    win_id = win_id,
    border = border,
  }
end

--- Reposition the content and its border together. Unspecified dimensions are retained.
---@param win_id integer
---@param vim_options PlenaryPopupOptions
function popup.move(win_id, vim_options)
  -- Create win_options
  local win_opts = {}
  win_opts.relative = "editor"

  local default_opts = {
    width = vim.api.nvim_win_get_width(win_id),
    height = vim.api.nvim_win_get_height(win_id),
  }

  -- Add positional and sizing config to win_opts
  layout.position(win_opts, vim_options, default_opts)

  -- Update content window
  vim.api.nvim_win_set_config(win_id, win_opts)

  -- Update border window (if present)
  local border = popup._borders[win_id]
  if border ~= nil then
    border:move(win_opts, border._border_win_options)
  end
end

popup.execute_callback = selection.execute

return popup
