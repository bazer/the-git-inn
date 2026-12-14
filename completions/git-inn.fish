set -g __git_inn_candidates (path dirname (path resolve (status filename)))/candidates.bash
function __git_inn_complete
    set -l words (commandline -opc)
    set -e words[1]
    if test "$argv[1]" = git
        set -e words[1]
    end
    begin
        if count $words >/dev/null
            printf '%s\0' $words
        end
    end | /bin/bash -p "$__git_inn_candidates"
end
complete -c git-inn -f -a '(__git_inn_complete git-inn)'
complete -c git -n 'string match -q -- inn (commandline -opc)[2]' -f -a '(__git_inn_complete git)'
