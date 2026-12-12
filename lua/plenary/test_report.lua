local M = {}

-- Spec names and traces can contain XML markup or terminal controls. Escape
-- markup and discard control bytes that XML 1.0 cannot represent. writefile
-- converts embedded line feeds to NUL, so encode whitespace as XML references.
local function xml(value)
  return (
    value:gsub("[%z\1-\8\11\12\14-\31]", ""):gsub("[&<>\"'\n\r\t]", {
      ["\n"] = "&#10;",
      ["\r"] = "&#13;",
      ["\t"] = "&#9;",
      ["&"] = "&amp;",
      ["<"] = "&lt;",
      [">"] = "&gt;",
      ['"'] = "&quot;",
      ["'"] = "&apos;",
    })
  )
end

local groups = {
  { "pass" },
  { "fail", "failure" },
  { "errs", "error" },
  { "pending", "skipped" },
}

local function attributes(counts)
  return string.format(
    'tests="%d" failures="%d" errors="%d" skipped="%d"',
    counts.pass + counts.fail + counts.errs + counts.pending,
    counts.fail,
    counts.errs,
    counts.pending
  )
end

function M.write(path, suites)
  local lines = { '<?xml version="1.0" encoding="UTF-8"?>', "" }
  local total = { pass = 0, fail = 0, errs = 0, pending = 0 }
  for _, suite in ipairs(suites) do
    local counts = {}
    for _, group in ipairs(groups) do
      local key = group[1]
      counts[key] = #(suite.results[key] or {})
      total[key] = total[key] + counts[key]
    end
    table.insert(lines, string.format('  <testsuite name="%s" %s>', xml(suite.file), attributes(counts)))
    for _, group in ipairs(groups) do
      for _, case in ipairs(suite.results[group[1]] or {}) do
        local opening = string.format(
          '    <testcase classname="%s" name="%s"',
          xml(suite.file),
          xml(table.concat(case.descriptions, " "))
        )
        local tag = group[2]
        if not tag then
          table.insert(lines, opening .. "/>")
        else
          table.insert(lines, opening .. ">")
          table.insert(lines, string.format("      <%s>%s</%s>", tag, xml(case.msg or ""), tag))
          table.insert(lines, "    </testcase>")
        end
      end
    end
    table.insert(lines, "  </testsuite>")
  end
  lines[2] = "<testsuites " .. attributes(total) .. ">"
  table.insert(lines, "</testsuites>")
  if vim.fn.writefile(lines, path) ~= 0 then
    error("Could not write JUnit report to " .. path)
  end
end

return M
