local config = ...
local settings, say = config.settings, config.say
local light = {}
local operation, lastResult, lastFinished, timer
local events = {}
local retryAt = 0
local inspections = {}
local roundtimeCharacter, roundtimeValue, gmcpReadyAt, textReadyAt, nightfallAt
local lightWords = { "lantern", "lamp", "torch" }
local nightRaces = { dragon = true, draco = true, drake = true, wyrm = true, leuian = true, hithual = true }

local function trim(value)
    return type(value) == "string" and value:match("^[%s%c]*(.-)[%s%c]*$"):lower() or ""
end

local function identity()
    local status = gmcp and gmcp.Char and gmcp.Char.Status or {}
    return trim(status.name), trim(status.race)
end

local function trackRoundtime(now, character)
    if roundtimeCharacter ~= character then
        roundtimeCharacter, roundtimeValue, gmcpReadyAt, textReadyAt, nightfallAt = character, nil, nil, nil, nil
    end
    local vitals = gmcp and gmcp.Char and gmcp.Char.Vitals or {}
    local value = tonumber(vitals.roundtime)
    if value and value >= 0 and value ~= roundtimeValue then
        roundtimeValue, gmcpReadyAt = value, now + value
    end
end

local function hasNightVision(race)
    if config.profiles and config.profiles.hasNightVision then return config.profiles.hasNightVision(race) end
    return nightRaces[race] or race:find("dragon", 1, true) ~= nil
end

local function mode()
    local name, race = identity()
    local override = settings[name]
    if override == "on" or override == "off" then return override == "on", override end
    return race ~= "" and not hasNightVision(race), "auto"
end

local function itemName(value)
    return trim(value):gsub("%s+", " "):gsub("^an? ", ""):gsub("^the ", ""):gsub("^some ", "")
end

local function base(name)
    local prefix = { glowing = true, flaming = true, burning = true, lit = true, unlit = true,
        spent = true, empty = true, broken = true, ruined = true, damaged = true, worn = true,
        open = true, closed = true, locked = true }
    while true do
        local word, rest = name:match("^(%a+) (.+)$")
        if not word or not prefix[word] then return name end
        name = rest
    end
end

local function wordFor(name)
    return name:match("([a-z][a-z0-9'-]*)$")
end

local function hasWord(name, word)
    for match in name:gmatch("[a-z][a-z0-9'-]*") do
        if match == word then return true end
    end
    return false
end

local function sourcePriority(name)
    if name:match("^broken ") or name:match("^ruined ") or name:match("^spent ")
        or name:match("^empty ") then return end
    local word = wordFor(name)
    if word == "lantern" then return 1 end
    if word == "lamp" then return 2 end
    if word == "torch" then return 3 end
end

local function selectItem(items, item, word)
    if not word then return end
    local ordinal = 0
    for _, candidate in ipairs(items) do
        if hasWord(candidate.name, word) then ordinal = ordinal + 1 end
        if candidate == item then return ordinal == 1 and word or ordinal .. " " .. word end
    end
end

local function pickSource(items, tried)
    local best, rank
    for _, item in ipairs(items) do
        local p = sourcePriority(item.name)
        if p and not tried[base(item.name)] and (not rank or p < rank) then best, rank = item, p end
    end
    return best
end

local function hudInventory(name)
    local state, hud
    if config.game then state, hud = config.game.characterState(name)
    else
        hud = DGHUD and DGHUD.controller
        state = hud and hud.last_state
    end
    if not state or trim(state.character and state.character.name) ~= name then return end
    local refresh = hud.quiet_refresh
    if not refresh then return end
    local pack = refresh.pack and refresh.pack.state
    local inside
    if pack and not pack.note and type(pack.items) == "table" then
        inside = {}
        for _, item in ipairs(pack.items) do inside[#inside + 1] = { name = itemName(item.name) } end
    end
    local snapshot = hud.collector and hud.collector.snapshot and hud.collector.snapshot.inventory
    local stamp = refresh.updated and refresh.updated.inventory
    local age = type(stamp) == "number" and os.time() - stamp
    if not snapshot or snapshot.incomplete or not snapshot.total_weight or not age or age < 0 or age > 30 then
        return nil, inside
    end
    local vitals = gmcp and gmcp.Char and gmcp.Char.Vitals or {}
    if vitals.shield_readied ~= false then return nil, inside end
    local inv = {}
    for _, item in ipairs(snapshot.items or {}) do
        local location = trim(item.location)
        if location == "left hand" or location == "shield arm" or location == "both hands"
            or location == "two hands" then return nil, inside end
        if item.section ~= "equipped" and item.section ~= "carried" then return nil, inside end
        inv[#inv + 1] = { name = itemName(item.name), slot = item.section == "equipped" and "(" .. location .. ")" or nil }
    end
    return inv, inside
end

local function finish(success, note)
    if not operation then return end
    operation = nil
    lastResult, lastFinished = success, getEpoch()
    retryAt = getEpoch() + (success and 4 or 15)
    if note then say(note) end
    if success then send("look") end
    raiseEvent("dgAutoLight.finished", success)
end

light.mode = mode

function light.isRunning() return operation ~= nil end
function light.result() return lastFinished, lastResult end
function light.request(fromScript, dark)
    if operation then
        if dark then operation.packDark = true end
        return true
    end
    local name, race = identity()
    if name == "" or race == "" or getEpoch() < retryAt then return false end
    local enabled = mode()
    if not enabled and not (fromScript and not hasNightVision(race)) then return false end
    local now = getEpoch()
    local inv, pack = hudInventory(name)
    operation = { character = name, phase = inv and "decide" or "inventory", inv = inv, cachedInventory = inv ~= nil,
        hudPack = pack, packDark = dark == true, packTried = {}, tried = {}, started = now }
    raiseEvent("dgAutoLight.started")
    return true
end

local function issue(command, phase, item)
    local now = getEpoch()
    operation.pending = { phase = phase, item = item, deadline = math.max(now + 15, (textReadyAt or 0) + 8, (gmcpReadyAt or 0) + 8) }
    operation.sending = true
    send(command)
    if operation then operation.sending = nil end
end

local function readAgain()
    operation.pending, operation.phase = nil, "inventory"
end

local function findPack(inv)
    local found
    for _, item in ipairs(inv) do
        if not item.slot and wordFor(item.name) == "backpack" then
            if found then return nil end
            found = item
        end
    end
    return found
end

local function inventoryReady(inv)
    local op = operation
    op.pending, op.phase, op.inv, op.cachedInventory, op.inventoryChanged = nil, "decide", inv, false, nil
end

local function afterInventoryChange(op, item, added)
    if op.inventoryChanged or op.cachedInventory then return readAgain() end
    local word = wordFor(item.name)
    -- A moved or newly carried item can change the ordering of duplicate nouns.
    for _, existing in ipairs(op.inv) do
        if existing ~= item and word and hasWord(existing.name, word) then return readAgain() end
    end
    if added then op.inv[#op.inv + 1] = item end
    op.pending = nil
end

local function decide(op)
    local inv = op.inv
    local pack, held, carried = findPack(inv), nil, {}
    for _, item in ipairs(inv) do
        if item.slot == "(both hands)" or item.slot == "(two hands)" then
            return finish(false, "Free the left hand from your two-handed weapon to use a light.")
        elseif item.slot == "(left hand)" or item.slot == "(shield arm)" then
            if held then return finish(false, "Could not identify a single item to remove from your left hand.") end
            held = item
        elseif not item.slot then
            carried[#carried + 1] = item
        end
    end
    if op.packDark and held and sourcePriority(held.name) then op.tried[base(held.name)] = true end
    local candidate = pickSource(carried, op.tried)
    if held and sourcePriority(held.name) then
        if (held.name:match("^glowing ") or held.name:match("^flaming ") or held.name:match("^lit "))
            and not op.tried[base(held.name)] then
            return finish(true, "A light is already readied.")
        end
        op.tried[base(held.name)] = true
    end
    if (not candidate or held or op.stow) and not pack then
        if op.cachedInventory then return readAgain() end
        return finish(false, "Carry one backpack for spare lights and left-hand gear.")
    end
    local packWord = pack and selectItem(inv, pack, "backpack")
    if pack and pack.name:match("^locked ") and (not candidate or held or op.stow) then
        return finish(false, "The backpack is locked.")
    end
    if pack and pack.name:match("^closed ") and (not candidate or held or op.stow) then
        return issue("open " .. packWord, "open", pack)
    end
    if op.stow then
        local target
        for _, item in ipairs(carried) do
            if item.name == op.stow then
                if target then return finish(false, "The removed item has an identical carried copy.") end
                target = item
            end
        end
        local selector = target and selectItem(inv, target, wordFor(target.name))
        if not selector then return finish(false, "Could not find the removed item in carried inventory.") end
        return issue("put " .. selector .. " in " .. packWord, "stow", target)
    end
    if not candidate and not op.inside and not op.packDark then return issue("look in " .. packWord, "pack") end
    local spare = not candidate and op.inside and pickSource(op.inside, op.tried)
    if not candidate and op.packDark then
        local saved = op.hudPack and pickSource(op.hudPack, op.tried)
        local word = saved and wordFor(saved.name)
        if not word or op.packTried[word] then
            word = nil
            for _, fallback in ipairs(lightWords) do
                if not op.packTried[fallback] then word = fallback; break end
            end
        end
        if word then
            op.packTried[word] = true
            issue("get " .. word .. " from " .. packWord, "get")
            if operation and op.pending then op.pending.word = word end
            return
        end
    end
    if not candidate and not spare then
        return finish(false, "No usable lantern, lamp, or torch in inventory or your backpack.")
    end
    if held then
        local selector = selectItem(inv, held, wordFor(held.name))
        if not selector then return finish(false, "Could not identify the item in your left hand.") end
        return issue("remove " .. selector, "remove", held)
    end
    if candidate then
        local selector = selectItem(inv, candidate, wordFor(candidate.name))
        return issue("ready " .. selector, "ready", candidate)
    end
    return issue("get " .. selectItem(op.inside, spare, wordFor(spare.name)) .. " from " .. packWord, "get", spare)
end

local function tick()
    local now, character = getEpoch(), identity()
    -- Unrelated vitals updates can repeat an expired roundtime value.
    trackRoundtime(now, character)
    local op = operation
    if not op then return end
    if character ~= op.character then return finish(false) end
    if now - op.started >= 90 then return finish(false, "Light setup timed out.") end
    if op.pending then
        if now >= op.pending.deadline then
            if op.pending.phase == "ready" then
                op.tried[base(op.pending.item.name)] = true
                return readAgain()
            end
            return finish(false, "No reply while setting up the light. Check your inventory.")
        end
        return
    end
    if now < math.max(gmcpReadyAt or 0, (textReadyAt or 0) + 0.15) then return end
    if op.inventoryChanged then op.phase = "inventory" end
    if op.phase == "inventory" then issue("inventory", "inventory")
    elseif op.phase == "decide" then decide(op) end
end

local function readPack(pending, line)
    local contents = line:match("^inside the .-backpack you see (.+)$")
    if contents then
        pending.contents = contents
    elseif pending.contents and line ~= "" and line ~= ">" then
        pending.contents = pending.contents .. " " .. line
    elseif line == "there is nothing inside that." or line == ">" then
        operation.inside, operation.pending = {}, nil
        return true
    end
    if pending.contents and pending.contents:match("%.$") then
        local inside = {}
        local list = pending.contents:gsub("%.$", ""):gsub(",?%s+and%s+(an?%s+)", ", %1")
        for entry in list:gmatch("[^,]+") do
            inside[#inside + 1] = { name = itemName(entry) }
        end
        operation.inside, operation.pending = inside, nil
        return true
    end
end

function light.isDark(raw)
    local line = trim(raw)
    return line:match("^it's too dark to see anything[!.]") ~= nil
        or line:match("^it is too dark to see anything[!.]") ~= nil
end

local lastRemoteDark
function light.remoteLookPending()
    local now = getEpoch()
    return (lastRemoteDark and now - lastRemoteDark < 0.1)
        or (inspections[1] and now <= inspections[1])
end

-- A script can use this for a local room read after its own directional replies are handled.
local function roomNumber()
    local room = gmcp and gmcp.Room and gmcp.Room.Info
    return room and tonumber(room.num)
end

function light.waitForLocalLight(state, line)
    if not light.isDark(line) or light.remoteLookPending() then return false end
    if state.autoLightWait then return true end
    if not light.request(true, true) then return false end
    state.autoLightWait = { character = identity(), room = roomNumber() }
    return true
end

function light.waiting(state)
    if light.isRunning() then return true end
    local wait = state.autoLightWait
    if not wait then return false end
    if not lastResult and wait.character == identity() and wait.room == roomNumber() then return true end
    state.autoLightWait = nil
    return false, lastResult == true
end

local function observe(raw)
    local line = trim(raw)
    local now = getEpoch()
    trackRoundtime(now, identity())
    local delay = tonumber(line:match("^%[([%d.]+) sec%. delay%]$"))
    if delay then
        textReadyAt = math.max(textReadyAt or 0, now) + delay
        local pending = operation and operation.pending
        if pending then pending.deadline = math.max(pending.deadline, textReadyAt + 8) end
        return
    end
    if line:match("^%[%s*night falls%. the sun has set%.%s*%]$") then
        nightfallAt = now
    elseif line == "the area darkens." and nightfallAt and now - nightfallAt <= 3 then
        nightfallAt, lastResult = nil, nil
        light.request(false, true)
    end
    local inspection = inspections[1]
    if inspection and getEpoch() > inspection then inspections = {}; inspection = nil end
    if inspection and (line:match("^obvious exits:") or line:match("^obvious paths:")
        or light.isDark(raw) or line == "there is nothing in that direction!") then
        table.remove(inspections, 1)
        if light.isDark(raw) then lastRemoteDark = getEpoch() end
        return
    end
    if line == "** command queue cleared." then inspections = {} end
    local op = operation
    if light.isDark(raw) then
        lastResult = nil
        local pending = op and op.pending
        if pending and pending.phase == "pack" then
            op.packDark, op.pending = true, nil
        else
            light.request(false, true)
        end
        return
    end
    local lit = line:match("^you light the (.+)%.$")
    if lit and sourcePriority(itemName(lit)) then
        if op and identity() == op.character then return finish(true, "Readied " .. itemName(lit) .. ".") end
        lastResult, lastFinished = true, getEpoch()
        return
    end
    if not op then
        if line == "this room is illuminated."
            or line == "this area is illuminated." then
            lastResult, lastFinished = true, getEpoch()
        end
        return
    end
    local pending = op.pending
    if not pending then return end
    local phase, item = pending.phase, pending.item
    if phase == "inventory" then
        if line == "items equipped:" then pending.inv, pending.section = {}, "equipped"
        elseif line == "items carried:" and pending.inv then pending.section = "carried"
        elseif line:match("^your inventory totals ") and pending.section == "carried" then
            if pending.interleaved then return readAgain() end
            return inventoryReady(pending.inv)
        elseif pending.inv then
            local text, slot
            if config.game then text, slot = config.game.inventoryLabel(line)
            else text, slot = line:match("^(.-)%s+%[[%d%.]+%s+lbs?%]%s*(.*)$") end
            if text then pending.inv[#pending.inv + 1] = { name = itemName(text),
                slot = pending.section == "equipped" and slot or nil } end
        end
        return
    elseif phase == "pack" and readPack(pending, line) then return
    elseif phase == "open" and (line:match("^you open .-backpack%.$") or line == "but it's already opened!") then
        if op.inventoryChanged or op.cachedInventory then return readAgain() end
        item.name = (item.name:gsub("^closed ", "open "))
        op.pending = nil
        return
    elseif phase == "remove" then
        local removed = line:match("^you remove your (.+)%.$") or line:match("^you unready your (.+)%.$")
            or line:match("^you extinguish your (.+)%.$")
        if removed then
            if base(itemName(removed)) ~= base(item.name) then return finish(false, "Removal reply named a different item.") end
            op.stow = line:match("^you extinguish ") and base(itemName(removed)) or itemName(removed)
            item.name, item.slot = op.stow, nil
            return afterInventoryChange(op, item, false)
        end
    elseif phase == "stow" then
        local stored = line:match("^you place the (.+) within your .-backpack%.$")
        if stored then
            if base(itemName(stored)) ~= base(item.name) then return finish(false, "Backpack reply named a different item.") end
            op.stow, op.inside = nil, nil
            for index, entry in ipairs(op.inv) do
                if entry == item then table.remove(op.inv, index); break end
            end
            if op.inventoryChanged or op.cachedInventory then return readAgain() end
            op.pending = nil
            return
        end
    elseif phase == "get" then
        local got = line:match("^you remove the (.+) from your .-backpack%.$")
        if got then
            if pending.word and wordFor(itemName(got)) ~= pending.word
                or item and base(itemName(got)) ~= base(item.name) then
                return finish(false, "Backpack reply named a different item.")
            end
            op.inside = nil
            return afterInventoryChange(op, {name = itemName(got)}, true)
        end
        if pending.word and (line:match("^i don't see any .- in there!$")
            or line:match("^you don't see any .- in there!$") or line == "i don't see what you are referring to.") then
            op.pending = nil
            return
        end
    elseif phase == "ready" then
        if line:find("no fuel", 1, true) or line:find("no oil", 1, true) or line:match("out of ") or line:match("won't light")
            or line:match("will not light") or line:match("is spent") or line:match("has burned out") then
            op.tried[base(item.name)] = true
            if op.cachedInventory or op.inventoryChanged then return readAgain() end
            op.pending = nil
            return
        end
    end
    local failed = line == "i don't see what you are referring to." or line:match("^i see no ")
        or line:match("^you see no ") or line:match("^you can't ") or line:match("^you cannot ")
        or line:match("^your left hand isn't free") or line:match("^no room ") or line:match("^there is not enough room ")
        or line:match("^%* type%-ahead queue full") or line == "** command queue cleared."
        or line:match("^it is locked") or line:match("^it's locked")
    if failed then
        if line == "** command queue cleared." or line:match("^%* type%-ahead queue full") then
            return finish(false, "Light setup was interrupted by the game queue.")
        end
        if phase == "ready" and op.cachedInventory then
            if item and not line:match("^your left hand") then op.tried[base(item.name)] = true end
            return readAgain()
        end
        if phase == "ready" and item and not line:match("^your left hand") then
            op.tried[base(item.name)] = true
            return readAgain()
        end
        return finish(false, "Light setup paused. " .. raw)
    end
end

local directionWords = { n=true,s=true,e=true,w=true,ne=true,nw=true,se=true,sw=true,u=true,d=true,
    north=true,south=true,east=true,west=true,northeast=true,northwest=true,southeast=true,southwest=true,up=true,down=true }
local inventoryChanges = { get=true, take=true, put=true, give=true, drop=true, wear=true, ready=true,
    remove=true, unready=true, open=true, close=true, lock=true, unlock=true, throw=true, shop=true }
events[#events+1] = registerAnonymousEventHandler("sysDataSendRequest", function(_, command)
    local verb, argument = trim(command):match("^(%a+)%s*(.*)$")
    if operation and not operation.sending and inventoryChanges[verb] then
        if operation.pending and operation.pending.phase == "inventory" then operation.pending.interleaved = true
        else operation.inventoryChanged = true end
    end
    if (verb == "look" or verb == "l") and directionWords[argument] then
        if inspections[1] and getEpoch() > inspections[1] then inspections = {} end
        inspections[#inspections+1] = getEpoch() + 15
    end
end)
events[#events+1] = registerAnonymousEventHandler("sysDisconnectionEvent", function()
    operation, inspections, retryAt, lastRemoteDark, lastResult, lastFinished = nil, {}, 0, nil, nil, nil
    roundtimeCharacter, roundtimeValue, gmcpReadyAt, textReadyAt, nightfallAt = nil, nil, nil, nil, nil
end)
events[#events+1] = registerAnonymousEventHandler("gmcp.Char.Vitals", function() trackRoundtime(getEpoch(), identity()) end)
local trigger = tempRegexTrigger([[^(.+)$]], function() observe(matches[2]) end)
timer = tempTimer(0.15, tick, true)

function light.command(action)
    if action == "" or action == "status" then
        local enabled, setting = mode()
        local _, race = identity()
        local step = operation and (operation.pending and operation.pending.phase or operation.phase)
        say(("v%s. %s (%s, %s).%s"):format(config.version, enabled and "On" or "Off",
            setting, race ~= "" and race or "race pending", step and " Light setup step: " .. step .. "." or ""))
    elseif action == "on" or action == "off" or action == "auto" then
        local name = identity()
        if name == "" then return say("Wait for your GMCP character profile.") end
        settings[name] = action ~= "auto" and action or nil
        config.saveSettings(settings)
        if action == "off" then finish(false) end
        light.command("status")
    elseif action == "now" then
        retryAt = 0
        if not light.request(true) then say("AutoLight skipped for this character.") end
    else
        say("autolight status | on | off | auto | now | check | update")
    end
end

function light.dispose()
    killTrigger(trigger)
    killTimer(timer)
    for _, id in ipairs(events) do killAnonymousEventHandler(id) end
    if DGAutoLight == light then DGAutoLight = nil end
end

DGAutoLight = light
return light
