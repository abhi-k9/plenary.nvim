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
    :wait(15000)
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

  for _, sequential in ipairs { true, false } do
    it("stops descendants and cleans up child temp files (sequential=" .. tostring(sequential) .. ")", function()
      -- This helper has a bounded lifetime even on a broken runner. A surviving
      -- process acknowledges a release file created only after the harness exits.
      local python = vim.fn.executable "python3" == 1 and "python3" or "python"
      local script = root .. "/watch.py"
      vim.fn.writefile({
        "import pathlib, time",
        "here = pathlib.Path(__file__).parent",
        "(here / 'ready').touch()",
        "for _ in range(500):",
        "    if (here / 'release').exists():",
        "        (here / 'survived').touch()",
        "        break",
        "    time.sleep(.01)",
      }, script)
      vim.fn.writefile({
        "local root = " .. vim.inspect(root),
        "local tmp = vim.env.TMPDIR",
        "vim.fn.writefile({tmp or ''}, root .. '/tmp')",
        "assert(vim.uv.spawn(" .. vim.inspect(python) .. ", { args = { root .. '/watch.py' } }, function() end))",
        "vim.wait(8000)",
      }, file)
      vim.fn.writefile({
        "local root = " .. vim.inspect(root),
        [[it("finishes independently", function()]],
        [[  assert.are.equal("1500", vim.env.PLENARY_TEST_TIMEOUT)]],
        [[  vim.fn.writefile({vim.env.TMPDIR}, root .. "/sibling")]],
        [[end)]],
      }, root .. "/z_spec.lua")
      local code, output =
        run("PlenaryBustedDirectory " .. root .. " { timeout = 1500, sequential = " .. tostring(sequential) .. " }")
      eq(1, code, output)
      assert.is_truthy(output:find("Timed out running", 1, true))
      eq(1, vim.fn.filereadable(root .. "/ready"), output)
      vim.fn.writefile({}, root .. "/release")
      assert.is_false(vim.wait(400, function()
        return vim.fn.filereadable(root .. "/survived") == 1
      end, 10))
      local tmp = vim.fn.readfile(root .. "/tmp")[1]
      assert.is_truthy(tmp and tmp ~= "" and tmp ~= vim.env.TMPDIR)
      eq(0, vim.fn.isdirectory(tmp))
      local sibling = vim.fn.readfile(root .. "/sibling")[1]
      assert.is_truthy(sibling and sibling ~= tmp)
      eq(0, vim.fn.isdirectory(sibling))
    end)
  end

  it("fails if a child exits successfully before Busted finishes", function()
    vim.fn.writefile({ [[vim.cmd "qa!"]] }, file)
    eq(1, run("PlenaryBustedFile " .. file))
  end)

  it("honors keep_going after an incomplete spec", function()
    vim.fn.writefile({ [[vim.cmd "qa!"]] }, file)
    local marker = root .. "/later"
    vim.fn.writefile({ "vim.fn.writefile({}, " .. vim.inspect(marker) .. ")" }, root .. "/z_spec.lua")
    eq(1, run("PlenaryBustedDirectory " .. root .. " { sequential = true, keep_going = false }"))
    eq(0, vim.fn.filereadable(marker))
    eq(1, run("PlenaryBustedDirectory " .. root .. " { sequential = true }"))
    eq(1, vim.fn.filereadable(marker))
  end)

  it("keeps braces in existing directory names and refuses wildcard substitutions", function()
    local dir = root .. "/[%$#] {suite}"
    vim.fn.mkdir(dir)
    vim.fn.writefile({ "error('literal directory')" }, dir .. "/literal_spec.lua")
    local code, output = run("PlenaryBustedDirectory " .. dir)
    eq(1, code, output)
    assert.is_truthy(output:find("literal directory", 1, true))
    local status, log = run("PlenaryBustedDirectory " .. dir .. " { sequential = true }")
    eq(1, status)
    assert.is_truthy(log:find("literal directory", 1, true))
    vim.fn.writefile({ "it('ok', function() end)" }, file)
    eq(1, run("PlenaryBustedFile " .. root .. "/[n]amed_spec.lua"))
  end)

  it("runs remaining cleanup and sibling tests after hook errors", function()
    vim.fn.writefile({
      [[describe("hooks", function()]],
      [[  local count = 0]],
      [[  before_each(function() if count == 0 then error("setup failed") end end)]],
      [[  after_each(function() if count == 0 then error("teardown failed") end end)]],
      [[  after_each(function() count = count + 1 end)]],
      [[  it("broken", function() error("unexpected body") end)]],
      [[  it("sibling", function() assert.are.equal(1, count) end)]],
      [[end)]],
    }, file)
    local code, output = run("PlenaryBustedFile " .. file .. " { junit = " .. vim.inspect(report) .. " }")
    eq(1, code, output)
    local xml = table.concat(vim.fn.readfile(report), "\n")
    for _, text in ipairs { "setup failed", "teardown failed", "hooks sibling" } do
      assert.is_truthy(xml:find(text, 1, true), xml)
    end
    assert.is_falsy(xml:find("unexpected body", 1, true))
  end)

  it("reports failures after resuming a spec from a fast event", function()
    vim.fn.writefile({
      [[local co = coroutine.running()]],
      [[local timer = vim.uv.new_timer()]],
      [[timer:start(1, 0, function() timer:close() assert(coroutine.resume(co)) end)]],
      [[coroutine.yield()]],
      [[it("resumed", function() error("resumed failure") end)]],
    }, file)
    local code, output =
      run("PlenaryBustedFile " .. file .. " { timeout = 2000, junit = " .. vim.inspect(report) .. " }")
    eq(1, code, output)
    local xml = table.concat(vim.fn.readfile(report), "\n")
    assert.is_truthy(xml:find("resumed failure", 1, true), xml)
  end)

  it("rejects missing or throwing initializers before running the spec", function()
    local init = root .. "/init.lua"
    local marker = root .. "/ran"
    vim.fn.writefile({ "vim.fn.writefile({}, " .. vim.inspect(marker) .. ")" }, file)
    local command = "PlenaryBustedFile " .. file .. " { minimal_init = " .. vim.inspect(init) .. " }"
    eq(1, run(command))
    vim.fn.writefile({ [[error("broken initializer")]] }, init)
    local code, output = run(command)
    eq(1, code, output)
    assert.is_truthy(output:find("broken initializer", 1, true))
    eq(0, vim.fn.filereadable(marker))
  end)

  it("fails malformed headless commands and spawn failures", function()
    vim.fn.writefile({ "it('ok', function() end)" }, file)
    eq(1, run("PlenaryBustedFile " .. file .. " { timeout = -1 }"))
    eq(1, run("PlenaryBustedFile " .. file .. " { filter = }"))
    eq(1, run("PlenaryBustedDirectory " .. root .. " { nvim_cmd = 'missing-test-nvim' }"))
  end)
end)
