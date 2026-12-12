local eq = assert.are.same

local function run(command, env)
  local result = vim
    .system({
      vim.v.progpath,
      "--headless",
      "--noplugin",
      "-u",
      "scripts/minimal.vim",
      "-i",
      "NONE",
      "-c",
      command,
      "-c",
      -- A successful harness command exits Neovim itself. This distinct code
      -- makes a command that unexpectedly returns visible to the parent test.
      "99cq",
    }, { env = env, text = true })
    :wait()
  return result.code, result.stdout .. result.stderr
end

describe("test harness", function()
  local root, file, report
  before_each(function()
    root = vim.fn.tempname() .. " suite's directory"
    file = root .. "/named_spec.lua"
    report = root .. "/report.xml"
    vim.fn.mkdir(root, "p")
  end)
  after_each(function()
    vim.fn.delete(root, "rf")
  end)

  it("ignores the user's initialization unless an init is requested", function()
    vim.fn.writefile({
      [[describe("isolated", function()]],
      [[  it("starts clean", function() assert.is_nil(vim.g.unexpected_init) end)]],
      [[end)]],
    }, file)
    local env = { VIMINIT = "let g:unexpected_init = 1" }
    eq(0, run("PlenaryBustedFile " .. file, env))
    local init = root .. "/requested.vim"
    vim.fn.writefile({ "let g:unexpected_init = 1" }, init)
    eq(1, run("PlenaryBustedFile " .. file .. " { minimal_init = " .. vim.inspect(init) .. " }"))
  end)

  it("fails discovery for a missing directory even with allow_empty", function()
    local code, output = run("PlenaryBustedDirectory " .. root .. "/missing { allow_empty = true }")
    eq(1, code)
    assert.is_truthy(output:find("Could not discover tests", 1, true))
  end)

  it("requires opt-in for an empty directory", function()
    eq(1, run("PlenaryBustedDirectory " .. root))
    eq(0, run("PlenaryBustedDirectory " .. root .. " { allow_empty = true }"))
  end)

  it("filters by literal test names and writes escaped JUnit XML", function()
    vim.fn.writefile({
      [[describe("suite &", function()]],
      [[  before_each(function() _G.filtered_setup = true end)]],
      [[  it("match [x] <ok>", function() assert.is_true(_G.filtered_setup) end)]],
      [[  it("other", function() error("fail <here>") end)]],
      [[  pending("later")]],
      [[end)]],
    }, file)

    local options = "{ filter = '[x]', junit = " .. vim.inspect(report) .. " }"
    eq(0, run("PlenaryBustedFile " .. file .. " " .. options))
    local xml = table.concat(vim.fn.readfile(report), "\n")
    assert.is_truthy(xml:find('tests="1" failures="0"', 1, true))
    assert.is_truthy(xml:find("suite &amp; match [x] &lt;ok&gt;", 1, true))
    assert.is_falsy(xml:find("other", 1, true))
    eq(1, run("PlenaryBustedDirectory " .. root .. " { filter = 'no matching test' }"))
    eq(0, run("PlenaryBustedDirectory " .. root .. " " .. options))

    local bad_spec = root .. "/bad_spec.lua"
    vim.fn.writefile({ "error('cannot load & run')" }, bad_spec)
    eq(1, run("PlenaryBustedDirectory " .. root .. " { junit = " .. vim.inspect(report) .. " }"))
    xml = table.concat(vim.fn.readfile(report), "\n")
    assert.is_truthy(xml:find('tests="4" failures="1" errors="1" skipped="1"', 1, true))
    assert.is_truthy(xml:find("fail &lt;here&gt;", 1, true))
    assert.is_truthy(xml:find("cannot load &amp; run", 1, true))

    -- Check the actual bytes. readfile converts embedded NUL bytes back to
    -- newlines and would hide malformed XML in a failing assertion's trace.
    local python = vim.fn.executable "python3" == 1 and "python3" or "python"
    local parsed = vim
      .system({
        python,
        "-c",
        [[import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
assert "stack traceback" in root.find(".//failure").text
assert "cannot load & run" in root.find(".//error").text]],
        report,
      })
      :wait()
    eq(0, parsed.code, parsed.stderr)
  end)

  it("terminates a timed-out spec and records an error", function()
    vim.fn.writefile({ "vim.wait(5000)" }, file)
    local code, output =
      run("PlenaryBustedDirectory " .. root .. " { timeout = 100, junit = " .. vim.inspect(report) .. " }")
    eq(1, code)
    assert.is_truthy(output:find("Timed out running", 1, true))
    local xml = table.concat(vim.fn.readfile(report), "\n")
    assert.is_truthy(xml:find('errors="1"', 1, true))
  end)
end)
