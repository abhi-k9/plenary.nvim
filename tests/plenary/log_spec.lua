local log = require "plenary.log"
local eq = assert.are.same

describe("logging", function()
  local file, logger
  before_each(function()
    file = vim.fn.tempname()
    logger = log.new { outfile = file, level = "info", use_console = false }
  end)
  after_each(function()
    vim.fn.delete(file)
  end)

  it("evaluates lazy messages only for enabled levels", function()
    local calls = 0
    local function message()
      calls = calls + 1
      return "computed"
    end
    logger.lazy_debug(message)
    eq(0, calls)
    logger.lazy_info(message)
    eq(1, calls)
    assert(vim.fn.readfile(file)[1]:find("computed", 1, true))
  end)

  it("accepts file messages and leaves the logger configuration alone", function()
    logger.use_console = "sync"
    logger.file_info "one message"
    logger.file_info({ "two", "parts" }, { info_level = 2 })
    eq("sync", logger.use_console)
    eq(nil, logger.info_level)
    local messages = vim.fn.readfile(file)
    assert(messages[1]:find("one message", 1, true))
    assert(messages[2]:find("two parts", 1, true))
  end)
end)
