local a = require "plenary.async"
local legacy = require "plenary.async_lib"
local pack = require("plenary.tbl").pack
local eq = assert.are.same

describe("channel delivery", function()
  it("reserves a oneshot receiver before the sender arrives", function()
    local send, receive = a.control.channel.oneshot()
    local result
    receive(function(...)
      result = pack(...)
    end)
    eq(false, pcall(receive, function() end))
    send(nil, false, nil)
    eq(pack(nil, false, nil), result)
    eq(false, pcall(receive, function() end))
  end)

  it("preserves empty tuples and trailing nils in both APIs", function()
    local send, receive = a.control.channel.oneshot()
    send()
    eq(
      0,
      select(
        "#",
        receive(function(...)
          return ...
        end)
      )
    )
    local tx, rx = a.control.channel.mpsc()
    tx.send("x", nil)
    eq(pack("x", nil), pack(rx.recv()))
    local sender, receiver = legacy.util.channel.mpsc()
    sender.send "first"
    sender.send("last", nil)
    eq(pack("last", nil), pack(legacy.util.block_on(receiver.last())))
  end)

  it("keeps a waiter registered during notification for the next round", function()
    local cond = a.control.Condvar.new()
    local count = 0
    a.run(function()
      cond:wait()
      count = count + 1
      cond:wait()
      count = count + 1
    end)
    cond:notify_all()
    eq(1, count)
    cond:notify_all()
    eq(2, count)
  end)

  it("only resumes a coroutine once for a repeating subscription", function()
    local callback
    local subscribe = a.wrap(function(cb)
      callback = cb
    end, 1, true)
    local seen = {}
    a.run(function()
      table.insert(seen, subscribe())
    end)
    callback "first"
    callback "second"
    eq({ "first" }, seen)
    subscribe(function(v)
      table.insert(seen, v)
    end)
    callback "third"
    callback "fourth"
    eq({ "first", "third", "fourth" }, seen)
  end)

  it("marks listen and UDP subscriptions as repeating in both APIs", function()
    -- Build fresh wrappers with a fake event source, without opening sockets.
    for _, api in ipairs { a, legacy } do
      local wrapped = require "plenary.async._uv"(function(fn, argc, repeating)
        return { fn = fn, count = argc, repeating = repeating }
      end)
      eq(true, wrapped.listen.repeating)
      eq(true, wrapped.udp_recv_start.repeating)
      local listener
      local subscribe = api.wrap(function(cb)
        listener = cb
      end, 1, true)
      local hits = 0
      local function run()
        if api == legacy then
          legacy.await(subscribe())
        else
          subscribe()
        end
        hits = hits + 1
      end
      if api == legacy then
        legacy.scope(run)
      else
        a.run(run)
      end
      listener()
      listener()
      eq(1, hits)
    end
  end)
end)
