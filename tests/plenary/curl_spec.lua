local curl = require "plenary.curl"
local eq = assert.are.same
local incl = function(p, s)
  return (nil ~= string.find(s, p))
end

describe("CURL Wrapper:", function()
  local base_url, server, startup_error
  before_each(function()
    if base_url then
      return
    end
    assert(not startup_error, startup_error)

    -- Reuse one server across this spec. It binds a free port and publishes it
    -- in the readiness file so parallel Neovim children can run independently.
    local ready = vim.fn.tempname()
    local python = vim.fn.executable "python3" == 1 and "python3" or "python"
    local stderr, exit_code = {}, nil
    server = vim.fn.jobstart({ python, "tests/fixtures/http_echo.py", ready }, {
      stderr_buffered = true,
      on_stderr = function(_, data)
        stderr = data
      end,
      on_exit = function(_, code)
        exit_code = code
      end,
    })
    local port
    if server > 0 then
      -- A cold Python start on hosted macOS can exceed five seconds.
      -- Readiness is independent of the deadlines on individual transfers.
      vim.wait(15000, function()
        if vim.fn.filereadable(ready) == 1 then
          port = tonumber(vim.fn.readfile(ready)[1])
        end
        return port ~= nil or exit_code ~= nil
      end)
    end
    vim.fn.delete(ready)
    if not port then
      if server > 0 and not exit_code then
        vim.fn.jobstop(server)
      end
      startup_error = string.format(
        "could not start loopback HTTP fixture (%s, job=%s, exit=%s): %s",
        python,
        server,
        tostring(exit_code),
        table.concat(stderr, "\n")
      )
      error(startup_error)
    end
    base_url = "http://127.0.0.1:" .. port
  end)
  describe("request", function() -----------------------------------------------
    it("sends and returns table.", function()
      eq(
        "table",
        type(curl.request {
          url = base_url .. "/get",
          method = "get",
          accept = "application/json",
        })
      )
    end)

    it("should accept the url as first argument.", function()
      local res = curl.get(base_url .. "/get", {
        accept = "application/json",
      })
      eq(200, res.status)
    end)
  end)

  describe("GET", function() --------------------------------------------------
    it("sends and returns table.", function()
      eq(
        "table",
        type(curl.get {
          url = base_url .. "/get",
          accept = "application/json",
        })
      )
    end)

    it("should accept the url as first argument.", function()
      local res = curl.get(base_url .. "/get", {
        accept = "application/json",
      })
      eq(200, res.status) -- table has response status
    end)

    it("sends encoded URL query params.", function()
      local query = { name = "john Doe", key = "123456" }
      local response = curl.get(base_url .. "/get", {
        query = query,
      })

      eq(200, response.status)
      eq(query, vim.fn.json_decode(response.body).args)
    end)

    it("downloads files to opts.output synchronously", function()
      local file = base_url .. "/download"
      local loc = vim.fn.tempname()
      local res = curl.get(file, { output = loc })

      eq({ '"fixture download"' }, vim.fn.readfile(loc))
      eq(200, res.status, "should return 200")
      eq(0, res.exit, "should have exit code of 0")
      vim.fn.delete(loc)
    end)

    it("downloads files to to opts.output asynchronous", function()
      local res = nil
      local succ = nil
      local done = false
      local file = base_url .. "/forbidden"
      local loc = vim.fn.tempname()

      curl.get(file, {
        output = loc,
        callback = function(out)
          done = true
          succ = out.status == 200
          res = out
        end,
      })

      vim.wait(60000, function()
        return done
      end)

      eq(403, res.status, "It should return 403")
      assert(not succ, "It should fail")

      vim.fn.delete(loc)
    end)

    it("sends with basic-auth as string", function()
      local url = base_url .. "/basic-auth"
      local auth, res

      auth = "postman:password"
      res = curl.get(url, { auth = auth })
      assert(incl("authenticated.*true", res.body))
      eq(200, res.status)

      auth = "tami5:123456"
      res = curl.get(url, { auth = auth })
      assert(not incl("authenticated.*true", res.body), "it should fail")
      eq(401, res.status)
    end)

    it("accepts the documented two-element auth list", function()
      local response = curl.get(base_url .. "/basic-auth", { auth = { "postman", "password" } })
      eq(200, response.status)
    end)

    it("keeps auth punctuation literal and a positional request URL", function()
      local url = base_url .. "/get"
      local argv = curl.request(url, { auth = { "user", "a+b c" }, dry_run = true })
      eq(url, argv[#argv])
      eq("user:a+b c", argv[vim.fn.index(argv, "-u") + 2])
    end)

    it("sends with basic-auth as table", function()
      local url = base_url .. "/basic-auth"
      local res = curl.get(url, { auth = { postman = "password" } })
      assert(incl("authenticated.*true", res.body))
      eq(200, res.status)
    end)
  end)

  it("keeps URL and data fields out of curl option and file syntax", function()
    local args = curl.post("--help", { data = { ["@input"] = "value" }, dry_run = true })
    eq("--", args[#args - 1])
    eq("--help", args[#args])
    eq("@input=value", args[vim.fn.index(args, "--data-raw") + 2])
  end)

  it("rejects injected header lines and header file references", function()
    for _, opts in ipairs {
      { headers = { ["@file"] = "name" } },
      { headers = { ["X-Test"] = "one\r\nTwo: injected" } },
      { accept = "text/plain\nTwo: injected" },
      { headers = { X = "bad\0value" } },
    } do
      opts.dry_run = true
      assert.has_error(function()
        curl.get(base_url, opts)
      end)
    end
  end)

  describe("header names", function()
    local function received(response)
      eq(200, response.status)
      local fields = {}
      for _, pair in ipairs(vim.json.decode(response.body)) do
        assert(not fields[pair[1]], "duplicate field " .. pair[1])
        fields[pair[1]] = pair[2]
      end
      return fields
    end

    it("preserves literal names and values alongside legacy fields", function()
      local punctuation = [[--flag @file "quoted" a+b, c:d; x=1 & 20% \]]
      local fields = received(curl.get(base_url .. "/headers", {
        headers = { content_type = "text/plain", x_legacy = 12 },
        literal_headers = {
          X_TEST = "underscore",
          ["X-TEST"] = "hyphen",
          ["x_MiXeD-Case"] = punctuation,
          ["X-Empty"] = "",
          ["X-Number"] = 0,
        },
        accept = "application/json",
      }))
      eq("underscore", fields.X_TEST)
      eq("hyphen", fields["X-TEST"])
      eq(punctuation, fields["x_MiXeD-Case"])
      eq("", fields["X-Empty"])
      eq("0", fields["X-Number"])
      eq("12", fields["X-Legacy"])
      eq("text/plain", fields["Content-Type"])
      eq("application/json", fields.Accept)
    end)

    it("keeps legacy default suppression and follows same-host redirects asynchronously", function()
      local response
      local job = curl.get(base_url .. "/redirect", {
        headers = { accept = "" },
        literal_headers = { ["cOntent-Type"] = "text/plain", X_TEST = "one", ["X-TEST"] = "two" },
        callback = function(result)
          response = result
        end,
      })
      job:wait(5000)
      local fields = received(response)
      eq(nil, fields.Accept)
      eq("text/plain", fields["cOntent-Type"])
      eq("one", fields.X_TEST)
      eq("two", fields["X-TEST"])
      eq(0, vim.fn.filereadable(job.args[3]))
    end)

    it("can stop at the first redirect without forwarding custom headers", function()
      local response = curl.get(base_url .. "/redirect", { redirect = false, literal_headers = { X_TEST = "one" } })
      eq(302, response.status)
      assert(vim.list_contains(response.headers, "Location: /headers"))
      eq("", response.body)
      eq(200, curl.get(base_url .. "/redirect", { redirect = true }).status)
    end)

    it("honors the redirect opt-out for callbacks even with an earlier location flag", function()
      local response
      local job = curl.get(base_url .. "/redirect", {
        redirect = false,
        raw = { "--location" },
        callback = function(result)
          response = result
        end,
      })
      job:wait(5000)
      eq(302, response.status)
      eq(0, vim.fn.filereadable(job.args[3]))
      eq(false, (pcall(curl.get, base_url, { redirect = "false", dry_run = true })))
    end)

    it("rejects ambiguous names before starting curl", function()
      for _, opts in ipairs {
        { headers = { X_TEST = "one", ["X-TEST"] = "two" } },
        { headers = { x_test = "one" }, literal_headers = { ["X-TEST"] = "two" } },
        { literal_headers = { Test = 1, test = 2 } },
        { accept = "text/plain", literal_headers = { ACCEPT = "text/html" } },
      } do
        opts.dry_run = true
        local ok, err = pcall(curl.get, base_url, opts)
        eq(false, ok)
        assert.matches("Duplicate HTTP header", err)
      end
    end)

    it("validates literal fields before constructing arguments", function()
      for _, field in ipairs {
        { ["@file"] = "name" },
        { [""] = "name" },
        { ["two words"] = "name" },
        { ["key:"] = "name" },
        { ["bad\0name"] = "value" },
        { ["bad\nname"] = "value" },
        { key = "one\rtwo" },
        { key = "one\ntwo" },
        { key = "one\0two" },
      } do
        assert.has_error(function()
          curl.get(base_url, { literal_headers = field, dry_run = true })
        end)
      end
    end)

    it("removes the temporary dump after cancellation", function()
      local failure, response
      local job = curl.get(base_url .. "/slow", {
        literal_headers = { X_TEST = 1 },
        callback = function(result)
          response = result
        end,
        on_error = function(err)
          failure = err
        end,
      })
      assert(job:cancel())
      job:wait(5000)
      eq(nil, response)
      assert(failure)
      eq(0, vim.fn.filereadable(job.args[3]))
    end)
  end)

  it("pins the original header dump until the asynchronous request finishes", function()
    local dump, sentinel = vim.fn.tempname(), vim.fn.tempname()
    vim.fn.writefile({ "keep" }, sentinel)
    local args = { "-D", dump }
    local response
    local job = curl.get(base_url .. "/get", {
      dump = args,
      callback = function(result)
        response = result
      end,
    })
    args[2] = sentinel
    job:wait(2500)
    local kept, cleaned = vim.fn.filereadable(sentinel), vim.fn.filereadable(dump)
    vim.fn.delete(sentinel)
    vim.fn.delete(dump)
    eq(1, kept)
    eq(0, cleaned)
    eq(200, response.status)
  end)

  it("keeps private URLs out of thrown transport errors", function()
    local ok, err = pcall(curl.get, base_url .. "/slow?token=private-fixture", { timeout = 100 })
    eq(false, ok)
    assert.matches("exit_code=28", err)
    eq(nil, err:find "private")
  end)

  describe("timeouts and cleanup", function()
    it("enforces a synchronous deadline and cleans the header file", function()
      local dump = vim.fn.tempname()
      local response_error
      curl.get(base_url .. "/slow", {
        timeout = 100,
        dump = { "-D", dump },
        on_error = function(err)
          response_error = err
        end,
      })
      assert(response_error)
      eq(28, response_error.exit)
      eq(0, vim.fn.filereadable(dump))
    end)

    it("enforces an asynchronous deadline and cleans the header file", function()
      local response_error, response
      local job = curl.get(base_url .. "/slow", {
        timeout = 100,
        callback = function(result)
          response = result
        end,
        on_error = function(err)
          response_error = err
        end,
      })
      job:wait(2500)
      eq(nil, response)
      assert(response_error)
      eq(28, response_error.exit)
      eq(0, vim.fn.filereadable(job.args[3]))
    end)

    it("encodes query keys and appends before a fragment", function()
      local res = curl.get(base_url .. "/get?old=1#fragment", { query = { ["two words"] = "a+b" } })
      eq({ old = "1", ["two words"] = "a+b" }, vim.json.decode(res.body).args)
    end)
  end)

  describe("POST", function() --------------------------------------------------
    it("sends raw string", function()
      local res = curl.post(base_url .. "/post", {
        body = "John Doe",
      })
      assert(incl("John", res.body))
      eq(200, res.status)
    end)

    it("sends lua table", function()
      local res = curl.post(base_url .. "/posts", {
        body = {
          title = "Hello World",
          body = "...",
        },
      })
      eq(201, res.status)
    end)

    it("sends file", function()
      local res = curl.post(base_url .. "/post", {
        body = "./README.md",
      }).body

      assert(incl("plenary.test_harness", res))
    end)

    it("uploads an anchored Path from its original directory", function()
      local uv = vim.uv
      local cwd, root = uv.cwd(), vim.fn.tempname()
      local name = "data [1] $HOME.txt"
      vim.fn.mkdir(root .. "/other", "p")
      vim.fn.writefile({ "original" }, root .. "/" .. name, "b")
      vim.fn.writefile({ "wrong" }, root .. "/other/" .. name, "b")
      local ok, response = pcall(function()
        assert(uv.chdir(root))
        local file = require("plenary.path"):new(name)
        assert(file:is_file())
        assert(uv.chdir "other")
        return curl.post(base_url .. "/post", { in_file = file })
      end)
      assert(uv.chdir(cwd))
      vim.fn.delete(root, "rf")
      assert(ok, response)
      eq("original", vim.json.decode(response.body).data)
    end)

    it("sends and receives JSON body.", function()
      local json = { title = "New", name = "YORK" }
      local res = curl.post(base_url .. "/post", {
        body = vim.fn.json_encode(json),
        headers = {
          content_type = "application/json",
        },
      }).body
      eq(json, vim.fn.json_decode(res).json)
    end)

    it("should not include the body twice", function()
      local json = { title = "New", name = "YORK" }
      local body = vim.fn.json_encode(json)
      local res = curl.post(base_url .. "/post", {
        body = body,
        headers = {
          content_type = "application/json",
        },
        dry_run = true,
      })
      local joined_response = table.concat(res, " ")
      local first_index = joined_response:find(body)

      eq(nil, joined_response:find(body, first_index + 1))
    end)
  end)
  describe("PUT", function() --------------------------------------------------
    it("sends changes and get be back the new version.", function()
      local cha = { title = "New Title" }
      local res = curl.put(base_url .. "/posts/8", {
        body = cha,
      })
      eq(cha.title, vim.fn.json_decode(res.body).title)
      eq(200, res.status)
    end)
  end)

  describe("PATCH", function() ------------------------------------------------
    it("sends changes and get be back the new version.", function()
      local cha = { title = "New Title" }
      local res = curl.patch(base_url .. "/posts/8", {
        body = cha,
      })
      eq(cha.title, vim.fn.json_decode(res.body).title)
      eq(200, res.status)
    end)
  end)

  describe("DELETE", function() ------------------------------------------------
    it("sends delete request", function()
      local res = curl.delete(base_url .. "/posts/8")
      eq(200, res.status)
    end)
  end)

  describe("DEBUG", function() --------------------------------------------------
    it("dry_run return the curl command to be ran.", function()
      local res = curl.delete(base_url .. "/posts/8", { dry_run = true })
      assert(type(res) == "table")
    end)
  end)

  describe("Issue #601", function() --------------------------------------------
    it("should not use URL from previous call", function()
      local url = "https://example.com"
      local opts = { dry_run = true, dump = "" } -- dump would be random each time
      local first = curl.get(url, opts)
      eq(table.remove(first, #first), url, "expected url last")

      local success, second = pcall(curl.get, opts)
      -- Rejecting a missing URL is also acceptable.
      if success then
        eq(first, second, "should be same, but without url")
      end
    end)
  end)
  if server and server > 0 then
    vim.fn.jobstop(server)
  end
end)
