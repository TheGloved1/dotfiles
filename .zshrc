# Modular zsh configuration.
# This file only loads the snippets in ~/.zshrc.d/ in lexical order.
# Add/remove/rename files there to enable or disable parts independently.

for _zshrc_file in ~/.zshrc.d/*.zsh(.N); do
  if [[ -r "$_zshrc_file" ]]; then
    source "$_zshrc_file" ||
      echo "zshrc: failed to load $_zshrc_file" >&2
  fi
done
unset _zshrc_file

### Added by Zinit's installer
if [[ ! -f $HOME/.local/share/zinit/zinit.git/zinit.zsh ]]; then
    print -P "%F{33} %F{220}Installing %F{33}ZDHARMA-CONTINUUM%F{220} Initiative Plugin Manager (%F{33}zdharma-continuum/zinit%F{220})…%f"
    command mkdir -p "$HOME/.local/share/zinit" && command chmod g-rwX "$HOME/.local/share/zinit"
    command git clone https://github.com/zdharma-continuum/zinit "$HOME/.local/share/zinit/zinit.git" && \
        print -P "%F{33} %F{34}Installation successful.%f%b" || \
        print -P "%F{160} The clone has failed.%f%b"
fi

source "$HOME/.local/share/zinit/zinit.git/zinit.zsh"
autoload -Uz _zinit
(( ${+_comps} )) && _comps[zinit]=_zinit

# Load a few important annexes, without Turbo
# (this is currently required for annexes)
zinit light-mode for \
    zdharma-continuum/zinit-annex-as-monitor \
    zdharma-continuum/zinit-annex-bin-gem-node \
    zdharma-continuum/zinit-annex-patch-dl \
    zdharma-continuum/zinit-annex-rust

### End of Zinit's installer chunk

# plugins with a single command. For more information see:
# https://zdharma-continuum.github.io/zinit/wiki/For-Syntax/
zinit for \
    light-mode \
  zsh-users/zsh-autosuggestions \
    light-mode \
  zdharma-continuum/fast-syntax-highlighting \
  zdharma-continuum/history-search-multi-word \

# Binary release in archive, from GitHub-releases page.
# After automatic unpacking it provides program "fzf".
zi ice from"gh-r" as"program"
zi light junegunn/fzf

# Ensure arrow keys keep prefix-filter but also navigate multiline buffers.
# Re-apply after zinit plugins (plugins may reset keymaps).
autoload -Uz up-line-or-search down-line-or-search
for _km in viins vicmd main; do
  bindkey -M $_km '^[[A' up-line-or-search
  bindkey -M $_km '^[[B' down-line-or-search
  bindkey -M $_km '^[OA' up-line-or-search
  bindkey -M $_km '^[OB' down-line-or-search
done
unset _km


# Added by Antigravity CLI installer
export PATH="/home/gloves/.local/bin:$PATH"
