if status is-interactive; and command -q fzf
    # Blade Runner (https://github.com/alibi85/blade-runner.nvim)
    set -gx FZF_DEFAULT_OPTS "--reverse --height 40% --border=rounded --highlight-line --color=fg:#E8EEF5,bg:#141A28,hl:#72E7CC,fg+:#FFFFFF,bg+:#16335B,hl+:#F0B040,info:#80A8D0,prompt:#20C8B0,pointer:#FF2870,marker:#FF83A8,spinner:#F0B040,header:#FFD088,border:#303840,label:#72E7CC,query:#E8EEF5,gutter:#141A28,separator:#242C38,scrollbar:#303840"
    fzf --fish | source
end
