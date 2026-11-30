-- FatBoss graffiti for ETLTV viewers (README.md next to this file). tvgame loads this from lua_modules.
--
-- The match server's fatboss.lua draws graffiti with the "fbspray" server command, and tvgame drops match
-- server commands it doesn't know. Pass them on, and repeat them to a viewer who joins later: its cgame asks
-- with "fbsync", which tvgame would otherwise answer with "unknown cmd".

local sprays = {} -- player's client number on the match server -> its graffiti, without the sound

function et_InitGame()
    et.RegisterModname("fatboss_tv")
end

function et_ClientCommand(clientNum, command)
    -- -2: from the match server, the whole command in one string
    if clientNum == -2 then
        local verb, player = command:match("^(%S+) (%d+)")
        if verb == "fbspray" then
            sprays[player] = command:gsub(" %d+$", " 0") -- the last argument: play the spray sound
        elseif verb == "fbspray_clear" then
            sprays[player] = nil
        else
            return 0
        end
        et.trap_SendServerCommand(-1, command)
        return 1
    end
    if command == "fbsync" then
        for _, spray in pairs(sprays) do
            et.trap_SendServerCommand(clientNum, spray)
        end
        return 1
    end
    return 0
end
