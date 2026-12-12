if command -v fzf >/dev/null 2>&1; then
  export FZF_DEFAULT_OPTS="${FZF_DEFAULT_OPTS:---reverse --height 40% --border=rounded --highlight-line}"
  [ -f "$HOME/.config/fzf/blade-runner.sh" ] && . "$HOME/.config/fzf/blade-runner.sh"
  eval "$(fzf --zsh)"
fi
