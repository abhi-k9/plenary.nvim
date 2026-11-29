local curl = require "plenary.curl"
local eq = assert.are.same
local incl = function(p, s)
  return (nil ~= string.find(s, p))
end

describe("CURL Wrapper:", function()
  local base_url, server
  before_each(function()
    if base_url then
      return
    end
    local python = vim.fn.executable "python3" == 1 and "python3" or "python"
    server = vim.fn.jobstart({ python, "tests/fixtures/http_echo.py" }, {
      on_stdout = function(_, lines)
        local port = tonumber(lines[1])
        if port then
          base_url = "http://127.0.0.1:" .. port
        end
      end,
    })
    assert(server > 0 and vim.wait(5000, function()
      return base_url ~= nil
    end), "could not start loopback HTTP fixture")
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

    it("sends with basic-auth as table", function()
      local url = base_url .. "/basic-auth"
      local res = curl.get(url, { auth = { postman = "password" } })
      assert(incl("authenticated.*true", res.body))
      eq(200, res.status)
    end)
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

    it("sends and recives json body.", function()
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
      if success then
        eq(first, second, "should be same, but without url")
      else
        -- Failure is also acceptable
      end
    end)
  end)
  if server and server > 0 then
    vim.fn.jobstop(server)
  end
end)
