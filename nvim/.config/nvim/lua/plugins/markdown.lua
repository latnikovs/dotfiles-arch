-- markdownlint-cli2 only reads a config file sitting in the linting process's
-- working directory -- it never walks upward -- and nvim-lint pipes the buffer
-- over stdin, so there is no file path to discover a config from either. The
-- global rules therefore have to be passed explicitly. The path is the symlink
-- bootstrap/install.sh creates; when that has not run yet, prepending nothing
-- leaves LazyVim's stock behaviour rather than failing every lint with ENOENT.
local config = vim.fn.expand("~/.markdownlint-cli2.yaml")

return {
  -- The markdown extra's browser preview (<leader>cp) is unmaintained, and its
  -- build step fetches an x86_64-only server. render-markdown.nvim
  -- (<leader>um) renders in the buffer instead.
  { "iamcco/markdown-preview.nvim", enabled = false },
  {
    "mfussenegger/nvim-lint",
    opts = {
      -- No markdownlint while editing: it flags notes (tab-indented lists,
      -- blank lines) as errors. Run markdownlint-cli2 by hand on docs instead.
      linters_by_ft = { markdown = {} },
      linters = {
        ["markdownlint-cli2"] = {
          prepend_args = vim.fn.filereadable(config) == 1 and { "--config", config } or {},
        },
      },
    },
  },
}
