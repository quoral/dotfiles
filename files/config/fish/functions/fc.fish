function fc --argument args
    set dir (fd -H -t d '^\.git$' ~/Code -d 5 --min-depth 2 --no-ignore --prune --exclude reviews --exclude node_modules --exclude '.golangci-lint-cache' --exec dirname {} | string replace "$HOME/Code/" '~/Code/' | fzf -q "$args" | string replace '~' "$HOME" )
    cd "$dir"
end
