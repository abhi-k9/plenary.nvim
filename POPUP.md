# Floating popups

`require("plenary.popup")` opens Neovim floats using a subset of Vim's popup
options. No setup is required. Run the examples from a Neovim session with
Plenary on the runtime path.

## Let the user select a line

```lua
local popup = require("plenary.popup")
local win, view = popup.create({ "Build", "Test", "Format" }, {
  minwidth = 20,
  cursorline = true,
  border = true,
  title = "Action",
  callback = function(_, text)
    vim.notify("Selected " .. text)
  end,
})

-- Move the existing window and its border together.
popup.move(win, { line = 4, col = 8 })
view.border:change_title("Choose an action")
```

Move with `j` and `k`, then press Enter. The callback receives the content
window ID and the selected **displayed line**, including any padding. Plenary
closes the window after the callback. Closing it directly with `:close` or
`vim.api.nvim_win_close(win, true)` dismisses it without selecting a line.

## Show a temporary message

```lua
local popup = require("plenary.popup")
popup.create("Saved", {
  line = "cursor+1",
  col = "cursor+2",
  enter = false,
  moved = "any",
  time = 2000,
  borderchars = { "-", "+" },
})
```

This leaves focus in the source buffer. The message closes when the source
cursor moves or after two seconds, whichever happens first.

## Inputs and return values

`popup.create(what, options)` accepts a string, a list of lines, or an existing
buffer number. Text is copied into a scratch buffer that is wiped on close.
Passing a buffer preserves its contents and existing buffer settings. Set
`width` or `minwidth` when displaying a buffer since Plenary only measures
the width of supplied text.

The first return value is the content window ID. The second is a table with
`win_id` and an optional `border` object. A border occupies its own float.
Clipped edges reappear when the popup moves back into view.

When a callback is present, the popup temporarily maps Enter in the content
buffer. Closing the last popup using that mapping restores the original
buffer-local mapping. A replacement installed by another plugin is preserved.

## Options

| Option | Behavior |
| --- | --- |
| `line`, `col` | Screen coordinates start at 1. Zero or an omitted coordinate centers that axis. Use cursor offsets for both axes in a cursor-relative popup. |
| `pos`, `posinvert` | Anchor at `topleft`, `topright`, `botleft` or `botright`. Set `posinvert = false` to disable vertical flipping on creation. |
| `width`, `minwidth`, `maxwidth`, `minheight`, `maxheight` | Limit the content area. Text width uses display cells. Initial height comes from the lines. |
| `padding` | For supplied text, give top, right, bottom and left amounts. An empty list adds one space or row on every side. |
| `border` | Use `true` or `{}` for all sides, `false` for none, or four flags in top, right, bottom, left order. |
| `borderchars` | Supply one glyph for all parts, two for sides and corners, or eight for four sides followed by corners clockwise from the top left. |
| `title`, `titlehighlight` | Give a string for a top-centered title or a list of `{ text = "Title", pos = "NW" }` entries. Positions are NW, N, NE, SW, S and SE. The first title on each edge wins. |
| `highlight`, `borderhighlight` | Highlight group names for the content and border. |
| `enter`, `focusable`, `border_focusable` | Plenary enters the popup by default. Focusability controls whether the window participates in normal window navigation. |
| `cursorline`, `wrap`, `noautocmd` | Set local display options. Window creation and wrap changes suppress autocommands by default. |
| `time`, `moved` | Close after a duration in milliseconds or on source cursor movement with `moved = "any"`. |
| `zindex` | Float stacking priority from 1 to 32000, default 50. |
| `callback`, `finalize_callback` | Select with `callback(win_id, text)`. Complete initial setup with `finalize_callback(win_id, bufnr)`. |

`popup.move(win, options)` takes position and size options. It retains omitted
dimensions and centers omitted coordinates. Supply both coordinates when
resizing a popup that should stay in a specific location.

Hidden popups, mouse dragging, resizing handles, scrollbars, text properties,
filters and movement rules other than `"any"` are unsupported. For working
examples and edge cases, see the [popup specs](tests/plenary/popup_spec.lua).
