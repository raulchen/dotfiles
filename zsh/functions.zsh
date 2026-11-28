# fu - cd upward
fu() {
    print_parent_dirs() {
        path=$(pwd)
        path=${path%/*}
        while [[ "$path" != "" ]]; do
            echo $path
            path=${path%/*}
        done
        echo "/"
    }
    local DIR=$(print_parent_dirs | fzf)
    cd "$DIR"
}

# d - cd from directory stack
d() {
    local dir
    dir=$(dirs -p | tail -n +2 | fzf) || return
    [[ -n "$dir" ]] && cd -- ${~dir}
}

# Git commit browser
flog() {
  git log --oneline --decorate --color=always ${*:-} |
  fzf -- --ansi --no-sort --reverse \
      --delimiter=' ' \
      --preview "git show {1} | bat --color=always -l gitlog --line-range :$LINES --style plain" \
      --preview-window $FZF_PREVIEW_WINDOW \
      --bind 'enter:become(git show {1} --color=always | less -R)'
}

frg() {
    rg --color=always --line-number --no-heading --smart-case --no-context-separator --field-context-separator : ${*:-} |
      fzf --ansi \
          --color "hl:-1:underline,hl+:-1:underline:reverse" \
          --delimiter : \
          --preview 'bat -n --color=always {1} --highlight-line {2}' \
          --preview-window "$FZF_PREVIEW_WINDOW,+{2}-5" \
          --bind 'enter:become(vim {1} +{2})'
}

# Search and kill a process.
# Keybinds send signals immediately and refresh the process list.
# ctrl-t: SIGTERM  ctrl-k: SIGKILL  ctrl-s: SIGSTOP
# enter:  full process details (ps + lsof) in a pager
# ctrl-r: refresh process list
fkill() {
    (date; ps -ef) | fzf \
          --bind='ctrl-r:reload(date; ps -ef)' \
          --bind='ctrl-t:execute-silent(echo {} | awk "{print \$2}" | xargs kill -15)+reload(date; ps -ef)' \
          --bind='ctrl-k:execute-silent(echo {} | awk "{print \$2}" | xargs kill -9)+reload(date; ps -ef)' \
          --bind='ctrl-s:execute-silent(echo {} | awk "{print \$2}" | xargs kill -STOP)+reload(date; ps -ef)' \
          --bind='enter:execute(pid=$(echo {} | awk "{print \$2}"); { echo "=== Process $pid ==="; ps -p $pid -o pid,ppid,user,%cpu,%mem,stat,start,command 2>/dev/null; echo; echo "=== Open files ==="; lsof -p $pid 2>/dev/null; } | less)' \
          --header=$'CTRL-T: SIGTERM | CTRL-K: SIGKILL | CTRL-S: SIGSTOP | ENTER: details | CTRL-R: reload\n\n' \
          --header-lines=2 \
          --preview='pid=$(echo {} | awk "{print \$2}"); ps -p $pid -o pid=,ppid=,user=,%cpu=,%mem=,command= 2>/dev/null; echo; echo "--- Open files ---"; lsof -p $pid 2>/dev/null | head -10' \
          --preview-window=down,15,wrap \
          --prompt='Kill> '
}

vless() {
    if test $# -eq 0; then
        vim -u ~/dotfiles/vim/less.vim -
    else
        vim -u ~/dotfiles/vim/less.vim $@
    fi
}

# Pick a tmux session with fzf and attach (or switch, if already in tmux).
# With no existing sessions, create a fresh one.
ts() {
    local sessions s
    sessions=$(tmux ls -F '#{session_created} #{session_name}' 2>/dev/null | sort -n | cut -d' ' -f2-)
    if [ -z "$sessions" ]; then
        if [ -n "$TMUX" ]; then
            s=$(tmux new-session -dP -F '#{session_name}') && tmux switch-client -t "$s"
        else
            tmux new-session
        fi
        return
    fi
    s=$(echo "$sessions" | fzf --reverse --no-tmux \
        --preview='tmux capture-pane -ep -t {}') || return
    [ -n "$TMUX" ] && tmux switch-client -t "$s" || tmux attach -t "$s"
}

# Wrapper for bin/agent-sessions: cd this shell to the picked session's
# directory, then run the picked command (e.g. resume) from it.
agent-sessions() {
    local tmp="$(mktemp -t "agent-sessions.XXXXXX")" ret
    local -a action
    AGENT_SESSIONS_ACTION_FILE="$tmp" command agent-sessions "$@"
    ret=$?
    action=("${(@0)$(<"$tmp")}")  # Directory, then the command's argv.
    rm -f -- "$tmp"
    (( ret == 0 )) && [[ -n "${action[1]}" ]] || return $ret
    builtin cd -- "${action[1]}" || return
    # The precmd hook renames the tmux window only at the next prompt, which
    # comes after the command exits.
    (( $+functions[tmux_update_window_name] )) && tmux_update_window_name
    (( ${#action} > 1 )) && "${action[@]:1}"
}

if type yazi >/dev/null 2>&1 ; then
    #  Wrapper for yazi to cd into the directory output by yazi
    function yz() {
        local tmp="$(mktemp -t "yazi-cwd.XXXXXX")" cwd
        command yazi "$@" --cwd-file="$tmp"
        IFS= read -r -d '' cwd < "$tmp"
        [ -n "$cwd" ] && [ "$cwd" != "$PWD" ] && builtin cd -- "$cwd"
        rm -f -- "$tmp"
    }
fi
