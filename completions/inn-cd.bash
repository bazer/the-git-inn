# Source this file in Bash to enter your own verified room.
inn-cd() {
    local dir
    dir=$(git inn room --path "$@") || return
    [[ $dir == /* && $dir != *$'\n'* ]] || return 1
    builtin cd -- "$dir"
}
