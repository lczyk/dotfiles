fish_add_path -g --path "$HOME/.kimi-code/bin"

if type -q kimi
    function kimi --wraps kimi
        env AGENT_SESSION=1 kimi $argv
    end
end
