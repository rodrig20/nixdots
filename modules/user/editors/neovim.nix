# Neovim: telescope + treesitter + LSP (nil, lua), neo-tree, nvim-cmp, Stylix themed.
{ config, pkgs, lib, ... }:

let
  cfg = config.userSettings.programs.neovim;
in
{
  options.userSettings.programs.neovim.enable = lib.mkEnableOption "neovim editor";

  config = lib.mkIf cfg.enable {
    programs.neovim = {
      enable = true;

      defaultEditor = false;

      plugins = with pkgs.vimPlugins; [
        plenary-nvim
        nvim-web-devicons
        telescope-nvim
        neo-tree-nvim
        nvim-lspconfig
        nvim-cmp
        cmp-nvim-lsp
        cmp-buffer
        cmp-path
        luasnip
        cmp_luasnip
        (nvim-treesitter.withPlugins (p: [
          p.bash
          p.json
          p.lua
          p.markdown
          p.markdown_inline
          p.nix
          p.python
          p.rust
          p.toml
          p.vim
          p.vimdoc
          p.yaml
        ]))
      ];

      # Language servers + finder backend + nix formatter on nvim's PATH.
      extraPackages = with pkgs; [
        nil
        lua-language-server
        alejandra
        fd
        pyright
        rust-analyzer
        typescript-language-server
        bash-language-server
        yaml-language-server
        vscode-json-languageserver
      ];

      initLua = ''
        -- Leader first (before any plugin/keymap setup).
        vim.g.mapleader = " "
        vim.g.maplocalleader = " "

        -- Options.
        local o = vim.opt
        o.number = true
        o.relativenumber = true
        o.signcolumn = "yes"
        o.cursorline = true
        o.scrolloff = 8
        o.sidescrolloff = 8
        o.wrap = false
        o.tabstop = 2
        o.shiftwidth = 2
        o.expandtab = true
        o.smartindent = true
        o.ignorecase = true
        o.smartcase = true
        o.hlsearch = true
        o.incsearch = true
        o.undofile = true
        o.swapfile = false
        o.backup = false
        o.updatetime = 250
        o.timeoutlen = 400
        o.completeopt = { "menu", "menuone", "noselect" }
        o.termguicolors = true
        o.clipboard = "unnamedplus" -- wl-clipboard: yank goes to Wayland clipboard
        o.splitright = true
        o.splitbelow = true

        -- Highlight on yank.
        vim.api.nvim_create_autocmd("TextYankPost", {
          desc = "Highlight on yank",
          group = vim.api.nvim_create_augroup("yank-highlight", { clear = true }),
          callback = function() vim.hl.on_yank() end,
        })

        -- Clear search highlight with <Esc><Esc>.
        vim.keymap.set("n", "<Esc><Esc>", "<cmd>nohlsearch<CR>", { desc = "Clear search highlight" })

        -- Neo-tree (explorador de ficheiros, tipo sidebar do VS Code).
        require("neo-tree").setup({
          close_if_last_window = false,
          popup_border_style = "rounded",
          enable_git_status = true,
          enable_diagnostics = true,
          default_component_configs = {
            container = { enable_character_fade = true },
            indent = {
              indent_size = 2,
              padding = 1,
              with_markers = true,
              indent_marker = "│",
              last_indent_marker = "└",
              highlight = "NeoTreeIndentMarker",
            },
            icon = {
              folder_closed = "",
              folder_open = "",
              folder_empty = "",
              default = "*",
            },
            modification = { show = true },
            git_status = {
              symbols = {
                added = "✚",
                modified = "",
                deleted = "✖",
                renamed = "",
                untracked = "★",
              },
            },
          },
          window = {
            position = "left",
            width = 30,
            mappings = {
              ["<2-LeftMouse>"] = "open",
              ["<cr>"] = "open",
              ["C"] = "close_node",
              ["z"] = "close_all_nodes",
              ["R"] = "refresh",
              ["a"] = "add",
              ["d"] = "delete",
              ["r"] = "rename",
              ["y"] = "copy_to_clipboard",
              ["x"] = "cut_to_clipboard",
              ["p"] = "paste_from_clipboard",
              ["c"] = "copy",
              ["m"] = "move",
              ["q"] = "close_window",
              ["?"] = "show_help",
            },
          },
          filesystem = {
            filtered_items = { visible = false, hide_dotfiles = true, hide_gitignored = true },
            follow_current_file = { enabled = true },
            hijack_netrw_behavior = "open_default",
          },
        })
        vim.keymap.set("n", "<leader>n", "<cmd>Neotree toggle<CR>", { desc = "Explorador de ficheiros" })

        -- Telescope.
        local telescope = require("telescope")
        telescope.setup({
          defaults = {
            layout_strategy = "horizontal",
            layout_config = { prompt_position = "top" },
            sorting_strategy = "ascending",
          },
        })
        local builtin = require("telescope.builtin")
        vim.keymap.set("n", "<leader>ff", builtin.find_files, { desc = "Find files" })
        vim.keymap.set("n", "<leader>fg", builtin.live_grep, { desc = "Live grep (ripgrep)" })
        vim.keymap.set("n", "<leader>fb", builtin.buffers, { desc = "Open buffers" })
        vim.keymap.set("n", "<leader>fh", builtin.help_tags, { desc = "Help tags" })
        vim.keymap.set("n", "<leader>fd", builtin.diagnostics, { desc = "Diagnostics list" })

        -- Treesitter (grammars come from Nix, no :TSInstall needed).
        -- Works with both the legacy configs module and the 1.x rewrite.
        local ok_ts, ts_configs = pcall(require, "nvim-treesitter.configs")
        if ok_ts and ts_configs.setup then
          ts_configs.setup({
            highlight = { enable = true },
            indent = { enable = true },
          })
        else
          vim.api.nvim_create_autocmd("FileType", {
            desc = "Start treesitter highlighting",
            group = vim.api.nvim_create_augroup("treesitter-start", { clear = true }),
            callback = function() pcall(vim.treesitter.start) end,
          })
        end

        -- Autocompletar (IntelliSense estilo VS Code).
        local cmp = require("cmp")
        local luasnip = require("luasnip")

        cmp.setup({
          snippet = {
            expand = function(args) luasnip.lsp_expand(args.body) end,
          },
          mapping = cmp.mapping.preset.insert({
            ["<C-Space>"] = cmp.mapping.complete(),
            ["<CR>"] = cmp.mapping.confirm({ select = true }),
            ["<Tab>"] = cmp.mapping(function(fallback)
              if cmp.visible() then cmp.select_next_item()
              elseif luasnip.expand_or_jumpable() then luasnip.expand_or_jump()
              else fallback() end
            end, { "i", "s" }),
            ["<S-Tab>"] = cmp.mapping(function(fallback)
              if cmp.visible() then cmp.select_prev_item()
              elseif luasnip.jumpable(-1) then luasnip.jump(-1)
              else fallback() end
            end, { "i", "s" }),
          }),
          sources = cmp.config.sources({
            { name = "nvim_lsp" },
            { name = "luasnip" },
          }, {
            { name = "buffer" },
            { name = "path" },
          }),
        })

        -- LSP: buffer-local maps once a server attaches.
        vim.api.nvim_create_autocmd("LspAttach", {
          desc = "LSP keymaps",
          group = vim.api.nvim_create_augroup("lsp-attach", { clear = true }),
          callback = function(ev)
            local map = function(keys, fn, desc)
              vim.keymap.set("n", keys, fn, { buffer = ev.buf, desc = "LSP: " .. desc })
            end
            map("gd", vim.lsp.buf.definition, "Go to definition")
            map("gr", vim.lsp.buf.references, "References")
            map("gI", vim.lsp.buf.implementation, "Implementation")
            map("K", vim.lsp.buf.hover, "Hover")
            map("<leader>rn", vim.lsp.buf.rename, "Rename")
            map("<leader>ca", vim.lsp.buf.code_action, "Code action")
            map("<leader>f", function() vim.lsp.buf.format({ async = true }) end, "Format")
            map("[d", vim.diagnostic.goto_prev, "Previous diagnostic")
            map("]d", vim.diagnostic.goto_next, "Next diagnostic")
            map("<leader>e", vim.diagnostic.open_float, "Diagnostic float")
          end,
        })

        -- Servers (binaries come from Nix via extraPackages).
        vim.lsp.config("nil_ls", {
          cmd = { "nil" },
          filetypes = { "nix" },
          settings = {
            nix = {
              flake = {
                autoArchive = true,
                autoEvalInputs = false,
              },
            },
            formatting = { command = { "alejandra" } },
          },
        })
        vim.lsp.enable("nil_ls")
        vim.lsp.config("lua_ls", {
          cmd = { "lua-language-server" },
          filetypes = { "lua" },
        })
        vim.lsp.enable("lua_ls")
        vim.lsp.config("pyright", {
          cmd = { "pyright-langserver", "--stdio" },
          filetypes = { "python" },
        })
        vim.lsp.enable("pyright")
        vim.lsp.config("ruff", {
          cmd = { "ruff", "server" },
          filetypes = { "python" },
        })
        vim.lsp.enable("ruff")
        vim.lsp.config("rust_analyzer", {
          cmd = { "rust-analyzer" },
          filetypes = { "rust" },
        })
        vim.lsp.enable("rust_analyzer")
        vim.lsp.config("ts_ls", {
          cmd = { "typescript-language-server", "--stdio" },
          filetypes = { "javascript", "javascriptreact", "typescript", "typescriptreact" },
        })
        vim.lsp.enable("ts_ls")
        vim.lsp.config("bashls", {
          cmd = { "bash-language-server", "start" },
          filetypes = { "sh", "bash" },
        })
        vim.lsp.enable("bashls")
        vim.lsp.config("yamlls", {
          cmd = { "yaml-language-server", "--stdio" },
          filetypes = { "yaml" },
        })
        vim.lsp.enable("yamlls")
        vim.lsp.config("jsonls", {
          cmd = { "json-language-server", "--stdio" },
          filetypes = { "json", "jsonc" },
        })
        vim.lsp.enable("jsonls")

        -- Diagnostics look.
        vim.diagnostic.config({ virtual_text = true, underline = true });
      '';
    };
  };
}
