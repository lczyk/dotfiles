if type -q hax
    function hax --wraps hax
        env AGENT_SESSION=1 hax $argv
    end
end
