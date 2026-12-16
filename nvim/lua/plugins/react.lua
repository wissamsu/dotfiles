-- React / JSX editing helpers. All specs are filetype- or key-lazy: nothing
-- here loads for Java/Kotlin/Spring buffers or at startup.
local js_ft = {
  "javascript",
  "javascriptreact",
  "typescript",
  "typescriptreact",
}

return {
  {
    -- Auto-close and rename paired JSX/HTML tags (<div> <-> </div>,respecting </>).
    "windwp/nvim-ts-autotag",
    ft = vim.list_extend(vim.deepcopy(js_ft), { "html", "htmlangular", "vue", "xml" }),
    opts = {},
  },
  {
    -- Split/join JSX props and elements. Key-lazy only.
    "Wansmer/treesj",
    keys = {
      {
        "<leader>jj",
        function() require("treesj").toggle() end,
        ft = js_ft,
        desc = "Treesj: split/join JSX or props",
      },
    },
    opts = {
      use_default_keymaps = false,
    },
  },
  {
    -- Tailwind class colors/hover/conceal. Self-gates: it only hooks the
    -- tailwindcss LSP client, which (see config.lsp.tailwind) only attaches
    -- in real Tailwind projects. Inert elsewhere; hover left to pretty_hover.
    "luckasRanarison/tailwind-tools.nvim",
    ft = vim.list_extend(vim.deepcopy(js_ft), { "html", "htmlangular", "css", "scss", "less", "vue" }),
    dependencies = { "nvim-treesitter/nvim-treesitter" },
    opts = {
      document = {
        hover = false,
        color_preview = { enabled = true },
      },
    },
  },
}
