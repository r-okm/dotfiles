" Neovim-Qt only: loaded by nvim-qt after init.lua, ignored by the TUI and other GUIs.
if !exists('g:GuiLoaded')
  finish
endif

" Same face and size as the Windows Terminal profile defaults.
" The non-EAW variant keeps ambiguous-width glyphs half-width, matching 'ambiwidth' single.
GuiFont! UDEV Gothic 35NF:h11
GuiLinespace 2

" A terminal emulator handles Ctrl+Shift+V itself, but nvim-qt passes it through as a key.
" vim.paste() inserts at the cursor like a terminal paste; <C-r><C-o> would put a linewise register above the line.
inoremap <C-S-v> <Cmd>lua local l = vim.fn.getreg('+', 1, true); if vim.fn.getregtype('+') == 'V' then table.insert(l, '') end; vim.paste(l, -1)<CR>
cnoremap <C-S-v> <C-r>+
tnoremap <C-S-v> <C-\><C-n>"+pi
