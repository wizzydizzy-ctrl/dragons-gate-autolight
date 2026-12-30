local config, makeEngine, makeUpdater, makeDigest, makeAbbreviations, makeCoreClient, makeGameData = ...
local coreClient = makeCoreClient and makeCoreClient()
local name = "AutoLight"
local root = getMudletHomeDir() .. "/DragonGateCombat"
local package = {
    name = name, commandName = "autolight", version = config.version,
    repository = config.repository, directory = root .. "/" .. name,
}

DGCombatPackages = DGCombatPackages or { entries = {} }
local entries = DGCombatPackages.entries

function package.say(message)
    echo("\n[AutoLight] " .. message .. "\n")
end

function package.ensureDirectory()
    lfs.mkdir(root)
    lfs.mkdir(package.directory)
    return lfs.attributes(package.directory, "mode") == "directory"
end

local function installed()
    for _, entry in ipairs(getPackages()) do
        if entry == name then return true end
    end
    return false
end

local digest
local function hash(bytes)
    digest = digest or makeDigest()
    return digest.hex(bytes)
end
local updater = coreClient and coreClient.updater(package, makeUpdater, { hex = hash })
    or makeUpdater(package, { hex = hash })

if entries[name] and not config.version then return entries[name].run("update") end

if not config.version then
    function package.isRunning() return false end

    function package.installFirst(path, version)
        local ok, reason = installPackage(path)
        local entry = entries[name]
        if ok and not reason and entry and entry.version == version then
            return entry.say("Installed version " .. version .. ". Use autolight status.")
        end
        if installed() then uninstallPackage(name) end
        package.say("Could not load AutoLight. " .. tostring(reason or "Runtime unavailable."))
    end

    return updater.fetch("update")
end

if entries[name] then entries[name].dispose() end
local game = coreClient.fields("game", makeGameData())
local settingsPath = package.directory .. "/settings.json"
local function readSettings()
    local file = io.open(settingsPath, "rb")
    if not file then return {} end
    local bytes = file:read(65537)
    file:close()
    if not bytes or #bytes > 65536 then return {} end
    local ok, settings = pcall(yajl.to_value, bytes)
    if ok and type(settings) == "table" then return settings end
    return {}
end

local function saveSettings(settings)
    if not package.ensureDirectory() then return false end
    local file = io.open(settingsPath .. ".tmp", "wb")
    if not file then return false end
    local wrote = file:write(next(settings) and yajl.to_string(settings) or "{}")
    local closed = file:close()
    return wrote and closed and os.rename(settingsPath .. ".tmp", settingsPath)
end

local engine = makeEngine({ game = game, profiles = coreClient.fields("combatProfiles", {}), settings = readSettings(), saveSettings = saveSettings,
    say = package.say, version = package.version })
-- The light setup is a helper and does not claim the combat slot.
function package.isRunning() return false end
package.updateBlocked = engine.isRunning
package.suiteStatus = function()
    if engine.isRunning() then return "Preparing light" end
    local enabled, mode = engine.mode()
    return mode == "auto" and (enabled and "Auto (enabled)" or "Auto (off)") or (enabled and "Enabled" or "Disabled")
end

function package.savePrevious(path, version)
    local archive = io.open(path, "rb")
    if not archive then return end
    local bytes = archive:read(10485761)
    archive:close()
    if not bytes or #bytes > 10485760 then return end
    local metadata = package.directory .. "/previous.json"
    local file = io.open(metadata .. ".tmp", "wb")
    if not file then return end
    local wrote = file:write(yajl.to_string({ version = version, sha256 = hash(bytes) }))
    local closed = file:close()
    if wrote and closed then os.rename(metadata .. ".tmp", metadata) end
end

function package.previous()
    local file = io.open(package.directory .. "/previous.json", "rb")
    if not file then return end
    local bytes = file:read(65537)
    file:close()
    if not bytes or #bytes > 65536 then return end
    local ok, value = pcall(yajl.to_value, bytes)
    if ok and type(value) == "table" then return value end
end

local abbreviate = coreClient.call("abbreviate", makeAbbreviations())
local commands = "status/stats on off auto now help check update rollback"

function package.run(action)
    local problem
    action, problem = abbreviate(action, commands)
    if problem then return package.say(problem) end
    if action == "check" or action == "update" then
        if action == "update" and engine.isRunning() then return package.say("Wait for the light setup to finish.") end
        return updater.fetch(action)
    end
    if action == "rollback" then return updater.rollback() end
    if action == "help" then package.say("Version " .. package.version .. ".") end
    if action == "help" then package.say("autolight check | update | rollback.") end
    return engine.command(action)
end

local uninstallHandler
function package.dispose()
    updater.cancel()
    engine.dispose()
    if uninstallHandler then killAnonymousEventHandler(uninstallHandler) end
    if entries[name] == package then entries[name] = nil end
end

entries[name] = package
uninstallHandler = registerAnonymousEventHandler("sysUninstallPackage", function(_, removed)
    if removed == name then package.dispose() end
end)
