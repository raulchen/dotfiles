-- Settings for each LSP server.
local server_settings = {
  basedpyright = {
    -- Use ruff to organize imports.
    disableOrganizeImports = true,
    basedpyright = {
      analysis = {
        -- NOTE: `typeCheckingMode` and `diagnosticSeverityOverrides` doesn't seem to
        -- work on projects with a local pyrightconfig.json file
        --
        -- Use a less-strict type checking mode.
        typeCheckingMode = "standard",
        autoSearchPaths = true,
        useLibraryCodeForTypes = true,
        diagnosticMode = "openFilesOnly",
        diagnosticSeverityOverrides = {
          -- Ignores "Variable not allowed in type expression".
          reportInvalidTypeForm = false,
        },
      },
    },
  },
  lua_ls = {
    Lua = {
      format = {
        enable = true,
        defaultConfig = {
          indent_style = "space",
          indent_size = "2",
          align_array_table = "false",
          align_continuous_assign_statement = "false",
          align_continuous_rect_table_field = "false",
          align_continuous_inline_comment = "false",
          align_if_branch = "false",
          align_call_args = "false",
        },
      },
    },
  },
}

local function setup_lsp_basics()
  vim.lsp.log.set_level("warn")

  local float_win_opts = { border = 'single' }

  -- Global mappings.
  -- See `:help vim.diagnostic.*` for documentation on any of the below functions
  local keymap = vim.keymap.set
  keymap('n', '<leader>cx', function() vim.diagnostic.open_float(float_win_opts) end,
    { desc = "Show diagnostics in a floating window." })
  keymap('n', '<leader>cX', vim.diagnostic.setqflist, { desc = "Show all diagnostics" })

  keymap('n', '[d', function() vim.diagnostic.jump({ count = -1, float = false }) end,
    { desc = "Go to previous diagnostic" })
  keymap('n', ']d', function() vim.diagnostic.jump({ count = 1, float = false }) end, { desc = "Go to next diagnostic" })

  -- Enable inlay hints by default.
  vim.lsp.inlay_hint.enable(true)
  Snacks.toggle.inlay_hints():map('<leader>cH')

  -- Buffer local mappings.
  local on_attach = function(ev)
    local client = vim.lsp.get_client_by_id(ev.data.client_id)
    if client ~= nil and client.name == "clangd" then
      -- Like "a.vim", use command "A" for switching between source/header files.
      vim.api.nvim_buf_create_user_command(ev.buf, 'A', "LspClangdSwitchSourceHeader", { nargs = 0 })
    end

    -- Enable completion triggered by <c-x><c-o>
    vim.bo[ev.buf].omnifunc = 'v:lua.vim.lsp.omnifunc'

    -- Mappings.
    local function map(mode, key, cmd, desc)
      local opts = { buffer = ev.buf, desc = desc }
      vim.keymap.set(mode, key, cmd, opts)
    end

    local wk = require("which-key")
    local win_picker = require("core.window_picker")

    -- Resolve an LSP location, then ask where to put it. `on_list` keeps the
    -- request anchored to this buffer and cursor; picking a window first would
    -- move them. Multiple hits open the first — use the lowercase mappings when
    -- you want to browse the set.
    local function goto_picked(request)
      return function()
        request({
          on_list = function(list)
            local items = list.items or {}
            if #items == 0 then
              vim.notify("No location found", vim.log.levels.WARN, { title = "LSP" })
              return
            end
            local target = win_picker.pick()
            if not target then return end
            local item = items[1]
            win_picker.open_file(target, item.filename, item.lnum, (item.col or 1) - 1)
            if #items > 1 then
              vim.notify(("%d locations, opened the first"):format(#items),
                vim.log.levels.INFO, { title = "LSP" })
            end
          end,
        })
      end
    end

    wk.add({
      buffer = ev.buf,
      { 'gr', name = 'LSP' },
    })

    local has_picker, picker = pcall(require, "snacks.picker")

    local lsp_references = function()
      vim.notify("Finding references…", vim.log.levels.INFO, {
        title = "LSP",
        icon = "",
      })
      if picker then
        picker.lsp_references()
      else
        vim.lsp.buf.references()
      end
    end

    -- See `:help vim.lsp.*` for documentation on any of the below functions
    if has_picker then
      map('n', 'gd', picker.lsp_definitions, "Go to definition")
      map('n', 'grr', lsp_references, "Search references")
      map('n', '<leader>cd', picker.lsp_declarations, "Go to declaration")
      map('n', '<leader>ci', picker.lsp_implementations, "Go to implementation")
      map('n', 'gri', picker.lsp_implementations, "Go to implementation")
      map('n', '<leader>ct', picker.lsp_type_definitions, "Go to type definition")
      map('n', '<leader>cs', picker.lsp_symbols, "Search LSP symbols")
      map('n', '<leader>cS', picker.lsp_workspace_symbols, "Search LSP symbols in workspace")
    else
      map('n', 'gd', vim.lsp.buf.definition, "Go to definition")
      map('n', 'grr', lsp_references, "Search references")
      map('n', '<leader>cd', vim.lsp.buf.declaration, "Go to declaration")
      map('n', '<leader>ci', vim.lsp.buf.implementation, "Go to implementation")
      map('n', 'gri', vim.lsp.buf.implementation, "Go to implementation")
      map('n', '<leader>ct', vim.lsp.buf.type_definition, "Go to type definition")
      map('n', '<leader>cs', vim.lsp.buf.document_symbol, "Search LSP symbols")
      map('n', '<leader>cS', vim.lsp.buf.workspace_symbol, "Search LSP symbols in workspace")
    end
    map('n', 'gD', goto_picked(vim.lsp.buf.definition), "Definition in picked window")
    map('n', '<leader>cD', goto_picked(vim.lsp.buf.declaration), "Declaration in picked window")
    map('n', '<leader>cI', goto_picked(vim.lsp.buf.implementation), "Implementation in picked window")
    map('n', '<leader>cT', goto_picked(vim.lsp.buf.type_definition), "Type definition in picked window")

    map('n', 'K', function() vim.lsp.buf.hover(float_win_opts) end, "Display hover information")
    map('i', '<C-k>', function() vim.lsp.buf.signature_help(float_win_opts) end, "Show signature")

    map('n', '<leader>cr', vim.lsp.buf.rename, "Rename symbol under cursor")
    map('n', 'grn', vim.lsp.buf.rename, "Rename symbol under cursor")
    map('n', '<leader>ca', vim.lsp.buf.code_action, "Code action")
    map('n', 'gra', vim.lsp.buf.code_action, "Code action")

    wk.add({
      buffer = ev.buf,
      { "<leader>cw", name = "workspace" },
    })
    map('n', '<leader>cwa', vim.lsp.buf.add_workspace_folder, "Add workspace folder")
    map('n', '<leader>cwr', vim.lsp.buf.remove_workspace_folder, "Remove workspace folder")
    map('n', '<leader>cwl', function()
      print(vim.inspect(vim.lsp.buf.list_workspace_folders()))
    end, "List workspace folders")
  end
  vim.api.nvim_create_autocmd('LspAttach', {
    group = vim.api.nvim_create_augroup('UserLspConfig', {}),
    callback = on_attach,
  })
end

local function setup_lsp_servers()
  local mason_lspconfig = require('mason-lspconfig')
  local installed_servers = mason_lspconfig.get_installed_servers()
  local capabilities = require('blink.cmp').get_lsp_capabilities()
  for _, server in ipairs(installed_servers) do
    local config = {
      capabilities = capabilities,
      settings = server_settings[server],
      restart = 'off',
      root_dir = function(bufnr, cb)
        -- vim.uri.from_buf replaced vim.uri_from_bufnr in Nvim 0.13; fall
        -- back for 0.12.
        local uri = vim.fn.has('nvim-0.13') == 1 and vim.uri.from_buf(bufnr)
          or vim.uri_from_bufnr(bufnr)
        -- Disable LSP for non-file buffers.
        if not uri:match('^file://') then
          return
        end
        -- Detect the root directory based on the server's default root markers.
        local default_config = vim.lsp.config[server]
        local root_markers = default_config.root_markers
        if root_markers == nil then
          root_markers = { '.git' }
        end
        local root = vim.fs.root(bufnr, root_markers)
        cb(root)
      end
    }

    vim.lsp.config(server, config)
    vim.lsp.enable(server)
  end
end

local lspconfig = {
  'neovim/nvim-lspconfig',
  event = { "BufReadPre", "BufNewFile" },
  config = function()
    setup_lsp_basics()
    setup_lsp_servers()
  end,
  dependencies = {
    "saghen/blink.cmp",
    "mason-org/mason-lspconfig.nvim",
  },
}

local lazydev = {
  "folke/lazydev.nvim",
  ft = "lua",
  opts = {
    library = {
      "~/.hammerspoon/Spoons/EmmyLua.spoon/annotations",
    },
  },
}

local tiny_inline_diagnostic = {
  "rachartier/tiny-inline-diagnostic.nvim",
  event = "LspAttach",
  priority = 1000, -- needs to be loaded in first
  config = function()
    vim.diagnostic.config({
      -- Disable signs.
      signs = false,
      virtual_text = {
        -- Disable messages, only show markers.
        format = function(_) return "" end,
        prefix = "󰊠",
        spacing = 0,
      },
    })
    require('tiny-inline-diagnostic').setup({
      preset = "ghost",
      options = {
        multiple_diag_under_cursor = true,
        virt_texts = {
          priority = 9999,
        },
      },
    })
  end,
}

if os.getenv("NVIM_DEV") == "0" then
  return {}
end

return {
  lspconfig,
  lazydev,
  tiny_inline_diagnostic,
}
