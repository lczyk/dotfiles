# based on .cargo/env.fish
if not contains "$HOME/.docker/bin" $PATH
    # last, so docker desktop's binaries never shadow other installs
    set -x PATH $PATH "$HOME/.docker/bin"
end
