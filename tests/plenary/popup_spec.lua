local popup = require "plenary.popup"

local eq = assert.are.same

describe("plenary.popup", function()
  before_each(function()
    vim.cmd [[highlight PopupColor1 ctermbg=lightblue guibg=lightblue]]
    vim.cmd [[highlight PopupColor2 ctermbg=lightcyan guibg=lightcyan]]
  end)

  after_each(function()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative ~= "" then
        vim.api.nvim_win_close(win, true)
      end
    end
  end)

  it("can create a very simple window", function()
    local win_id = popup.create("hello there", {
      line = 1,
      col = 1,
      width = 20,
    })

    local win_config = vim.api.nvim_win_get_config(win_id)
    eq(20, win_config.width)
  end)

  it("can create a very simple window after 'set nomodifiable'", function()
    vim.o.modifiable = false
    local win_id = popup.create("hello there", {
      line = 1,
      col = 1,
      width = 20,
    })

    local win_config = vim.api.nvim_win_get_config(win_id)
    eq(20, win_config.width)
    vim.o.modifiable = true
  end)

  it("can apply a highlight", function()
    local win_id = popup.create("hello there", {
      highlight = "PopupColor1",
    })

    eq("Normal:PopupColor1,EndOfBuffer:PopupColor1", vim.wo[win_id][0].winhl)
  end)

  it("can create a border", function()
    local win_id, config = popup.create("hello border", {
      line = 2,
      col = 3,
      border = {},
    })

    eq(true, vim.api.nvim_win_is_valid(win_id))

    local border_id = config.border.win_id
    assert(border_id, "Has a border win id")
    eq(true, vim.api.nvim_win_is_valid(border_id))
  end)

  it("can apply a border highlight", function()
    local _, opts = popup.create("hello there", {
      border = true,
      borderhighlight = "PopupColor2",
    })

    local border_win_id = opts.border.win_id
    eq("Normal:PopupColor2", vim.wo[border_win_id][0].winhl)
  end)

  it("can ignore border highlight with no border", function()
    local _ = popup.create("hello there", {
      border = false,
      borderhighlight = "PopupColor3",
    })
  end)

  it("can do basic padding", function()
    local win_id = popup.create("12345", {
      line = 1,
      col = 1,
      padding = {},
    })

    local bufnr = vim.api.nvim_win_get_buf(win_id)
    eq({ "", " 12345 ", "" }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
  end)

  it("can do padding and border", function()
    local win_id, config = popup.create("hello border", {
      line = 2,
      col = 2,
      border = {},
      padding = {},
    })

    local bufnr = vim.api.nvim_win_get_buf(win_id)
    eq({ "", " hello border ", "" }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))

    local border_id = config.border.win_id
    assert(border_id, "Has a border win id")
    eq(true, vim.api.nvim_win_is_valid(border_id))
  end)

  describe("borderchars", function()
    -- Inspect the border's scratch buffer to verify the exact characters and
    -- spacing drawn around the content window.
    local test_border = function(name, borderchars, expected)
      it(name, function()
        local _, config = popup.create("all the plus signs", {
          line = 8,
          col = 55,
          padding = { 0, 3, 0, 3 },
          borderchars = borderchars,
        })

        local border_id = config.border.win_id
        local border_bufnr = vim.api.nvim_win_get_buf(border_id)
        eq(expected, vim.api.nvim_buf_get_lines(border_bufnr, 0, -1, false))
      end)
    end

    test_border("can support multiple border patterns", { "+" }, {
      "++++++++++++++++++++++++++",
      "+                        +",
      "++++++++++++++++++++++++++",
    })

    test_border("can support multiple patterns inside the borderchars", { "-", "+" }, {
      "+------------------------+",
      "-                        -",
      "+------------------------+",
    })
  end)

  describe("what", function()
    it("can be an existing bufnr", function()
      local bufnr = vim.api.nvim_create_buf(false, false)
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "pass bufnr 1", "pass bufnr 2" })
      local win_id = popup.create(bufnr, {
        line = 8,
        col = 55,
        minwidth = 20,
      })

      eq(bufnr, vim.api.nvim_win_get_buf(win_id))
      eq({ "pass bufnr 1", "pass bufnr 2" }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
    end)
  end)

  it("sets wrap locally when autocommands are suppressed", function()
    local original = vim.wo.wrap
    local win = popup.create("hello", { enter = false, wrap = not original, noautocmd = true })
    eq(not original, vim.wo[win][0].wrap)
    eq(original, vim.wo.wrap)
  end)

  it("closes the popup and its border when the source cursor moves", function()
    local win, config = popup.create("hello", { enter = false, moved = "any", border = true })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
    eq(false, vim.api.nvim_win_is_valid(win))
    eq(false, vim.api.nvim_win_is_valid(config.border.win_id))
    eq(nil, popup._borders[win])
  end)

  it("replaces the title highlight when the border is redrawn", function()
    local _, config = popup.create("hello world", { border = true, title = "one", titlehighlight = "PopupColor1" })
    local border = config.border
    border:change_title("two", "NW")
    local ns = vim.api.nvim_get_namespaces()["plenary.window.border"]
    local marks = vim.api.nvim_buf_get_extmarks(border.bufnr, ns, 0, -1, { details = true })
    eq(1, #marks)
    eq("PopupColor1", marks[1][4].hl_group)
    eq(#"╔", marks[1][3])
    eq(#"╔ two ", marks[1][4].end_col)
  end)

  it("calls the selection callback once for the row under the cursor", function()
    local selections = {}
    local win = popup.create({ "option 1", "option 2" }, {
      line = "cursor+2",
      col = "cursor+2",
      cursorline = true,
      callback = function(win_id, selection)
        table.insert(selections, { win_id, selection })
      end,
    })
    local buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_cursor(win, { 2, 0 })
    popup.execute_callback(buf)
    popup.execute_callback(buf)
    eq({ { win, "option 2" } }, selections)
    eq(false, vim.api.nvim_win_is_valid(win))
  end)

  it("returns selected text from an existing buffer", function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "first", "second" })
    local selected
    local win = popup.create(buf, {
      callback = function(_, text)
        selected = text
      end,
    })
    vim.api.nvim_win_set_cursor(win, { 2, 0 })
    popup.execute_callback(buf)
    eq("second", selected)
    vim.api.nvim_buf_delete(buf, {})
  end)

  it("restores a buffer-local Enter mapping on selection and dismissal", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local function original() end
    vim.keymap.set("n", "<CR>", original, { buffer = buf, silent = true, desc = "Original action" })
    for _, select in ipairs { true, false } do
      local win = popup.create(buf, { callback = function() end })
      if select then
        popup.execute_callback(buf)
      else
        vim.api.nvim_win_close(win, true)
      end
      local mapping = vim.api.nvim_buf_call(buf, function()
        return vim.fn.maparg("<CR>", "n", false, true)
      end)
      eq(original, mapping.callback)
      eq("Original action", mapping.desc)
      eq(1, mapping.silent)
    end
    vim.api.nvim_buf_delete(buf, {})
  end)

  it("keeps mappings installed after popup creation", function()
    local buf = vim.api.nvim_create_buf(false, true)
    local win = popup.create(buf, { callback = function() end })
    vim.keymap.set("n", "<CR>", "new", { buffer = buf })
    vim.api.nvim_win_close(win, true)
    eq("new", vim.api.nvim_buf_get_keymap(buf, "n")[1].rhs)
    vim.api.nvim_buf_delete(buf, {})
  end)

  it("redraws clipped sides when a popup moves inward", function()
    local win, opts = popup.create("test", { line = 1, col = 1, border = true })
    popup.move(win, { line = 5, col = 5 })
    eq({ "╔════╗", "║    ║", "╚════╝" }, opts.border.contents)
    popup.move(win, { line = 1, col = 1 })
    popup.move(win, { line = 5, col = 5 })
    eq("╔════╗", opts.border.contents[1])
  end)

  it("validates borders before opening a window and preserves the supplied lines", function()
    local before = #vim.api.nvim_list_wins()
    eq(false, pcall(popup.create, "test", { border = { 1, 1 } }))
    eq(before, #vim.api.nvim_list_wins())
    local lines = { "界" }
    local win = popup.create(lines, { padding = { 0, 1, 0, 1 } })
    eq({ "界" }, lines)
    eq(4, vim.api.nvim_win_get_width(win))
  end)

  it("drops callbacks when a popup is dismissed without a selection", function()
    local win = popup.create("dismiss", {
      callback = function()
        error "unexpected callback"
      end,
    })
    local buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_close(win, true)
    eq(nil, popup._callbacks[buf])
  end)
end)
