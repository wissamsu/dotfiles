--just
local rocks = vim.uv.os_homedir() .. "/.luarocks/share/lua/5.1/"
package.path = package.path .. ";" .. rocks .. "?.lua;" .. rocks .. "?/init.lua"
local kotlin_prefetch_cache = {}
local sql_ft = { sql = true, mysql = true, plsql = true }
local sql_source_priority = { dadbod = 1, lsp = 2, path = 3, buffer = 4, snippets = 5 }
return {
  -- lazy.nvim
  {
    "wissamsu/sqlleet",
    lazy = true,
    cmd = {
      "SQLLeet",
      "SQLLeetList",
      "SQLLeetRandom",
      "SQLLeetNext",
      "SQLLeetSync",
      "SQLLeetRun",
      "SQLLeetSubmit",
    },
    keys = {
      { "<leader>sq", function() require("sqlleet").list() end,   desc = "SQLLeet: problem list" },
      { "<leader>sQ", function() require("sqlleet").random() end, desc = "SQLLeet: random problem" },
    },
    config = function()
      require("sqlleet").setup()
    end,
  },
  {
    "linrongbin16/gitlinker.nvim",
    cmd = "GitLink",
    opts = {},
    keys = {
      { "<leader>gl", "<cmd>GitLink!<cr>", mode = { "n", "v" }, desc = "Open git link in browser" },
    },
  },
  {
    "pwntester/octo.nvim",
    cmd = "Octo",
    opts = {
      picker = "telescope",
      enable_builtin = true,
    },
    keys = {
      {
        "<leader>oi",
        "<CMD>Octo issue list<CR>",
        desc = "List GitHub Issues",
      },
      {
        "<leader>op",
        "<CMD>Octo pr list<CR>",
        desc = "List GitHub PullRequests",
      },
      {
        "<leader>od",
        "<CMD>Octo discussion list<CR>",
        desc = "List GitHub Discussions",
      },
      {
        "<leader>on",
        "<CMD>Octo notification list<CR>",
        desc = "List GitHub Notifications",
      },
      {
        "<leader>os",
        function()
          require("octo.utils").create_base_search_command { include_current_repo = true }
        end,
        desc = "Search GitHub",
      },
    },
    dependencies = {
      "nvim-lua/plenary.nvim",
      "nvim-telescope/telescope.nvim",
      -- OR "ibhagwan/fzf-lua",
      -- OR "folke/snacks.nvim",
      "nvim-tree/nvim-web-devicons", -- optional if file_panel.icons is a function
    },
  },
  {
    "nvim-mini/mini.nvim",
    keys = {
      {
        "<C-n>",
        function()
          local MiniFiles = require("mini.files")
          -- Toggle: close if open, otherwise open fresh at the current file
          if not MiniFiles.close() then
            local buf_name = vim.api.nvim_buf_get_name(0)
            local path = vim.uv.fs_stat(buf_name) and buf_name or vim.uv.cwd()
            MiniFiles.open(path, false) -- false = don't restore the previous (possibly stale) state
            pcall(MiniFiles.reveal_cwd)
          end
        end,
        desc = "Toggle file explorer",
      },
    },
    config = function()
      local set_hl = function()
        vim.api.nvim_set_hl(0, "MiniIndentscopeSymbol", { fg = "#ffcc66" })
        vim.api.nvim_set_hl(0, "MiniDiffSignAdd", { fg = "#a6e3a1" })
        vim.api.nvim_set_hl(0, "MiniDiffSignChange", { fg = "#f9e2af" })
        vim.api.nvim_set_hl(0, "MiniDiffSignDelete", { fg = "#f38ba8" })

        -- mini.files uses the editor's own background and text color
        local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
        vim.api.nvim_set_hl(0, "MiniFilesNormal", { fg = normal.fg, bg = normal.bg })
        vim.api.nvim_set_hl(0, "MiniFilesTitle", { fg = normal.fg, bg = normal.bg })
        vim.api.nvim_set_hl(0, "MiniFilesTitleFocused", { fg = normal.fg, bg = normal.bg, bold = true })

        -- borders keep their colors, with the editor background behind them
        vim.api.nvim_set_hl(0, "MiniFilesBorder", { fg = "#89b4fa", bg = normal.bg })
        vim.api.nvim_set_hl(0, "MiniFilesBorderFocused", { fg = "#ffcc66", bg = normal.bg })

        -- Java/Kotlin kind icon colors
        vim.api.nvim_set_hl(0, "JavaKindClass", { fg = "#4fc1e9" })
        vim.api.nvim_set_hl(0, "JavaKindInterface", { fg = "#62b543" })
        vim.api.nvim_set_hl(0, "JavaKindRecord", { fg = "#f0d63c" })
        vim.api.nvim_set_hl(0, "JavaKindEnum", { fg = "#ef6f5a" })
        vim.api.nvim_set_hl(0, "JavaKindAnnotation", { fg = "#b07ad9" })
        vim.api.nvim_set_hl(0, "JavaKindException", { fg = "#f0b429" })
      end
      set_hl()
      local map = require('mini.map')
      map.setup({
        integrations = {
          map.gen_integration.builtin_search(),
          map.gen_integration.diagnostic(),
          map.gen_integration.gitsigns(),
        },
        symbols = { encode = map.gen_encode_symbols.dot('4x2') },
        window = {
          focusable = true,
          width = 25,
          show_integration_count = false,
        },
      })
      -- no vim.schedule(MiniMap.open) anymore

      -- <C-w>l: from the rightmost window, open the minimap and jump into it
      vim.keymap.set('n', '<C-w>l', function()
        if vim.fn.winnr('l') == vim.fn.winnr() then
          MiniMap.open()
          vim.schedule(MiniMap.toggle_focus)
        else
          vim.cmd('wincmd l')
        end
      end, { desc = 'Window right (or open minimap)' })

      -- Close the minimap as soon as focus leaves it
      vim.api.nvim_create_autocmd('WinLeave', {
        callback = function()
          if vim.bo.filetype == 'minimap' then
            vim.schedule(MiniMap.close)
          end
        end,
      })

      -- <C-w>h inside the minimap: go back to your code (the map closes itself)
      vim.api.nvim_create_autocmd('FileType', {
        pattern = 'minimap',
        callback = function(args)
          vim.keymap.set('n', '<C-w>h', '<cmd>wincmd p<cr>', { buffer = args.buf, desc = 'Back to code' })
        end,
      })
      require("mini.indentscope").setup({
        symbol = "│",
        draw = {
          delay = 20,
          animation = require("mini.indentscope").gen_animation.none(),
        },
      })
      require("mini.diff").setup({
        view = {
          style = "sign",
          signs = { add = "+", change = "~", delete = "-" },
        },
      })
      -- Java/Kotlin kind icons (class, interface, record, enum, annotation, exception)
      local kind_icons = {
        class      = { glyph = "\u{f1b2}", hl = "JavaKindClass" },
        interface  = { glyph = "\u{f12e}", hl = "JavaKindInterface" },
        record     = { glyph = "\u{f192}", hl = "JavaKindRecord" },
        enum       = { glyph = "\u{f009}", hl = "JavaKindEnum" },
        annotation = { glyph = "\u{f1fa}", hl = "JavaKindAnnotation" },
        exception  = { glyph = "\u{f0e7}", hl = "JavaKindException" },
      }

      local kind_cache = {}
      local kws = { "class", "interface", "enum", "record" }
      local kt_rules = {
        { "annotation", "annotation%s+class" },
        { "enum",       "enum%s+class" },
        { "record",     "data%s+class" },
        { "record",     "value%s+class" },
        { "interface",  "interface" },
        { "class",      "class" },
        { "class",      "object" },
      }

      local kotlin_kind = function(line)
        for _, r in ipairs(kt_rules) do
          if line:find("^%s*[%w%s]-%f[%w]" .. r[2] .. "%s+%u") then return r[1] end
        end
      end

      local get_kind = function(path)
        if kind_cache[path] ~= nil then return kind_cache[path] or nil end
        local result = false
        local fname = vim.fs.basename(path)
        local is_kt = fname:match("%.kt$") ~= nil
        local f = io.open(path, "r")
        if f then
          for _ = 1, 120 do
            local line = f:read("*l")
            if not line then break end

            local k
            if is_kt then
              k = kotlin_kind(line)
            elseif line:find("^%s*[%w%s]-@interface%s+%u") then
              k = "annotation"
            else
              for _, kw in ipairs(kws) do
                if line:find("^%s*[%w%s]-%f[%w]" .. kw .. "%s+%u") then
                  k = kw
                  break
                end
              end
            end

            if k then
              if k == "class" and (
                    fname:match("Exception%.%a+$") or fname:match("Error%.%a+$")
                    or line:find("extends%s+[%w_%.]*Exception")
                    or line:find("extends%s+[%w_%.]*Error")
                    or line:find("extends%s+[%w_%.]*Throwable")
                    or (is_kt and (
                      line:find("%)%s*:%s*[%w_%.]*Exception")
                      or line:find("%)%s*:%s*[%w_%.]*Error")
                      or line:find("%)%s*:%s*[%w_%.]*Throwable")
                      or line:find("class%s+[%w_]+%s*:%s*[%w_%.]*Exception")
                      or line:find("class%s+[%w_]+%s*:%s*[%w_%.]*Error")
                      or line:find("class%s+[%w_]+%s*:%s*[%w_%.]*Throwable")
                    ))
                  ) then
                k = "exception"
              end
              result = k
              break
            end
          end
          f:close()
        end
        kind_cache[path] = result
        return result or nil
      end

      -- Clear the cached kind when a file is saved so the icon updates
      vim.api.nvim_create_autocmd("BufWritePost", {
        pattern = { "*.java", "*.kt" },
        callback = function(a) kind_cache[vim.fn.fnamemodify(a.file, ":p")] = nil end,
      })
      require("mini.files").setup({
        options = {
          use_as_default_explorer = true,
        },
        windows = {
          preview = false,
          width_focus = 30,
          width_preview = 40,
        },
        mappings = {
          go_in_plus = "<CR>",
        },
        content = {
          prefix = function(fs_entry)
            if fs_entry.fs_type == "file" and (fs_entry.name:match("%.java$") or fs_entry.name:match("%.kt$")) then
              local ki = kind_icons[get_kind(fs_entry.path) or ""]
              if ki then return ki.glyph .. " ", ki.hl end
            end
            return require("mini.files").default_prefix(fs_entry)
          end,
        },
      })
      -- Diagnostics at the end of each line (files and folders, rolled up)
      local sev = vim.diagnostic.severity
      local diag_icons = {
        [sev.ERROR] = { "\u{f057}", "DiagnosticError" },
        [sev.WARN]  = { "\u{f071}", "DiagnosticWarn" },
        [sev.INFO]  = { "\u{f05a}", "DiagnosticInfo" },
        [sev.HINT]  = { "\u{f0eb}", "DiagnosticHint" },
      }
      local diag_ns = vim.api.nvim_create_namespace("mini_files_diagnostics")
      local diag_map, diag_dirty = {}, true

      local rebuild_diags = function()
        diag_map = {}
        for _, d in ipairs(vim.diagnostic.get()) do
          local name = vim.api.nvim_buf_get_name(d.bufnr)
          if name ~= "" then
            local path = vim.fs.normalize(name)
            -- count it on the file and on every parent folder
            while path and path ~= "" do
              local e = diag_map[path] or { 0, 0, 0, 0 }
              e[d.severity] = e[d.severity] + 1
              diag_map[path] = e
              local parent = vim.fs.dirname(path)
              if parent == path then break end
              path = parent
            end
          end
        end
        diag_dirty = false
      end

      local decorate = function(buf_id)
        if not vim.api.nvim_buf_is_valid(buf_id) then return end
        if diag_dirty then rebuild_diags() end
        vim.api.nvim_buf_clear_namespace(buf_id, diag_ns, 0, -1)
        local MiniFiles = require("mini.files")
        for lnum = 1, vim.api.nvim_buf_line_count(buf_id) do
          local entry = MiniFiles.get_fs_entry(buf_id, lnum)
          local e = entry and diag_map[vim.fs.normalize(entry.path)]
          if e then
            local chunks = {}
            for s = 1, 4 do
              if e[s] > 0 then
                local ic = diag_icons[s]
                chunks[#chunks + 1] = { " " .. ic[1] .. " " .. e[s], ic[2] }
              end
            end
            if #chunks > 0 then
              vim.api.nvim_buf_set_extmark(buf_id, diag_ns, lnum - 1, 0, {
                virt_text = chunks,
                virt_text_pos = "eol",
              })
            end
          end
        end
      end

      vim.api.nvim_create_autocmd("User", {
        pattern = "MiniFilesBufferUpdate",
        callback = function(args) decorate(args.data.buf_id) end,
      })

      local diag_timer = vim.uv.new_timer()
      local decorate_open_explorers = vim.schedule_wrap(function()
        local state = require("mini.files").get_explorer_state()
        if not state then return end
        for _, w in ipairs(state.windows) do
          if vim.api.nvim_win_is_valid(w.win_id) then
            decorate(vim.api.nvim_win_get_buf(w.win_id))
          end
        end
      end)

      vim.api.nvim_create_autocmd("DiagnosticChanged", {
        callback = function()
          diag_dirty = true
          diag_timer:stop()
          diag_timer:start(500, 0, decorate_open_explorers)
        end,
      })

      -- Watcher emulation: refresh the explorer on focus gain and after saving a file
      local refresh_explorer = function()
        local MiniFiles = require("mini.files")
        local state = MiniFiles.get_explorer_state()
        if not state then return end
        -- never refresh while there are unsaved edits in the explorer
        for _, w in ipairs(state.windows) do
          if vim.api.nvim_win_is_valid(w.win_id) and vim.bo[vim.api.nvim_win_get_buf(w.win_id)].modified then
            return
          end
        end
        MiniFiles.refresh({})
      end

      vim.api.nvim_create_autocmd({ "FocusGained", "BufWritePost" }, {
        callback = function(args)
          if args.event == "BufWritePost" and not vim.b[args.buf]._save_had_changes then return end
          vim.schedule(refresh_explorer)
        end,
      })
      -- Apply file system changes without the confirmation prompt
      local sync_no_confirm = function()
        local orig_confirm = vim.fn.confirm
        vim.fn.confirm = function() return 1 end -- 1 = Yes
        local ok, err = pcall(require("mini.files").synchronize)
        vim.fn.confirm = orig_confirm
        if not ok then vim.notify(tostring(err), vim.log.levels.ERROR) end
      end

      vim.api.nvim_create_autocmd("User", {
        pattern = "MiniFilesBufferCreate",
        callback = function(args)
          local buf_id = args.data.buf_id

          vim.keymap.set("n", "<Left>", function()
            require("mini.files").go_out()
          end, { buffer = buf_id, desc = "Go out" })
          vim.keymap.set("n", "<Right>", function()
            require("mini.files").go_in()
          end, { buffer = buf_id, desc = "Go in" })

          -- Ctrl+S and = both save without confirmation
          vim.keymap.set("n", "<C-s>", sync_no_confirm, { buffer = buf_id, desc = "Save changes" })
          vim.keymap.set("n", "=", sync_no_confirm, { buffer = buf_id, desc = "Save changes" })

          -- :w saves without confirmation
          vim.api.nvim_create_autocmd("BufWriteCmd", {
            buffer = buf_id,
            callback = sync_no_confirm,
          })

          vim.schedule(function()
            if vim.api.nvim_buf_is_valid(buf_id) then
              vim.bo[buf_id].buftype = "acwrite"
            end
          end)
        end,
      })
      -- Gold border on the focused explorer window, blue on the rest
      local update_borders = function()
        local ok, state = pcall(function() return require("mini.files").get_explorer_state() end)
        if not ok or not state then return end
        local current = vim.api.nvim_get_current_win()
        for _, w in ipairs(state.windows) do
          if vim.api.nvim_win_is_valid(w.win_id) then
            local border = (w.win_id == current) and "MiniFilesBorderFocused" or "MiniFilesBorder"
            vim.wo[w.win_id].winhighlight = "NormalFloat:MiniFilesNormal,FloatBorder:" .. border
          end
        end
      end

      vim.api.nvim_create_autocmd("User", {
        pattern = "MiniFilesWindowUpdate",
        callback = function() vim.schedule(update_borders) end,
      })
      vim.api.nvim_create_autocmd("WinEnter", {
        callback = function()
          if vim.bo.filetype == "minifiles" then vim.schedule(update_borders) end
        end,
      })
      vim.keymap.set("n", "<leader>dg", function()
        require("mini.diff").goto_hunk("next")
      end, { desc = "Next git hunk" })
      vim.api.nvim_create_autocmd("ColorScheme", { callback = set_hl })
    end,
  },
  {
    'windwp/nvim-autopairs',
    event = "InsertEnter",
    config = true
  },
  {
    "JavaHello/lemminx-maven.nvim",
    ft = { "xml", "xsd", "xsl", "xslt", "svg" },
    cmd = "LemminxMavenInstall",
    build = ":LemminxMavenInstall",
    opts = function()
      return {
        settings = {
          fileAssociations = {
            {
              pattern = "**/kmodule.xml",
              systemId = vim.uri_from_fname(vim.fn.stdpath("config") .. "/schemas/kmodule.xsd"),
            },
          },
        },
      }
    end,
  },
  {
    "kevinhwang91/nvim-bqf",
    ft = "qf",
    config = function()
      require("bqf").setup({
        preview = {
          auto_preview = true,
          should_preview_cb = function(pbufnr, _)
            local fname = vim.fn.bufname(pbufnr)
            if vim.startswith(fname, "jdt://") then
              return vim.fn.bufloaded(pbufnr) == 1
            end
            return true
          end,
        },
        filter = {
          fzf = {
            extra_opts = { "--bind", "ctrl-o:toggle-all", "--delimiter", "│" },
          },
        },
      })
    end,
  },
  {
    "nvim-tree/nvim-web-devicons",
    lazy = true,
    opts = {
      override_by_extension = {
        properties = { icon = "\u{f013}", color = "#6d8086", name = "Properties" },
        graphqls   = { icon = "\u{e662}", color = "#e535ab", name = "GraphQLSchema" },
      },
    },
  },
  {
    "rest-nvim/rest.nvim",
    event = { "BufReadPre *.http", "BufNewFile *.http" },
    cmd = "Rest",
    dependencies = {
      "j-hui/fidget.nvim",
      {
        "nvim-treesitter/nvim-treesitter",
        opts = function(_, opts)
          opts.ensure_installed = opts.ensure_installed or {}
          table.insert(opts.ensure_installed, "http")
        end,
      },
    },
    keys = {
      { "<leader>rr", "<cmd>Rest run<cr>",        ft = "http", desc = "Rest: run request under cursor" },
      { "<leader>rl", "<cmd>Rest last<cr>",       ft = "http", desc = "Rest: re-run last request" },
      { "<leader>ro", "<cmd>Rest open<cr>",       ft = "http", desc = "Rest: open result pane" },
      { "<leader>rL", "<cmd>Rest logs<cr>",       ft = "http", desc = "Rest: open logs" },
      { "<leader>re", "<cmd>Rest env select<cr>", ft = "http", desc = "Rest: select env file" },
      { "<leader>rs", "<cmd>Rest env show<cr>",   ft = "http", desc = "Rest: show current env" },
      {
        "<leader>rc",
        function()
          for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
            local buf = vim.api.nvim_win_get_buf(win)
            if vim.bo[buf].filetype == "rest_nvim_result" then
              vim.api.nvim_win_close(win, true)
            end
          end
        end,
        desc = "Rest: close result pane",
      },
    },
    config = function()
      vim.o.splitright = true
      vim.api.nvim_create_autocmd("FileType", {
        pattern = "rest_nvim_result",
        callback = function(args)
          vim.keymap.set("n", "q", "<cmd>close<cr>", {
            buffer = args.buf,
            silent = true,
            desc = "Rest: close result pane",
          })
        end,
      })
      vim.g.rest_nvim = {
        env = {
          enable = true,
          pattern = ".*%.env.*",
        },
        result = {
          split = {
            horizontal = false,
            in_place = false,
            stay_in_current_window_after_split = false,
          },
        },
        ui = {
          winbar = true,
          keybinds = {
            prev = "<S-Tab>",
            next = "<Tab>",
          },
        },
      }
    end,
  },
  {
    'kosayoda/nvim-lightbulb',
    event = 'LspAttach',
    opts = {
      autocmd = {
        enabled = true,
        updatetime = -1,
      },
      sign = { enabled = true },
      virtual_text = { enabled = false },
    },
  },
  {
    'nvim-treesitter/nvim-treesitter',
    lazy = true,
    build = ":TSUpdate | TSInstall http",
    cmd = { "TSUpdate", "TSInstall" },
  },
  {
    "folke/trouble.nvim",
    cmd = "Trouble",
    opts = {
      modes = {
        diagnostics = {
          win = {
            size = { height = 0.4 },
          },
        },
      },
      keys = {
        ["<cr>"] = "jump_close",
        ["<2-leftmouse>"] = "jump_close",
      },
    },
    keys = {
      {
        "<leader>ds",
        "<cmd>Trouble diagnostics toggle filter.buf=0 focus=true<cr>",
        desc = "Diagnostics (Trouble)",
      },
      {
        "<leader>dn",
        function() vim.diagnostic.jump({ count = 1 }) end,
        desc = "Next diagnostic",
      },
      {
        "<leader>dp",
        function() vim.diagnostic.jump({ count = -1 }) end,
        desc = "Prev diagnostic",
      },
      {
        "<leader>cs",
        function()
          require("trouble").toggle({
            mode = "symbols",
            focus = true,
            win = {
              position = "bottom",
              size = { height = 0.4 },
              keys = {
                ["<cr>"] = "jump_close",
                ["<2-leftmouse>"] = "jump_close",
              },
            },
          })
        end,
        desc = "Symbols (Trouble)",
      },
    },
  },
  {
    "mgierada/lazydocker.nvim",
    dependencies = { "akinsho/toggleterm.nvim" },
    config = function()
      require("lazydocker").setup({
        border = "curved",
        width = 0.9,
        height = 0.9,
      })
    end,
    keys = {
      {
        "<leader>ld",
        function()
          require("lazydocker").open()
        end,
        desc = "Open Lazydocker floating window",
      },
    },
  },
  {
    "emrearmagan/dockyard.nvim",
    cmd = { "Dockyard", "DockyardFloat" },
    lazy = true,
    config = function()
      require("dockyard").setup({})
    end,
  },
  {
    "NickvanDyke/opencode.nvim",
    keys = {
      { "<C-o>", function() require("opencode").ask("@this: ", { submit = true }) end, mode = { "n", "x" }, desc = "Ask opencode…" },
      { "<C-x>", function() require("opencode").select() end, mode = { "n", "x" }, desc = "Execute opencode action…" },
      { "<C-.>", function() require("opencode").toggle() end, mode = { "n", "t" }, desc = "Toggle opencode" },
      { "go", function() return require("opencode").operator("@this ") end, mode = { "n", "x" }, expr = true, desc = "Add range to opencode" },
      { "goo", function() return require("opencode").operator("@this ") .. "_" end, mode = "n", expr = true, desc = "Add line to opencode" },
    },
    config = function()
      vim.g.opencode_opts = {
      }

      vim.o.autoread = true

      vim.keymap.set({ "n", "x" }, "<C-o>", function() require("opencode").ask("@this: ", { submit = true }) end,
        { desc = "Ask opencode…" })
      vim.keymap.set({ "n", "x" }, "<C-x>", function() require("opencode").select() end,
        { desc = "Execute opencode action…" })
      vim.keymap.set({ "n", "t" }, "<C-.>", function() require("opencode").toggle() end,
        { desc = "Toggle opencode" })

      vim.keymap.set({ "n", "x" }, "go", function() return require("opencode").operator("@this ") end,
        { desc = "Add range to opencode", expr = true })
      vim.keymap.set("n", "goo", function() return require("opencode").operator("@this ") .. "_" end,
        { desc = "Add line to opencode", expr = true })

      vim.keymap.set("n", "<S-C-u>", function() require("opencode").command("session.half.page.up") end,
        { desc = "Scroll opencode up" })
      vim.keymap.set("n", "<S-C-d>", function() require("opencode").command("session.half.page.down") end,
        { desc = "Scroll opencode down" })

      vim.keymap.set("n", "+", "<C-a>", { desc = "Increment under cursor", noremap = true })
      vim.keymap.set("n", "-", "<C-x>", { desc = "Decrement under cursor", noremap = true })
    end,
  },
  {
    "ramilito/kubectl.nvim",
    version = "2.*", -- downloads pre-built binaries, no Rust toolchain needed
    dependencies = { "saghen/blink.lib" },
    keys = {
      { "<leader>lk", function() require("kubectl").toggle() end, desc = "Kubectl" },
    },
    config = function()
      require("kubectl").setup()
    end,
  },
  {
    "mosheavni/yaml-companion.nvim",
    ft = { "yaml", "yml" },
  },
  {
    "rachartier/tiny-inline-diagnostic.nvim",
    event = "LspAttach",
    priority = 1000,
    config = function()
      vim.diagnostic.config({ virtual_text = false })
      require("tiny-inline-diagnostic").setup({
        preset = "modern",
        options = {
          show_diags_only_under_cursor = false, -- show on every line, not just the cursor line
          multilines = {
            enabled = true,
            always_show = true, -- long multi-line messages also show on all lines
          },
        },
      })
    end,
  },
  {
    "Fildo7525/pretty_hover",
    opts = {},
    keys = {
      { "K", function() require("pretty_hover").hover() end, desc = "Hover (pretty)" },
    },
  },
  {
    'skanehira/github-actions.nvim',
    config = function(_, opts)
      require('github-actions').setup(opts)
      local group = vim.api.nvim_create_augroup('GhaTweaks', { clear = true })
      local function color_logs(buf)
        if not vim.api.nvim_buf_is_valid(buf) then return end

        local links = {
          GhaLogTime    = 'Comment',
          GhaLogInfo    = 'DiagnosticOk',
          GhaLogWarn    = 'DiagnosticWarn',
          GhaLogError   = 'DiagnosticError',
          GhaLogUrl     = 'Underlined',
          GhaLogCommand = 'Special',
          GhaLogGroup   = 'Title',
          GhaLogDown    = 'Function',
          GhaLogOk      = 'DiagnosticOk',
          GhaLogFail    = 'DiagnosticError',
        }
        for name, target in pairs(links) do
          vim.api.nvim_set_hl(0, name, { link = target, default = true })
        end

        vim.api.nvim_buf_call(buf, function()
          vim.cmd([[
      syntax clear
      syntax match GhaLogTime    /^\[\d\d:\d\d:\d\d\]/
      syntax match GhaLogUrl     /https\?:\/\/\S\+/
      syntax match GhaLogDown    /\<Download\(ing\|ed\)\>/
      syntax match GhaLogCommand /\[command\]\S\+/
      syntax match GhaLogGroup   /##\[\(group\|endgroup\)\]/
      syntax match GhaLogInfo    /\[INFO\]/
      syntax match GhaLogWarn    /\[WARNING\]/
      syntax match GhaLogWarn    /##\[warning\].*/
      syntax match GhaLogError   /\[ERROR\]/
      syntax match GhaLogError   /##\[error\].*/
      syntax match GhaLogOk      /BUILD SUCCESS/
      syntax match GhaLogFail    /BUILD FAILURE/
      syntax match GhaLogFail    /Tests run:.*\(Failures: [1-9]\|Errors: [1-9]\).*/
    ]])
        end)
      end

      vim.api.nvim_create_autocmd('FileType', {
        pattern = 'github-actions-logs',
        callback = function(ev)
          -- schedule so this runs after the plugin has finished setting up the buffer
          vim.schedule(function() color_logs(ev.buf) end)
        end,
      })
      -- <CR> toggles folds in the logs buffer
      vim.api.nvim_create_autocmd('FileType', {
        pattern = 'github-actions-logs',
        callback = function(ev)
          vim.keymap.set('n', '<CR>', function()
            -- za errors on lines that aren't in a fold, so silence it
            vim.cmd('silent! normal! za')
          end, { buffer = ev.buf, desc = 'Toggle fold' })
        end,
      })
      -- when logs open: close the history float and any leftover empty window
      vim.api.nvim_create_autocmd('BufWinEnter', {
        group = group,
        callback = function(ev)
          if vim.bo[ev.buf].buftype == '' and vim.api.nvim_buf_get_name(ev.buf) ~= '' then return end
          -- slight delay so the plugin has finished creating its windows/buffers
          vim.defer_fn(function()
            if not vim.api.nvim_buf_is_valid(ev.buf) then return end

            local name = vim.api.nvim_buf_get_name(ev.buf)
            local first = vim.api.nvim_buf_get_lines(ev.buf, 0, 1, false)[1] or ''
            local is_logs = first:find('^Press q to close, za') ~= nil
                or (name:find('[GitHub Actions]', 1, true) ~= nil and not name:find('Run History', 1, true))
            if not is_logs then return end

            -- 1. close the floating history window
            for _, win in ipairs(vim.api.nvim_list_wins()) do
              local buf = vim.api.nvim_win_get_buf(win)
              local is_float = vim.api.nvim_win_get_config(win).relative ~= ''
              if is_float and buf ~= ev.buf
                  and vim.api.nvim_buf_get_name(buf):find('Run History', 1, true) then
                pcall(vim.api.nvim_win_close, win, true)
              end
            end

            -- 2. close leftover empty, unnamed windows in this tab
            local wins = {}
            for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
              if vim.api.nvim_win_get_config(win).relative == '' then
                table.insert(wins, win)
              end
            end
            for _, win in ipairs(wins) do
              if #wins > 1 then
                local buf = vim.api.nvim_win_get_buf(win)
                local empty = buf ~= ev.buf
                    and vim.api.nvim_buf_get_name(buf) == ''
                    and vim.bo[buf].buftype == ''
                    and not vim.bo[buf].modified
                    and vim.api.nvim_buf_line_count(buf) == 1
                    and (vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or '') == ''
                if empty then
                  pcall(vim.api.nvim_win_close, win, true)
                  wins = vim.tbl_filter(function(w) return w ~= win end, wins)
                end
              end
            end
          end, 50)
        end,
      })
      vim.api.nvim_create_autocmd({ 'BufEnter', 'BufWinEnter' }, {
        group = group,
        callback = function(ev)
          if not vim.api.nvim_buf_get_name(ev.buf):find('Run History', 1, true) then
            return
          end

          -- schedule so this runs after the plugin sets up its own buffer keymaps
          vim.schedule(function()
            if not vim.api.nvim_buf_is_valid(ev.buf) then return end

            vim.keymap.set('n', '<CR>', function()
              local row = vim.api.nvim_win_get_cursor(0)[1]
              local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
              local nxt = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1] or ''

              local key = 'l' -- default: expand / view logs
              if line:find('#%d+') then
                -- on a run line: collapse if its children are showing, else expand
                local has_children = nxt ~= '' and not nxt:find('#%d+')
                if has_children then key = 'h' end
              end

              vim.api.nvim_feedkeys(key, 'm', false) -- 'm' so the plugin's l/h mappings apply
            end, { buffer = ev.buf, desc = 'Toggle run / view logs' })
          end)
        end,
      })
      local real = vim.fn.exepath('gh')
      local dir = vim.fn.stdpath('data') .. '/gh-wrapper'
      -- skip if gh is missing, or if we're already inheriting the wrapper (e.g. nested nvim)
      if real == '' or real:find(dir, 1, true) then return end

      local path = dir .. '/gh'
      local log = vim.fn.stdpath('state') .. '/gh-wrapper.log'
      local script = table.concat({
        '#!/bin/sh',
        'REAL="' .. real .. '"',
        'LOG="' .. log .. '"',
        'ERR=$(mktemp)',
        '"$REAL" "$@" 2>"$ERR"',
        'code=$?',
        'if [ "$code" -ne 0 ] && grep -q "escape sequences" "$ERR"; then',
        '  rm -f "$ERR"',
        '  echo "retry: gh $*" >> "$LOG"',
        '  exec "$REAL" "$@" --allow-escape-sequences',
        'fi',
        'cat "$ERR" >&2',
        'rm -f "$ERR"',
        'exit "$code"',
        '',
      }, '\n')

      vim.fn.mkdir(dir, 'p')
      vim.fn.mkdir(vim.fn.stdpath('state'), 'p')
      local f = io.open(path, 'r')
      local current = f and f:read('*a')
      if f then f:close() end
      if current ~= script then
        local w = assert(io.open(path, 'w'))
        w:write(script)
        w:close()
        vim.uv.fs_chmod(path, tonumber('755', 8))
      end

      vim.env.PATH = dir .. ':' .. vim.env.PATH

      -- :GhWrapperLog shows which gh commands needed the retry
      vim.api.nvim_create_user_command('GhWrapperLog', function()
        vim.cmd('split ' .. vim.fn.fnameescape(log))
      end, {})
    end,
    event = {
      'BufReadPre */.github/workflows/*.yml',
      'BufReadPre */.github/workflows/*.yaml',
      'BufReadPre */.github/actions/*/action.yml',
      'BufReadPre */.github/actions/*/action.yaml',
      'BufNewFile */.github/workflows/*.yml',
      'BufNewFile */.github/workflows/*.yaml',
    },
    cmd = {
      'GithubActionsWatch',
      'GithubActionsHistory',
      'GithubActionsDispatch',
      'GithubActionsHistoryByPR',
    },
    keys = {
      { '<leader>gd', function() require('github-actions').dispatch_workflow() end, desc = 'Dispatch workflow' },
      { '<leader>gh', function() require('github-actions').show_history() end,      desc = 'Workflow history' },
      { '<leader>gw', function() require('github-actions').watch_workflow() end,    desc = 'Watch workflow' },
    },
    dependencies = {
      'nvim-treesitter/nvim-treesitter',
      'nvim-telescope/telescope.nvim', -- Optional: for enhanced workflow selection
    },
    opts = {
      history = {
        buffer = {
          history = {
            open_mode = 'float', -- run history in a floating window
          },
          watch = {
            open_mode = 'float',         -- `gh run watch` terminal in a float
            open_mode_history = 'float', -- same, when started from the history buffer
            window_options = {},         -- float size/position, default is 80% centered
          },
          logs = {
            open_mode = 'current', -- see note below
          },
        },
      },
    },
  },
  {
    'kkrampis/codex.nvim',
    lazy = true,
    cmd = { 'Codex', 'CodexToggle' },
    keys = {
      {
        '<leader>cc',
        function() require('codex').toggle() end,
        desc = 'Toggle Codex popup or side-panel',
        mode = { 'n', 't' }
      },
    },
    opts = {
      keymaps     = {
        toggle = nil,
        quit = '<C-q>',
      },
      border      = 'rounded',
      width       = 0.8,
      height      = 0.8,
      model       = nil,
      autoinstall = true,
      panel       = false,
      use_buffer  = false,
    },
  },
  {
    'zbirenbaum/copilot.lua',
    cmd = 'Copilot',
    -- event = 'InsertEnter',
    config = function()
      require('copilot').setup({
        panel = { enabled = false },
        suggestion = {
          enabled = true,
          auto_trigger = true,
          hide_during_completion = true,
          keymap = {
            accept = '<C-g>',
            accept_word = false,
            accept_line = false,
            next = '<M-]>',
            prev = '<M-[>',
            dismiss = '<C-]>',
            toggle_auto_trigger = false,
          },
        },
        filetypes = {
          ['*'] = true,
          markdown = false,
          help = false,
          text = false,
          gitcommit = false,
          gitrebase = false,
          hgcommit = false,
          svn = false,
          cvs = false,
        },
        logger = {
          file_log_level = vim.log.levels.OFF,
          print_log_level = vim.log.levels.WARN,
        },
      })

      vim.api.nvim_create_autocmd('User', {
        pattern = 'BlinkCmpMenuOpen',
        callback = function() vim.b.copilot_suggestion_hidden = true end,
      })
      vim.api.nvim_create_autocmd('User', {
        pattern = 'BlinkCmpMenuClose',
        callback = function() vim.b.copilot_suggestion_hidden = false end,
      })
    end,
  },
  -- {
  --   'windwp/nvim-autopairs',
  --   event = "InsertEnter",
  --   config = true
  -- },
  {
    'saghen/blink.cmp',
    version = '*',
    dependencies = { 'rafamadriz/friendly-snippets' },

    event = 'User BlinkLoad',

    init = function()
      vim.api.nvim_create_autocmd('InsertEnter', {
        callback = function(a)
          local ft = vim.bo[a.buf].filetype
          if vim.bo[a.buf].buftype == '' and not ft:match('^fff') then
            vim.api.nvim_exec_autocmds('User', { pattern = 'BlinkLoad' })
            return true
          end
        end,
      })
    end,

    ---@module 'blink.cmp'
    ---@type blink.cmp.Config
    opts = {
      enabled = function()
        local ft = vim.bo.filetype
        return not ft:match('^fff') and not ft:match('^sqlleet') and ft ~= 'TelescopePrompt' and
            vim.bo.buftype ~= 'prompt'
      end,
      keymap = {
        preset      = 'default',
        ['<CR>']    = { 'select_and_accept', 'fallback' },
        ['<C-s>']   = { 'show_signature', 'hide_signature', 'fallback' },

        ['<Left>']  = { function(cmp) cmp.hide() end, 'fallback' },
        ['<Right>'] = { function(cmp) cmp.hide() end, 'fallback' },
      },

      completion = {
        list = { max_items = 300, selection = { preselect = true, auto_insert = false }, },
        keyword = { range = 'full' },
        accept = { auto_brackets = { blocked_filetypes = { 'kotlin' } } },

        menu = {
          border = 'none',
          scrollbar = false,
          draw = {
            padding = 1,
            columns = {
              { 'label', 'label_description', gap = 1 },
              { 'kind',  'source_name',       gap = 1 },
            },
            components = {
              label_description = {
                width = { max = 52 },
                text = function(ctx)
                  local max = 40
                  local desc = ''

                  if vim.bo.filetype == 'kotlin' then
                    local item = ctx.item

                    for _, edit in ipairs(item.additionalTextEdits or {}) do
                      local full = (edit.newText or ''):match('import%s+([%w_%.]+)')
                      if full then
                        desc = full:match('^(.*)%.[^.]+$') or full
                        break
                      end
                    end

                    if desc == '' and type(item.detail) == 'string' and item.detail:match('^[%w_]+[%w_%.]*$') then
                      desc = item.detail
                    end
                  else
                    desc = ctx.label_description or ''
                    if desc == '' then desc = ctx.item.detail or '' end
                  end

                  -- java_factory hints (⚑ factory / ⚠ no public ctor) get room
                  if desc:find('^[⚑⚠]') then max = 52 end
                  if vim.fn.strdisplaywidth(desc) > max then
                    desc = '…' .. vim.fn.strcharpart(desc, vim.fn.strchars(desc) - (max - 1))
                  end
                  return desc
                end,
                highlight = function(ctx)
                  if ctx.label_description and ctx.label_description:find('^[⚑⚠]') then
                    return 'JavaFactoryHint'
                  end
                  if ctx.label_description == 'required' then
                    return 'BlinkCmpRequired'
                  end
                  return 'BlinkCmpLabelDescription'
                end,
              },
              kind = {
                text = function(ctx)
                  local short = {
                    Text = 't',
                    Method = 'm',
                    Function = 'f',
                    Constructor = 'c',
                    Field = 'm',
                    Variable = 'v',
                    Class = 'C',
                    Interface = 'I',
                    Module = 'M',
                    Property = 'm',
                    Unit = 'u',
                    Value = 'v',
                    Enum = 'E',
                    Keyword = 'k',
                    Snippet = 'S',
                    Color = 'c',
                    File = 'F',
                    Reference = 'r',
                    Folder = 'F',
                    EnumMember = 'e',
                    Constant = 'v',
                    Struct = 'S',
                    Event = 'e',
                    Operator = 'o',
                    TypeParameter = 'T',
                  }
                  return short[ctx.kind] or ctx.kind:sub(1, 1):lower()
                end,
                highlight = function(ctx)
                  if ctx.kind == 'Function' or ctx.kind == 'Constructor' then
                    return 'BlinkCmpKindFn'
                  end
                  return 'BlinkCmpKindOther'
                end,
              },
              source_name = {
                text = function(ctx)
                  local names = {
                    lsp = 'LS',
                    buffer = 'A',
                    snippets = 'S',
                    path = 'F',
                    docker_tags = 'DT',
                    docker_env = 'DE',
                    docker_volumes = 'DV',
                  }
                  return '[' .. (names[ctx.source_id] or ctx.source_id:upper()) .. ']'
                end,
                highlight = 'BlinkCmpSource',
              },
            },
          },
        },

        documentation = {
          auto_show = false,
        },

        ghost_text = {
          enabled = false,
        },
      },

      signature = {
        enabled = true,
        window = {
          border = 'rounded',
          direction_priority = { 'n', 's' },
          show_documentation = true,
          max_width = 100,
          max_height = 20,
        },
      },

      sources = {
        default = { 'lsp', 'path', 'snippets' },
        per_filetype = {
          sql = { inherit_defaults = true, 'dadbod' },
          mysql = { inherit_defaults = true, 'dadbod' },
          plsql = { inherit_defaults = true, 'dadbod' },
          yaml = { inherit_defaults = true, 'docker_tags', 'docker_env', 'docker_volumes', 'docker_ports' },
          yml = { inherit_defaults = true, 'docker_tags', 'docker_env', 'docker_volumes', 'docker_ports' },
          ['yaml.docker-compose'] = { inherit_defaults = true, 'docker_tags', 'docker_env', 'docker_volumes', 'docker_ports' },
          dockerfile = { inherit_defaults = true, 'docker_tags' },
          htmlangular = { inherit_defaults = true, 'angular_tags' },
        },
        providers = {
          dadbod = { name = 'Dadbod', module = 'vim_dadbod_completion.blink' },
          angular_tags = {
            name = 'Angular tags',
            module = 'angular_tags',
            score_offset = 100,
          },
          docker_tags = {
            name = 'Docker tags',
            module = 'docker_compose',
            opts = { mode = 'tags' },
            async = true,
            score_offset = 10,
          },
          docker_env = {
            name = 'Docker env',
            module = 'docker_compose',
            opts = { mode = 'env' },
            async = true,
            score_offset = 5,
          },
          docker_volumes = {
            name = 'Docker volumes',
            module = 'docker_compose',
            opts = { mode = 'volumes' },
            async = true,
            score_offset = 5,
          },
          docker_ports = {
            name = 'Docker ports',
            module = 'docker_compose',
            opts = { mode = 'ports' },
            async = true,
            score_offset = 5,
          },
          buffer = {
            min_keyword_length = 1,
            -- No popups while typing element text in Angular templates;
            -- angular_tags (below) still offers component selectors there.
            enabled = function() return not require('angular_tags').in_text_content() end,
          },
          path = {
            enabled = function() return not require('angular_tags').in_text_content() end,
          },
          snippets = {
            enabled = function() return not require('angular_tags').in_text_content() end,
          },
          lsp = {
            async = true,
            transform_items = function(ctx, items)
              local Snippet = vim.lsp.protocol.InsertTextFormat.Snippet
              local PlainText = vim.lsp.protocol.InsertTextFormat.PlainText
              if require('angular_tags').in_text_content() then
                return vim.tbl_filter(function(it)
                  local client = vim.lsp.get_client_by_id(it.client_id)
                  return client ~= nil and client.name == 'emmet'
                end, items)
              end
              local gh = vim.bo.filetype == 'yaml.github'

              -- Required input names come from the server's "Missing required inputs" diagnostic
              local required = {}
              if gh then
                local buf = vim.api.nvim_get_current_buf()
                local row = vim.api.nvim_win_get_cursor(0)[1] - 1
                local lines = vim.api.nvim_buf_get_lines(buf, 0, row + 1, false)
                local uses_row
                for i = #lines, 1, -1 do
                  if lines[i]:match('^%s*%-?%s*uses:') then
                    uses_row = i - 1
                    break
                  end
                end
                if uses_row then
                  for _, d in ipairs(vim.diagnostic.get(buf)) do
                    if d.lnum >= uses_row and d.lnum <= row and d.message:find('Missing required inputs', 1, true) then
                      for name in d.message:gmatch('`([^`]+)`') do
                        required[name] = true
                      end
                    end
                  end
                end
              end

              for _, it in ipairs(items) do
                if type(it.insertText) == 'string' then
                  it.insertText = it.insertText:gsub('%s+$', '')
                end
                if type(it.textEdit) == 'table' and type(it.textEdit.newText) == 'string' then
                  it.textEdit.newText = it.textEdit.newText:gsub('%s+$', '')
                end

                local text = (type(it.textEdit) == 'table' and it.textEdit.newText) or it.insertText or ''
                if it.insertTextFormat == Snippet and text:find('%${[%w_%-]*%.[^}]*}') then
                  it.insertTextFormat = PlainText
                end

                if gh and required[it.label] then
                  it.labelDetails = vim.tbl_extend('force', it.labelDetails or {}, {
                    description = 'required',
                  })
                end
              end
              -- Java: flag classes with no public ctor but a static factory
              -- (e.g. Logger.getLogger()) and offer the factory as a snippet.
              if vim.bo.filetype == 'java' then
                items = require('java_factory').transform(ctx, items)
              end
              return items
            end,
            override = {
              get_trigger_characters = function(self)
                local chars = self:get_trigger_characters()
                if not vim.tbl_contains(chars, '@') then
                  table.insert(chars, '@')
                end
                return chars
              end,
              get_completions = function(module, context, callback)
                if context.bufnr == nil or vim.bo[context.bufnr].filetype ~= 'kotlin' then
                  return module:get_completions(context, callback)
                end

                local annotation_pkgs = { 'annotation', 'stereotype', 'lombok', 'jakarta', 'javax', 'junit', 'jackson' }

                local function item_package(it)
                  for _, edit in ipairs(it.additionalTextEdits or {}) do
                    local full = (edit.newText or ''):match('import%s+([%w_%.]+)')
                    if full then return full:match('^(.*)%.[^.]+$') or full end
                  end
                  return ''
                end

                local function is_annotation(it)
                  local detail = type(it.detail) == 'string' and it.detail or ''
                  if detail:match('^annotation class') then return true end
                  local pkg = item_package(it)
                  if pkg == '' and detail:match('^[%w_]+[%w_%.]*$') then pkg = detail end
                  for _, p in ipairs(annotation_pkgs) do
                    if pkg:find(p, 1, true) then return true end
                  end
                  return false
                end

                local function pkg_of(it)
                  local pkg = item_package(it)
                  if pkg == '' and type(it.detail) == 'string' and it.detail:match('^[%w_]+[%w_%.]*$') then
                    pkg = it.detail
                  end
                  return pkg
                end

                local function refine(items, line, col)
                  local out, seen = {}, {}
                  local after_at = line:sub(1, col):match('@[%w_]*$') ~= nil
                  for _, it in ipairs(items) do
                    local label = it.label or ''
                    local keep = not label:find('$', 1, true)
                    if keep then
                      if after_at then
                        keep = true
                      else
                        keep = not pkg_of(it):match('%.annotation$')
                      end
                    end
                    if keep then
                      local key = label .. '|' .. pkg_of(it) .. '|' .. tostring(it.kind)
                      if not seen[key] then
                        seen[key] = true
                        out[#out + 1] = it
                      end
                    end
                  end
                  return out
                end
                local cached = kotlin_prefetch_cache[context.bufnr]
                if cached and type(cached.items) == 'table' then
                  local adapted = vim.deepcopy(refine(cached.items, context.line, context.cursor[2]))
                  for _, item in ipairs(adapted) do
                    item.source_id = 'lsp'
                    item.source_name = 'LSP'
                    item.kind = item.kind or require('blink.cmp.types').CompletionItemKind.Property
                    item.cursor_column = context.cursor[2]
                    if type(item.detail) == 'string' then item.detail = item.detail:gsub('import from ', '') end
                    if type(item.textEdit) == 'table' and type(item.textEdit.range) == 'table' then
                      local start_col = item.textEdit.range.start and item.textEdit.range.start.character or 0
                      local new_end = context.cursor[2]
                      item.textEdit.range['end'] = item.textEdit.range['end'] or { line = 0, character = 0 }
                      item.textEdit.range['end'].character = new_end
                      item.textEdit.newText = context.line:sub(start_col + 1, new_end)
                    end
                  end
                  local to_emit = adapted
                  vim.schedule(function()
                    local trigger = require('blink.cmp.completion.trigger')
                    if trigger.context ~= nil and trigger.context.id == context.id then
                      require('blink.cmp.sources.lib').emit_completions(context, { lsp = to_emit })
                    end
                  end)
                end

                return module:get_completions(context, function(response)
                  if response and type(response.items) == 'table' then
                    for _, it in ipairs(response.items) do
                      if type(it.detail) == 'string' then it.detail = it.detail:gsub('import from ', '') end
                    end
                    kotlin_prefetch_cache[context.bufnr] = { items = response.items }
                    response.items = refine(response.items, context.line, context.cursor[2])
                  end
                  return callback(response)
                end)
              end,
            },
          },
        },
      },
      fuzzy = {
        sorts = {
          function(a, b)
            if not sql_ft[vim.bo.filetype] then return nil end
            local pa = sql_source_priority[a.source_id] or 3
            local pb = sql_source_priority[b.source_id] or 3
            if pa ~= pb then return pa < pb end
          end,
          'exact',
          'score',
          function(a, b)
            local la, lb = #(a.label or ''), #(b.label or '')
            if la ~= lb then return la < lb end
            return nil
          end,
          'sort_text',
        },
      },
    },

    config = function(_, opts)
      require('blink.cmp').setup(opts)
      require('java_factory').setup()

      local function set_max_items(args)
        require('blink.cmp.config').completion.list.max_items =
            vim.bo[args.buf].filetype == 'java' and 100 or 300
      end
      vim.api.nvim_create_autocmd({ 'InsertEnter', 'FileType' }, {
        group = vim.api.nvim_create_augroup('BlinkMaxItemsByFiletype', { clear = true }),
        callback = set_max_items,
      })
      set_max_items({ buf = vim.api.nvim_get_current_buf() })

      local function hl()
        local set = vim.api.nvim_set_hl
        set(0, 'BlinkCmpMenu', { bg = '#303030', fg = '#d4d4d4' })
        set(0, 'BlinkCmpMenuBorder', { bg = '#303030', fg = '#303030' })
        set(0, 'BlinkCmpMenuSelection', { bg = '#4a4a4a' })
        set(0, 'BlinkCmpLabel', { fg = '#d4d4d4' })
        set(0, 'BlinkCmpLabelMatch', { fg = '#00bfbf' })
        set(0, 'BlinkCmpKindFn', { fg = '#f38ba8' })
        set(0, 'BlinkCmpKindOther', { fg = '#00bfbf' })
        set(0, 'BlinkCmpSource', { fg = '#808080', italic = true, bold = true })
        set(0, 'BlinkCmpLabelDescription', { fg = '#808080', italic = true })
        set(0, 'JavaFactoryHint', { fg = '#f9e2af', bold = true })
      end

      hl()
      vim.api.nvim_create_autocmd('ColorScheme', {
        group = vim.api.nvim_create_augroup('BlinkCustomHl', { clear = true }),
        callback = hl,
      })
    end,
  },
  {
    "hat0uma/csvview.nvim",
    ft = { "csv", "tsv" },
    ---@module "csvview"
    ---@type CsvView.Options
    opts = {
      parser = { comments = { "#", "//" } },
      keymaps = {
        textobject_field_inner = { "if", mode = { "o", "x" } },
        textobject_field_outer = { "af", mode = { "o", "x" } },
        jump_next_field_end = { "<Tab>", mode = { "n", "v" } },
        jump_prev_field_end = { "<S-Tab>", mode = { "n", "v" } },
        jump_next_row = { "<Enter>", mode = { "n", "v" } },
        jump_prev_row = { "<S-Enter>", mode = { "n", "v" } },
      },
    },
    cmd = { "CsvViewEnable", "CsvViewDisable", "CsvViewToggle" },
  },
  {
    "dmtrKovalenko/fff.nvim",
    build = function()
      require("fff.download").download_or_build_binary()
    end,
    config = function()
      require("fff").setup({
        install = {
          timeout = 1200,
        },
        title = 'Find Files',
        max_results = 100,
        max_threads = 2,
        lazy_sync = true,

        prompt = '🛸 ',
        layout = {
          width = 0.75,
          height = 0.85,
          prompt_position = 'bottom',
          preview_position = 'right',
          preview_size = 0.5,
          flex = false,
        },
        preview = {
          enabled = true,
          max_lines = 100,
          max_size = 10 * 1024 * 1024,
          chunk_size = 8192,
          binary_file_threshold = 1024,
          line_numbers = false,
          wrap_lines = false,
          show_file_info = true,
          history = {
            enabled = true,
            db_path = vim.fn.stdpath('data') .. '/fff_queries',
            min_combo_count = 3,
            combo_boost_score_multiplier = 100,
          },
        },
        keymaps = {
          close = { '<C-c>', '<Esc>' },
          select = '<CR>',
          select_split = '<C-s>',
          select_vsplit = '<C-v>',
          select_tab = '<C-t>',

          move_up = { '<Up>', '<C-p>', '<C-k>' },
          move_down = { '<Down>', '<C-n>', '<C-j>' },
          preview_scroll_up = '<C-u>',
          preview_scroll_down = '<C-d>',
        },
        git = {
          status_text_color = true,
        },

        hl = {
          border = 'FloatBorder',
          normal = 'Normal',
          cursor = 'CursorLine',
          matched = 'IncSearch',
          title = 'Title',
          prompt = 'Question',
          active_file = 'Visual',
          frecency = 'Number',
          debug = 'Comment',
          git_staged = 'FFFGitStaged',
          git_modified = 'FFFGitModified',
          git_deleted = 'FFFGitDeleted',
          git_renamed = 'FFFGitRenamed',
          git_untracked = 'FFFGitUntracked',
          git_ignored = 'FFFGitIgnored',
        },
        frecency = {
          enabled = true,
          db_path = vim.fn.stdpath('cache') .. '/fff_nvim',
        },
        history = {
          enabled = true,
          db_path = vim.fn.stdpath('data') .. '/fff_queries',
          min_combo_count = 3,
          combo_boost_score_multiplier = 100,
        },

        debug = {
          show_scores = false,
        },
      })
    end,
    keys = {
      {
        "<leader>ff",
        function()
          require("fff").find_files()
        end,
        desc = "Open file picker",
      },
      {
        "<leader>fw",
        function()
          require('fff').live_grep({
            grep = {
              modes = { 'plain' }
            }
          })
        end,
        desc = 'Live fffuzy grep word',
      },
      {
        "<leader>fe",
        function()
          local files = vim.fn.systemlist({
            "rg", "--files", "--hidden", "--no-ignore",
            "-g", ".env*", "-g", "!{.git,node_modules}",
          })
          vim.ui.select(files, { prompt = "Env files" }, function(f)
            if f then vim.cmd("edit " .. vim.fn.fnameescape(f)) end
          end)
        end,
        desc = "Find .env files",
      },
    },
  },
  {
    "folke/flash.nvim",
    opts = {},
    keys = {
      {
        "s",
        mode = { "n", "x", "o" },
        function()
          require("flash").jump()
        end,
        desc = "Flash",
      },
    },
  },
  {
    "kdheepak/lazygit.nvim",
    cmd = {
      "LazyGit",
      "LazyGitConfig",
      "LazyGitCurrentFile",
      "LazyGitFilter",
      "LazyGitFilterCurrentFile",
    },
    dependencies = { "nvim-lua/plenary.nvim" },
    keys = {
      { "<leader>lg", "<cmd>LazyGit<CR>", desc = "LazyGit" },
    },
  },
  {
    "kawre/leetcode.nvim",
    cmd = "Leet",
    dependencies = { "nvim-telescope/telescope.nvim"
    , "nvim-lua/plenary.nvim", "MunifTanjim/nui.nvim", "3rd/image.nvim" },
    keys = {
      { "<leader>lr", "<cmd>Leet run<cr>",    desc = "Run LeetCode solution" },
      { "<leader>ls", "<cmd>Leet submit<cr>", desc = "Submit LeetCode solution" },
    },
    config = function()
      local function unpin_windows()
        vim.defer_fn(function()
          for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
            if vim.api.nvim_win_is_valid(win) then
              vim.wo[win].winfixbuf = false
            end
          end
        end, 100)
      end

      require("leetcode").setup {
        lang = "java",
        image_support = true,
        hooks = {
          ["enter"] = { unpin_windows },
          ["question_enter"] = { unpin_windows },
        },
      }
    end,
  },
  {
    "ariedov/android-nvim",
    cmd = {
      "AndroidRun",
      "AndroidBuildRelease",
      "AndroidClean",
      "AndroidRefreshDependencies",
      "AndroidUninstall",
      "LaunchAvd",
    },
    config = function()
      vim.env.ANDROID_AVD_HOME = vim.fn.expand("~/.config/.android/avd")
      vim.g.android_sdk = vim.fn.expand("~/Android/Sdk")
      require("android-nvim").setup()
    end,
  },
  {
    "vuki656/package-info.nvim",
    event = { "BufReadPre package.json" },
    dependencies = { "MunifTanjim/nui.nvim" },
    config = function()
      require("package-info").setup({
        autostart = true,
        hide_up_to_date = false,
        hide_unstable_versions = false,
      })
      vim.api.nvim_create_autocmd("BufReadPost", {
        group = vim.api.nvim_create_augroup("PackageInfoAutoShow", { clear = true }),
        pattern = "package.json",
        callback = function()
          pcall(function() require("package-info").show({ force = true }) end)
        end,
      })
    end,
  },
  {
    'saecki/crates.nvim',
    event = { "BufRead Cargo.toml" },
    config = function()
      require('crates').setup({
        popup = {
          border = "rounded",
        },
      })
    end,
  },
  {
    "mfussenegger/nvim-dap",
    cmd = { "DapContinue", "DapToggleBreakpoint" },
    dependencies = { "rcarriga/nvim-dap-ui",
      "nvim-neotest/nvim-nio",
      "theHamsta/nvim-dap-virtual-text",
      {
        "julianolf/nvim-dap-lldb",
        opts = function()
          return { codelldb_path = vim.fn.stdpath("data") .. "/mason/bin/codelldb" }
        end,
      },
    },
    keys = {
      { "<leader>db", function() require('dap').toggle_breakpoint() end, desc = "Debug: toggle breakpoint" },
      { "<leader>do", function() require('dap').step_over() end,         desc = "Debug: step over" },
      { "<leader>di", function() require('dap').step_into() end,         desc = "Debug: step into" },
      { "<leader>du", function() require('dap').step_out() end,          desc = "Debug: step out" },
      {
        "<leader>dc",
        function()
          local dap = require("dap")
          if require("config.dap.javascript-dap").resume() then
            return
          elseif vim.bo.filetype == "java" then
            require("config.dap.java-dap").launch()
          elseif vim.bo.filetype == "kotlin" then
            require("config.dap.kotlin-dap").launch()
          elseif vim.bo.filetype:match("^javascript") or vim.bo.filetype:match("^typescript") then
            require("config.dap.javascript-dap").launch()
          else
            dap.continue()
          end
        end,
        desc = "Debug: launch / continue",
      },
      {
        "<leader>dq",
        function()
          local dap = require("dap")
          local session = dap.session()
          dap.terminate({ all = true })
          if package.loaded["dapui"] then require("dapui").close() end
          local ok, jd = pcall(require, "config.dap.java-dap")
          if ok then jd.cleanup_terminal(session) end
        end,
        desc = "Debug: stop",
      },
    },
    config = function()
      local dap = require("dap")
      local dapui = require("dapui")


      local ok, jd = pcall(require, "config.dap.java-dap")
      if ok then jd.setup() end
      local okk, kd = pcall(require, "config.dap.kotlin-dap")
      if okk then kd.setup() end
      local okj, jsd = pcall(require, "config.dap.javascript-dap")
      if okj then pcall(jsd.setup) end

      dap.set_log_level("WARN")

      dap.listeners.after.event_initialized["exc-bps"] = function(session)
        if session.config.type == "java" then
          dap.set_exception_breakpoints({ "all" })
        end
      end


      dap.listeners.after.event_processid = dap.listeners.after.event_processid or {}
      dap.listeners.after.event_telemetry = dap.listeners.after.event_telemetry or {}
      dap.listeners.after.event_processid["java-dap-metadata"] = function() end
      dap.listeners.after.event_telemetry["java-dap-metadata"] = function() end

      dapui.setup({
        layouts = {
          {
            elements = {
              { id = "scopes",      size = 0.25 },
              { id = "breakpoints", size = 0.25 },
              { id = "stacks",      size = 0.25 },
              { id = "watches",     size = 0.25 },
            },
            size = 40,
            position = "left",
          },
          {
            elements = {
              { id = "console", size = 1.0 },
            },
            size = 15,
            position = "bottom",
          },
        },
        controls = {
          enabled = true,
          element = "console",
        },
      })

      local function is_java(session)
        return session and session.config and session.config.type == "java"
      end


      dap.listeners.after.event_initialized["dapui_config"] = function(session)
        if not is_java(session) then
          dapui.open()
        end
      end

      local close_dap_ui = function(session)
        pcall(dapui.close)

        if ok and is_java(session) then
          jd.cleanup_terminal(session)
        end
        local okk, kd = pcall(require, "config.dap.kotlin-dap")
        if okk and session and session.config and session.config.type == "kotlin" then
          kd.cleanup_terminal(session)
        end
      end
      dap.listeners.after.event_terminated["java-dap-ui"] = close_dap_ui
      dap.listeners.after.event_exited["java-dap-ui"] = close_dap_ui

      local function follow_console()
        local session = dap.session()
        local buf = session and session.term_buf
        if not buf or not vim.api.nvim_buf_is_valid(buf) then
          return
        end
        local last = vim.api.nvim_buf_line_count(buf)
        for _, win in ipairs(vim.fn.win_findbuf(buf)) do
          pcall(vim.api.nvim_win_set_cursor, win, { last, 0 })
        end
      end

      local function follow_console_soon()
        for _, delay in ipairs({ 100, 300, 800, 2000 }) do
          vim.defer_fn(follow_console, delay)
        end
      end

      dap.listeners.after.event_process["follow-console"] = follow_console_soon
      dap.listeners.after.event_initialized["follow-console"] = follow_console_soon

      require("nvim-dap-virtual-text").setup({
        enabled = true,
        commented = true,
        only_first_definition = true,
        all_references = false,
        highlight_changed_variables = true,
        virt_text_pos = vim.fn.has('nvim-0.10') == 1 and 'inline' or 'eol',
        display_callback = function(variable, _buf, _stackframe, _node, options)
          local value = variable.value:gsub('%s+', ' ')
          if #value > 50 then
            value = value:sub(1, 47) .. '...'
          end
          if options.virt_text_pos == 'inline' then
            return ' = ' .. value
          else
            return variable.name .. ' = ' .. value
          end
        end,
      })

      vim.fn.sign_define("DapBreakpoint", { text = "●", texthl = "DiagnosticOk" })
      vim.fn.sign_define("DapBreakpointCondition", { text = "●", texthl = "DiagnosticOk" })
      vim.fn.sign_define("DapBreakpointRejected", { text = "●", texthl = "DiagnosticError" })
      vim.fn.sign_define("DapLogPoint", { text = "●", texthl = "DiagnosticOk" })
      vim.fn.sign_define("DapStopped", { text = "➜", texthl = "DiagnosticError" })
    end,
  },
  {
    "nvim-neotest/neotest",
    dependencies = {
      "nvim-neotest/nvim-nio",
      "nvim-lua/plenary.nvim",
      { "rcasia/neotest-java", build = ":NeotestJava setup", },
      "marilari88/neotest-vitest",
      "nvim-neotest/neotest-jest",
    },
    cmd = { "Neotest" },
    keys = {
      { "<leader>tr", function() require("neotest").run.run() end,                        desc = "Test: run nearest" },
      { "<leader>tf", function() require("neotest").run.run(vim.fn.expand("%")) end,      desc = "Test: file" },
      { "<leader>tl", function() require("neotest").run.run_last() end,                   desc = "Test: last" },
      { "<leader>td", function() require("neotest").run.run({ strategy = "dap" }) end,    desc = "Test: debug nearest" },
      { "<leader>ts", function() require("neotest").summary.toggle({ enter = true }) end, desc = "Test: summary" },
      { "<leader>to", function() require("neotest").output.open({ enter = true }) end,    desc = "Test: output" },
      { "<leader>tO", function() require("neotest").output_panel.toggle() end,            desc = "Test: output panel" },
      { "<leader>tx", function() require("neotest").run.stop() end,                       desc = "Test: stop" },
    },
    config = function()
      local java_adapter
      do
        local ok_st, st = pcall(require, "spring-tools.neotest")
        if ok_st and st and st.adapter then
          local ok_a, a = pcall(st.adapter, { jvm_args = { "-Dspring.config.additional-location=" } })
          if ok_a then java_adapter = a end
        end
        if not java_adapter then
          java_adapter = require("neotest-java")({
            jvm_args = { "-Dspring.config.additional-location=" },
          })
        end
      end
      local original_is_test_file = java_adapter.is_test_file
      java_adapter.is_test_file = function(file_path)
        if type(file_path) == "string" and not file_path:match("%.java$") then
          return false
        end
        return original_is_test_file(file_path)
      end

      local ok_cov, java_coverage = pcall(require, "config.test.java-coverage")
      if ok_cov then
        java_coverage.setup(java_adapter)
      end

      local adapters = { java_adapter }
      local ok_kotlin, kotlin_adapter = pcall(require, "config.test.neotest-kotlin")
      if ok_kotlin then
        table.insert(adapters, kotlin_adapter)
      end
      local ok_spock, spock_adapter = pcall(require, "config.test.neotest-spock")
      if ok_spock then
        table.insert(adapters, spock_adapter)
      end
      local ok_vitest, vitest_adapter = pcall(function()
        return require("neotest-vitest")({})
      end)
      if not ok_vitest then
        ok_vitest, vitest_adapter = pcall(require, "neotest-vitest")
      end
      if ok_vitest and vitest_adapter then
        table.insert(adapters, vitest_adapter)
      end
      local ok_jest, jest_adapter = pcall(function()
        local function nearest_package_json(path)
          local dir = vim.fs.dirname(path)
          local found = vim.fs.find("package.json", { path = dir, upward = true })[1]
          return found
        end
        local function parse_pkg(path)
          local found = nearest_package_json(path)
          if not found then return nil, nil end
          local f = io.open(found)
          if not f then return nil, vim.fs.dirname(found) end
          local text = f:read("*a")
          f:close()
          local ok, decoded = pcall(vim.json.decode, text or "")
          return (ok and type(decoded) == "table") and decoded or nil, vim.fs.dirname(found)
        end
        local function has_dep(pkg, name)
          if not pkg then return false end
          for _, field in ipairs({ "dependencies", "devDependencies" }) do
            if type(pkg[field]) == "table" and pkg[field][name] ~= nil then return true end
          end
          return false
        end
        local jest_config_markers = {
          "jest.config.js", "jest.config.mjs", "jest.config.ts", "jest.config.mts",
          "jest.config.cjs", "jest.config.cts", "jest.config.json",
        }
        local function has_upward(dir, markers)
          return vim.fs.root(dir, markers) ~= nil
        end
        local adapter = require("neotest-jest")({
          jestCommand = function(path)
            local pkg = parse_pkg(path or "")
            local root = pkg and nearest_package_json(path or "")
            local root_dir = root and vim.fs.dirname(root) or nil
            local has_jest_config = root_dir ~= nil
              and has_upward(root_dir, jest_config_markers)
              and vim.fs.root(root_dir, jest_config_markers) == root_dir
            if has_dep(pkg, "react-scripts") and not has_jest_config and not (pkg and pkg.jest ~= nil) then
              return "npm test -- --watchAll=false"
            end
            return "npx jest"
          end,
          cwd = function(path)
            local _, root = parse_pkg(path or "")
            return root or vim.fn.getcwd()
          end,
        })
        local original_is_test_file = adapter.is_test_file
        adapter.is_test_file = function(file_path)
          if type(file_path) ~= "string" then return false end
          if not file_path:match("%.jsx?$") and not file_path:match("%.tsx?$") then return false end
          local pkg, root = parse_pkg(file_path)
          if not root then return false end
          local has_jest_config = has_upward(vim.fs.dirname(file_path), jest_config_markers)
          local is_jest_project = has_jest_config
            or (pkg ~= nil and pkg.jest ~= nil)
            or has_dep(pkg, "jest") or has_dep(pkg, "@jest/core") or has_dep(pkg, "react-scripts")
          -- Vitest-only project: reject here without delegating upstream.
          -- neotest-jest's dependency probe falls back to $cwd/package.json
          -- and notifies on failure, which errors in neotest's fast-event
          -- async context when cwd is not the project root.
          local vitest_markers = {
            "vitest.config.js", "vitest.config.mjs", "vitest.config.ts", "vitest.config.mts",
            "vitest.config.cjs", "vitest.workspace.js", "vitest.workspace.ts",
          }
          if not is_jest_project
            and (has_dep(pkg, "vitest") or has_upward(vim.fs.dirname(file_path), vitest_markers)) then
            return false
          end
          if not original_is_test_file(file_path) then return false end
          return is_jest_project
        end
        return adapter
      end)
      if ok_jest and jest_adapter then
        table.insert(adapters, jest_adapter)
      end
      require("neotest").setup({
        adapters = adapters,
      })
    end,
  },
  {
    "andythigpen/nvim-coverage",
    dependencies = { "nvim-lua/plenary.nvim" },
    cmd = {
      "Coverage",
      "CoverageLoad",
      "CoverageShow",
      "CoverageHide",
      "CoverageToggle",
      "CoverageClear",
      "CoverageSummary",
      "JavaCoverageStatus",
      "JavaCoverageMethods",
    },
    keys = {
      { "<leader>tv", function() require("config.test.java-coverage").toggle() end,  desc = "Test: toggle coverage" },
      { "<leader>tm", function() require("config.test.java-coverage").methods() end, desc = "Test: coverage per method" },
      { "<leader>tC", function() require("config.test.java-coverage").command() end, desc = "Test: coverage summary" },
    },
    config = function()
      local ok, jc = pcall(require, "config.test.java-coverage")
      if ok then
        jc.setup_plugin()
      else
        require("coverage").setup({
          auto_reload = false,
          summary = {
            window = {
              winblend = 0,
            },
          },
          highlights = {
            summary_normal = { link = "Normal" },
          },
        })
      end
    end,
  },
  {
    "mason-org/mason.nvim",
    build = ":MasonInstall "
        .. table.concat({
          "autotools-language-server",
          "taplo",
          "helm-ls",
          'groovy-language-server',
          "google-java-format",
          "gh-actions-language-server",
          "graphql-language-service-cli",
          "angular-language-server",
          "html-lsp",
          "actionlint",
          "css-lsp",
          "emmet-language-server",
          "eslint-lsp",
          "js-debug-adapter",
          "prettier",
          "prettierd",
          "tailwindcss-language-server",
          "typescript-language-server",
          "basedpyright",
          "bash-language-server",
          "buf",
          "clang-format",
          "clangd",
          "codelldb",
          "docker-compose-language-service",
          "docker-language-server",
          "dockerfile-language-server",
          "drools-lsp",
          "java-debug-adapter",
          "java-test",
          "jdtls",
          "json-lsp",
          "kotlin-debug-adapter",
          "kotlin-language-server",
          "lemminx",
          "lua-language-server",
          "neocmakelsp",
          "shellcheck",
          "shfmt",
          "stylua",
          "terraform-ls",
          "vscode-spring-boot-tools",
        }, " "),
    lazy = true,
    cmd = {
      "Mason",
      "MasonInstall",
      "MasonUninstall",
      "MasonUninstallAll",
      "MasonLog",
    },

    opts = {},
    config = function(_, opts)
      require("mason").setup(opts)
    end,
  },
  {
    "jkeresman01/spring-initializr.nvim",
    dependencies = {
      "nvim-lua/plenary.nvim",
      "MunifTanjim/nui.nvim",
      "dmtrKovalenko/fff.nvim",

    },
    config = function()
      require("spring-initializr").setup()
    end,
    keys = {
      { "<leader>si", "<CMD>SpringInitializr<CR>",      desc = "Spring Initializr" },
      { "<leader>sg", "<CMD>SpringGenerateProject<CR>", desc = "Spring Generate Project" },
    },
  },
  {
    "oclay1st/maven.nvim",
    cmd = { "Maven", "MavenInit", "MavenExec", "MavenFavorites" },
    dependencies = {
      "nvim-lua/plenary.nvim",
    },
    opts = {},
    keys = {
      { "<leader>M",  desc = "+Maven",           mode = { "n", "v" } },
      { "<leader>Mm", "<cmd>Maven<cr>",          desc = "Maven Projects" },
      { "<leader>Mf", "<cmd>MavenFavorites<cr>", desc = "Maven Favorite Commands" },
    },
  },
  {
    "oclay1st/gradle.nvim",
    cmd = { "Gradle", "GradleExec", "GradleInit", "GradleFavorites" },
    dependencies = {
      "nvim-lua/plenary.nvim",
      "MunifTanjim/nui.nvim"
    },
    opts = {},
    keys = {
      { '<leader>Gg', '<cmd>Gradle<cr>',          desc = 'Gradle Projects' },
      { '<leader>Gf', '<cmd>GradleFavorites<cr>', desc = 'Gradle Favorite Commands' }
    },
  },
  {
    "rachartier/tiny-cmdline.nvim",
    event = "VeryLazy",
    config = function()
      local cmdline = require("tiny-cmdline")

      cmdline.setup({
        width = { value = "28%" },
        native_types = {},
        on_reposition = cmdline.adapters.blink,
      })

      local function set_border_hl()
        vim.api.nvim_set_hl(0, "TinyCmdlineBorder", { link = "FloatBorder" })
      end

      set_border_hl()
      vim.api.nvim_create_autocmd("ColorScheme", {
        group = vim.api.nvim_create_augroup("TinyCmdlineBorder", { clear = true }),
        callback = set_border_hl,
      })
    end,
  },
  {
    "MunifTanjim/nui.nvim",
    lazy = true,
  },
  -- {
  --   "FylerOrg/fyler.nvim",
  --   dependencies = { "nvim-tree/nvim-web-devicons" },
  --   cmd = { "Fyler" },
  --   opts = {
  --     kind = "split_left_most",
  --     integrations = { icon = "nvim_web_devicons" },
  --     extensions = { trash = { enabled = true }, watcher = { enabled = true } },
  --     mappings = {
  --       n = {
  --         ["q"] = { action = "close", desc = "Close finder" },
  --       },
  --     },
  --     ui = {
  --       hidden_items = {
  --         switches = {},
  --       },
  --     },
  --   },
  --   config = function(_, opts)
  --     local devicons = require("nvim-web-devicons")
  --     local orig_get_icon = devicons.get_icon
  --
  --     local kind_icons = {
  --       class      = { glyph = "\u{f1b2}", hl = "JavaKindClass" },
  --       interface  = { glyph = "\u{f12e}", hl = "JavaKindInterface" },
  --       record     = { glyph = "\u{f192}", hl = "JavaKindRecord" },
  --       enum       = { glyph = "\u{f009}", hl = "JavaKindEnum" },
  --       annotation = { glyph = "\u{f1fa}", hl = "JavaKindAnnotation" },
  --       exception  = { glyph = "\u{f0e7}", hl = "JavaKindException" },
  --     }
  --
  --     local function define_hl()
  --       vim.api.nvim_set_hl(0, "JavaKindClass", { fg = "#4fc1e9" })
  --       vim.api.nvim_set_hl(0, "JavaKindInterface", { fg = "#62b543" })
  --       vim.api.nvim_set_hl(0, "JavaKindRecord", { fg = "#f0d63c" })
  --       vim.api.nvim_set_hl(0, "JavaKindEnum", { fg = "#ef6f5a" })
  --       vim.api.nvim_set_hl(0, "JavaKindAnnotation", { fg = "#b07ad9" })
  --       vim.api.nvim_set_hl(0, "JavaKindException", { fg = "#f0b429" })
  --     end
  --     define_hl()
  --     vim.api.nvim_create_autocmd("ColorScheme", { callback = define_hl })
  --
  --     local skip_dirs = {
  --       [".git"] = true,
  --       [".idea"] = true,
  --       [".gradle"] = true,
  --       target = true,
  --       build = true,
  --       node_modules = true,
  --     }
  --
  --     local kind_cache = {}
  --     local index = {}
  --     local index_time = 0
  --
  --     local function now_ms() return vim.uv.hrtime() / 1e6 end
  --
  --     local function rebuild_index()
  --       index = {}
  --       index_time = now_ms()
  --       local root = vim.fn.getcwd()
  --       for path, type in vim.fs.dir(root, {
  --         depth = 15,
  --         skip = function(dir) return not skip_dirs[vim.fs.basename(dir)] end,
  --       }) do
  --         if type == "file" and (path:match("%.java$") or path:match("%.kt$")) then
  --           local base = vim.fs.basename(path)
  --           index[base] = index[base] or (root .. "/" .. path)
  --         end
  --       end
  --     end
  --
  --     local function resolve(name)
  --       if index[name] then return index[name] end
  --       if now_ms() - index_time > 3000 then rebuild_index() end
  --       return index[name]
  --     end
  --
  --     local kws = { "class", "interface", "enum", "record" }
  --
  --     local kt_rules = {
  --       { "annotation", "annotation%s+class" },
  --       { "enum",       "enum%s+class" },
  --       { "record",     "data%s+class" },
  --       { "record",     "value%s+class" },
  --       { "interface",  "interface" },
  --       { "class",      "class" },
  --       { "class",      "object" },
  --     }
  --
  --     local function kotlin_kind(line)
  --       for _, r in ipairs(kt_rules) do
  --         if line:find("^%s*[%w%s]-%f[%w]" .. r[2] .. "%s+%u") then return r[1] end
  --       end
  --     end
  --
  --     local function get_kind(path)
  --       if kind_cache[path] ~= nil then return kind_cache[path] or nil end
  --       local result = false
  --       local fname = vim.fs.basename(path)
  --       local is_kt = fname:match("%.kt$") ~= nil
  --       local f = io.open(path, "r")
  --       if f then
  --         for _ = 1, 120 do
  --           local line = f:read("*l")
  --           if not line then break end
  --
  --           local k
  --           if is_kt then
  --             k = kotlin_kind(line)
  --           elseif line:find("^%s*[%w%s]-@interface%s+%u") then
  --             k = "annotation"
  --           else
  --             for _, kw in ipairs(kws) do
  --               if line:find("^%s*[%w%s]-%f[%w]" .. kw .. "%s+%u") then
  --                 k = kw
  --                 break
  --               end
  --             end
  --           end
  --
  --           if k then
  --             if k == "class" and (
  --                   fname:match("Exception%.%a+$") or fname:match("Error%.%a+$")
  --                   or line:find("extends%s+[%w_%.]*Exception")
  --                   or line:find("extends%s+[%w_%.]*Error")
  --                   or line:find("extends%s+[%w_%.]*Throwable")
  --                   or (is_kt and (
  --                     line:find("%)%s*:%s*[%w_%.]*Exception")
  --                     or line:find("%)%s*:%s*[%w_%.]*Error")
  --                     or line:find("%)%s*:%s*[%w_%.]*Throwable")
  --                     or line:find("class%s+[%w_]+%s*:%s*[%w_%.]*Exception")
  --                     or line:find("class%s+[%w_]+%s*:%s*[%w_%.]*Error")
  --                     or line:find("class%s+[%w_]+%s*:%s*[%w_%.]*Throwable")
  --                   ))
  --                 ) then
  --               k = "exception"
  --             end
  --             result = k
  --             break
  --           end
  --         end
  --         f:close()
  --       end
  --       kind_cache[path] = result
  --       return result or nil
  --     end
  --
  --     devicons.get_icon = function(name, ext, o)
  --       local icon, hl = orig_get_icon(name, ext, o)
  --       if type(name) == "string" and (name:match("%.java$") or name:match("%.kt$")) then
  --         local path = resolve(name)
  --         local ki = path and kind_icons[get_kind(path) or ""]
  --         if ki then return ki.glyph, ki.hl end
  --       end
  --       return icon, hl
  --     end
  --
  --     vim.api.nvim_create_autocmd("BufWritePost", {
  --       pattern = { "*.java", "*.kt" },
  --       callback = function(a) kind_cache[vim.fn.fnamemodify(a.file, ":p")] = nil end,
  --     })
  --
  --     local function is_fyler_buf(buf)
  --       local ft = (vim.bo[buf].filetype or ""):lower()
  --       local name = vim.api.nvim_buf_get_name(buf):lower()
  --       return ft:find("fyler", 1, true) ~= nil or name:find("fyler", 1, true) ~= nil
  --     end
  --
  --     local function on_folder_line(buf, row)
  --       local extmarks = vim.api.nvim_buf_get_extmarks(
  --         buf, -1, { row, 0 }, { row, -1 }, { details = true }
  --       )
  --       for _, m in ipairs(extmarks) do
  --         local hl = m[4] and m[4].hl_group
  --         if type(hl) == "string" then
  --           local l = hl:lower()
  --           if l:find("director", 1, true) or l:find("folder", 1, true) then
  --             return true
  --           end
  --         end
  --       end
  --       return false
  --     end
  --
  --     local function map_o(buf)
  --       if vim.b[buf].fyler_o_mapped then return end
  --       vim.b[buf].fyler_o_mapped = true
  --       vim.keymap.set("n", "o", function()
  --         local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  --         vim.api.nvim_feedkeys(vim.keycode("o"), "n", false)
  --         if on_folder_line(buf, row) then
  --           vim.api.nvim_feedkeys(vim.keycode("<Tab>"), "m", false)
  --         end
  --       end, { buffer = buf, desc = "Fyler: new line (indented inside folders)" })
  --     end
  --
  --     vim.api.nvim_create_autocmd({ "FileType", "BufWinEnter" }, {
  --       callback = function(a)
  --         if is_fyler_buf(a.buf) then map_o(a.buf) end
  --       end,
  --     })
  --     local sev = vim.diagnostic.severity
  --     local diag_icons = {
  --       [sev.ERROR] = { "\u{f057}", "DiagnosticError" },
  --       [sev.WARN]  = { "\u{f071}", "DiagnosticWarn" },
  --       [sev.INFO]  = { "\u{f05a}", "DiagnosticInfo" },
  --       [sev.HINT]  = { "\u{f0eb}", "DiagnosticHint" },
  --     }
  --     local diag_by_name = {}
  --     local diag_dirty = true
  --
  --     local function rebuild_diags()
  --       diag_by_name = {}
  --       for _, d in ipairs(vim.diagnostic.get()) do
  --         local fname = vim.fs.basename(vim.api.nvim_buf_get_name(d.bufnr))
  --         if fname ~= "" then
  --           local e = diag_by_name[fname] or { 0, 0, 0, 0 }
  --           e[d.severity] = e[d.severity] + 1
  --           diag_by_name[fname] = e
  --         end
  --       end
  --       diag_dirty = false
  --     end
  --
  --     vim.api.nvim_create_autocmd("DiagnosticChanged", {
  --       callback = function()
  --         diag_dirty = true
  --         vim.schedule(function()
  --           for _, win in ipairs(vim.api.nvim_list_wins()) do
  --             if is_fyler_buf(vim.api.nvim_win_get_buf(win)) then
  --               pcall(vim.api.nvim__redraw, { win = win, valid = false })
  --             end
  --           end
  --         end)
  --       end,
  --     })
  --
  --     local ns = vim.api.nvim_create_namespace("fyler_diagnostics")
  --     vim.api.nvim_set_decoration_provider(ns, {
  --       on_win = function(_, _, buf)
  --         if not is_fyler_buf(buf) then return false end
  --         if diag_dirty then rebuild_diags() end
  --         return true
  --       end,
  --       on_line = function(_, _, buf, row)
  --         local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
  --         if not line then return end
  --
  --         for tok in line:gmatch("%S+") do
  --           local e = diag_by_name[tok]
  --           if e then
  --             local chunks = {}
  --             for s = 1, 4 do
  --               if e[s] > 0 then
  --                 local ic = diag_icons[s]
  --                 chunks[#chunks + 1] = { " " .. ic[1] .. " " .. e[s], ic[2] }
  --               end
  --             end
  --             if #chunks > 0 then
  --               vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
  --                 virt_text = chunks,
  --                 virt_text_pos = "eol",
  --                 ephemeral = true,
  --               })
  --             end
  --             break
  --           end
  --         end
  --       end,
  --     })
  --
  --     require("fyler").setup(opts)
  --
  --     require("fyler.input").get_confirmation = function(_, _, callback)
  --       vim.schedule(function() callback(true) end)
  --     end
  --   end,
  -- },
  {
    dir = vim.fn.stdpath("config") .. "/vendor/spring-tools.nvim",
    name = "spring-tools.nvim",
    opts = {
      workspace_filter = true,
      sidebar = {
        width = 60,
      },
    },
    config = function(_, opts)
      require("spring-tools").setup(opts)
    end,
    keys = {
      { "<leader>st", "<cmd>SpringTools<CR>",     desc = "Spring Tools" },
      { "<leader>sc", "<cmd>SpringConfig<CR>",    desc = "Spring Configs" },
      { "<leader>sT", "<cmd>SpringTest<CR>",      desc = "Spring Tests" },
      { "<leader>sb", "<cmd>SpringBeans<CR>",     desc = "Spring Beans" },
      { "<leader>se", "<cmd>SpringEndpoints<CR>", desc = "Spring Endpoints" },
      { "<leader>sa", "<cmd>SpringActuator<CR>",  desc = "Spring Actuator Live" },
      { "<leader>sD", "<cmd>SpringDoctor<CR>",    desc = "Spring Doctor" },
      { "<leader>sP", "<cmd>SpringData<CR>",      desc = "Spring Persistence" },
    },
  },
  {
    "nvim-telescope/telescope.nvim",
    cmd = "Telescope",
    keys = {
      { "<leader>mv", function() require("config.homemade.mvn_search").search() end, desc = "Maven search" },
      { "<leader>gs", function() require("gh_actions").search() end,                 desc = "GitHub Actions search" },
    },
    tag = "v0.2.0",
    dependencies = { "nvim-lua/plenary.nvim" },
  },
  {
    url = "https://gitlab.com/schrieveslaach/sonarlint.nvim",
    name = "sonarlint.nvim",
    lazy = true,
    config = function()
      if not vim.g.sonarlint_attach_guard then
        vim.g.sonarlint_attach_guard = true
        local orig_attach = vim.lsp.buf_attach_client
        vim.lsp.buf_attach_client = function(bufnr, client_id, ...)
          local client = vim.lsp.get_client_by_id(client_id)
          if client and client.name == "sonarlint.nvim" and vim.api.nvim_buf_is_valid(bufnr) then
            local name = vim.api.nvim_buf_get_name(bufnr)
            if vim.bo[bufnr].buftype ~= "" or name == "" or name:match("^%a[%w+.-]*://") then
              return false
            end
          end
          return orig_attach(bufnr, client_id, ...)
        end
      end

      local analyzers = vim.fn.stdpath("data") .. "/mason/share/sonarlint-analyzers/"
      local cmd = {
        vim.fn.stdpath("data") .. "/mason/bin/sonarlint-language-server",
        "-stdio",
        "-analyzers",
      }
      for _, jar in ipairs({
        "sonarjava.jar",
        "sonarjavasymbolicexecution.jar",
        "sonarxml.jar",
        "sonartext.jar",
      }) do
        cmd[#cmd + 1] = analyzers .. jar
      end

      require("sonarlint").setup({
        server = {
          cmd = cmd,
          capabilities = require("blink.cmp").get_lsp_capabilities(),
          settings = {
            sonarlint = {
              rules = {
                -- example: silence the "complete the TODO" rule
                ["java:S1135"] = { level = "off" },
                ["java:S1186"] = { level = "off" }
              },
            },
          },
        },
        filetypes = { "java", "xml" },
      })
    end,
  },
  {
    "kristijanhusak/vim-dadbod-ui",
    dependencies = {
      { "tpope/vim-dadbod",                     ft = { "sql", "mysql", "plsql" } },
      { "kristijanhusak/vim-dadbod-completion", ft = { "sql", "mysql", "plsql" }, lazy = true },
    },
    cmd = {
      "DBUI",
      "DBUIToggle",
      "DBUIAddConnection",
      "DBUIFindBuffer",
    },
    init = function()
      vim.g.db_ui_use_nerd_fonts = 1
    end,
  },
  {
    "christoomey/vim-tmux-navigator",
    cmd = {
      "TmuxNavigateLeft",
      "TmuxNavigateDown",
      "TmuxNavigateUp",
      "TmuxNavigateRight",
      "TmuxNavigatePrevious",
      "TmuxNavigatorProcessList",
    },
    keys = {
      { "<c-h>",  "<cmd><C-U>TmuxNavigateLeft<cr>" },
      { "<c-j>",  "<cmd><C-U>TmuxNavigateDown<cr>" },
      { "<c-k>",  "<cmd><C-U>TmuxNavigateUp<cr>" },
      { "<c-l>",  "<cmd><C-U>TmuxNavigateRight<cr>" },
      { "<c-\\>", "<cmd><C-U>TmuxNavigatePrevious<cr>" },
    },
  },
  {
    "folke/which-key.nvim",
    event = "VeryLazy",
    opts = {
    },
  },

  {
    'axonde/delombok.nvim',
    keys = {
      { '<leader>dl', desc = 'Delombok File/Selection' },
    },
    opts = {
      split = 'vsplit',
      keymaps = {
        delombok_file = '<leader>dl',
        delombok_range = '<leader>dl',
      },
    },
  },
  {
    "sindrets/diffview.nvim",
    cmd = {
      "DiffviewOpen",
      "DiffviewClose",
      "DiffviewToggleFiles",
      "DiffviewFocusFiles",
      "DiffviewRefresh",
      "DiffviewFileHistory",
    },
    keys = {
      {
        "<leader>df",
        function()
          if next(require("diffview.lib").views) == nil then
            vim.cmd("DiffviewOpen")
          else
            vim.cmd("DiffviewClose")
          end
        end,
        desc = "Diffview: toggle",
      },
      { "<leader>dvf", "<cmd>DiffviewFileHistory %<cr>", desc = "Diffview: file history" },
      { "<leader>dvb", "<cmd>DiffviewFileHistory<cr>",   desc = "Diffview: branch history" },
    },
    dependencies = { "nvim-lua/plenary.nvim" },
    opts = {
      view = {
        default = { winbar_info = true },
        merge_tool = { winbar_info = true },
        file_history = { winbar_info = true },
      },
      hooks = {
        diff_buf_win_enter = function(_, winid, ctx)
          if not (ctx and ctx.layout_name and ctx.layout_name:match("^diff2_")) then
            return
          end

          local label = ctx.symbol == "a" and "BEFORE" or ctx.symbol == "b" and "AFTER"
          if not label then
            return
          end

          local title = (vim.wo[winid].winbar or ""):gsub("^%s+", "")
          vim.wo[winid].winbar = title ~= "" and (" " .. label .. "  " .. title) or (" " .. label)
        end,
      },
    },
  },
  {
    "3rd/image.nvim",
    lazy = true,
    opts = {
      backend = "ueberzug",
      integrations = {
        markdown = {
          enabled = true,
          filetypes = { "markdown" },
        },
      },
    },
  },
  {
    "HakonHarnes/img-clip.nvim",
    keys = {
      { "<leader>p", "<cmd>PasteImage<cr>", desc = "Paste image from clipboard" },
    },
    opts = {
      default = {
        dir_path = "assets",
        prompt_for_file_name = true,
        file_type = "png",
        template = "$FILE_PATH",
      },
    },
  },


}
