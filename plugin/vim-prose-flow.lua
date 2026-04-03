-- This runs automatically when Neovim starts
vim.api.nvim_create_user_command("ProseFlowToggle", function()
    -- This calls the toggle function inside your main file
    require("vim-prose-flow").toggle()
end, { desc = "Toggle sentence length highlighting" })

vim.api.nvim_create_user_command("ProseFlowToggleStats", function()
    require("vim-prose-flow").toggle_stats()
end, { desc = "Toggle sentence length statistics display" })
