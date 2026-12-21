# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This is a personal Neovim configuration built on [LazyVim](https://lazyvim.github.io/). Plugin management is handled by [lazy.nvim](https://github.com/folke/lazy.nvim). The entry point is `init.lua`, which bootstraps lazy.nvim and delegates to `lua/config/lazy.lua`.

## Formatting

Lua code is formatted with [StyLua](https://github.com/JohnnyMorganz/StyLua):

```
stylua .
```

Config: 2-space indentation, 120-column width (see `stylua.toml`).

## Architecture

```
lua/
  config/         # Core LazyVim lifecycle files (auto-loaded by LazyVim)
    lazy.lua      # Plugin manager bootstrap + spec wiring
    options.lua   # vim.opt settings (loaded before lazy)
    keymaps.lua   # Key mappings (loaded on VeryLazy)
    autocmds.lua  # Autocommands (loaded on VeryLazy)
  plugins/        # Custom plugin specs (each file returns a lazy.nvim spec table)
```

**Adding a plugin**: create a new file in `lua/plugins/` that returns a lazy.nvim spec table. LazyVim auto-imports everything under `lua/plugins/`.

**`floaterminal.lua`** is a lazy spec that uses `plenary.nvim` as a dummy dependency and its `init` callback to set up a floating terminal at startup. It is not a plugin in the traditional sense. Half of it lives outside this repo: inside Rex, the toggle key is a Rex binding (`ctrl+\` → action `floaterminal_toggle` in `~/.config/rex/init.lua`) that catches the key before Neovim sees it and opens a floating Rex layer covering 80% of the focused pane, labelled `floaterminal:<owner block id>`. Inside Rex, `floaterminal.lua` itself only emits OSC 7 on `VimEnter`/`DirChanged` (so the float starts in Neovim's cwd) and closes the float on `VimLeavePre`. Outside Rex, its `<C-\>` mapping toggles a native Neovim float.

**`example.lua`** is a boilerplate reference/template file from LazyVim that is never loaded — it short-circuits with `if true then return {} end`.

## Custom Plugins

| Plugin | Purpose | Key bindings |
|--------|---------|--------------|
| `compile-mode.nvim` | Build/compile buffer | `<leader>rc` compile, `<leader>rr` recompile, `<leader>rn`/`<leader>rN` next/prev error; default command: `make -k -j$(gnproc) SOC=` |
| `claudecode.nvim` | Claude Code integration (vertical diff layout, opened in a new tab; runs in a Rex pane when inside Rex, else snacks) | `<leader>ac` toggle (normal) / send selection (visual), `<leader>af` focus, `<leader>ar` resume, `<leader>aC` continue, `<leader>am` model select, `<leader>ab` add buffer, `<leader>as` add file (oil/neo-tree/etc), `<leader>aa` accept diff, `<leader>ad` deny diff |
| `oil.nvim` | File explorer (default) | `-` open parent dir; `<M-h>` split select; shows hidden files; deletes go to trash; `<C-h/j/k/l>` disabled to avoid split conflicts |
| `oil-git.nvim` | Git status decorations in oil | automatic |
| `flash.nvim` | Motion jumps | `zk` jump, `Zk` treesitter jump; `r` remote (operator), `R` treesitter search (operator/visual), `<c-s>` toggle (cmdline) |
| `onedarkpro.nvim` | Colorscheme | `onedark_dark` with transparency; `highlights` sets opaque, brighter `DiffAdd`/`DiffDelete`/`DiffChange`/`DiffText` so diffs (`nvim -d`, zdiff, claudecode.nvim) show through the transparency |
| `zdiff.nvim` | Multi-buffer git diff viewer | `<leader>zd` prompts for a branch to diff against (blank = uncommitted changes). In the zdiff buffer: `<CR>` open source location, `<Tab>` expand/collapse file, `R` refresh, `q` close, `m` flip between uncommitted changes and the last `<leader>zd` branch (`main` if none). No `setup()` (the plugin has no options); mappings are set by a `FileType zdiff` autocmd. Diff colours come from `colourschemes.lua` |
| floaterminal | Toggling floating terminal (floating Rex layer over the pane inside Rex, native Neovim float otherwise) | `<C-\>` opens/restores it from Neovim and minimizes it from inside the shell; the shell persists across toggles |
| `remark.nvim` | Collect review comments, export to the clipboard (for Claude) or a forge. `:RemarkExport review` routes by git remote (`lua/config/remark_review.lua`): `~/frc` → GitHub always; ssh port 29418 → Gerrit (`remark_gerrit.lua`, publishes over ssh after a confirm, no drafts); host containing `gitlab` → GitLab (`remark_gitlab.lua`, draft notes via `glab`, then opens the MR); else github → built-in GitHub exporter (pending review, opens the PR). Gerrit/GitLab check for drift (HEAD vs patch set/MR head, dirty or unsaved commented files) first | `<leader>Rc` comment (n/x), `<leader>Rf` file comment, `<leader>Rl` list, `<leader>Re` edit, `<leader>Rx` delete, `<leader>Rv` view, `<leader>Rd` copy for Claude, `<leader>Rp` post to the forge |

## Key Options

- Autoformat disabled globally (`vim.g.autoformat = false`)
- Indentation: 4 spaces (`tabstop`, `softtabstop`, `shiftwidth = 4`), `expandtab = true`
- Auto-indent disabled (`cindent`, `autoindent`, `smartindent` all off)
- Persistent undo (`undofile = true`)
- Terminal `<Esc>` exits to normal mode (both in `options.lua` and `floaterminal.lua` via `<esc><esc>`)
- `<leader>ut` toggles typewriter/cursor-lock mode (`scrolloff` between 989 and 999)
- Plugin updates are checked automatically but silently
- Clipboard: over SSH, yanks use OSC 52. On segzed (when `/tmp/rex-zaeem-mbp.sock` exists), `lua/config/rex_clipboard.lua` also pushes yanks to the MacBook's clipboard via `rex -S zaeem-mbp run` in 48 KB base64 chunks (Rex caps requests at 64 KiB), through an empty `clipboard-sync` Rex session on the Mac