-- Vehicle Salvage Overhaul removes the whole vehicle without unloading its
-- parts or inventories. Keep those assets attached until the player unloads.
local function hasLivingEquipment(vehicle)
    if not vehicle or vehicle:isRemovedFromWorld() then return false end
    local f700Roof = VLS and VLS.F700Roof
    for index = 0, vehicle:getPartCount() - 1 do
        local part = vehicle:getPartByIndex(index)
        -- The VLS part namespace also covers retired slots in older saves.
        -- The F700 adapter additionally manages KI5's own generator slot.
        if part and (part:getId():sub(1, 3) == "VLS"
                or (f700Roof and f700Roof.isGenerator(part))) then
            if part:getInventoryItem() then return true end
            local container = part:getItemContainer()
            if container and not container:isEmpty() then return true end
        end
    end
    return false
end

local installed = {}

local function wrap(target, key, guard)
    local original = target and target[key]
    if type(original) ~= "function" or installed[original] then return end
    local function wrapped(...)
        if guard(...) then return false end
        return original(...)
    end
    installed[wrapped] = true
    target[key] = wrapped
end

local function blockRemoval(player, args)
    if not (player and args) then return false end
    local id = tonumber(args.vehicle)
    return id ~= nil and hasLivingEquipment(getVehicleById(id))
end

local function blockMenu(player, vehicle)
    if not hasLivingEquipment(vehicle) then return false end
    HaloTextHelper.addBadText(player, getText("ContextMenu_VLSUnloadBeforeSalvage"))
    return true
end

local function blockAction(action)
    return hasLivingEquipment(action.vehicle)
end

local function install()
    if not isClient() then
        -- VSO's OnClientCommand dispatch looks up this same public table.
        wrap(VRO_SalvageCommands, "removeVehicle", blockRemoval)
    end
    if not isServer() and ISVehicleSalvage then
        wrap(ISVehicleMenu, "onVehicleSalvage", blockMenu)
        wrap(ISVehicleSalvage, "isValid", blockAction)
    end
end

install()
-- Shared Lua can load before VSO's client and server files.
for _, name in ipairs({"OnGameBoot", "OnInitGlobalModData", "OnGameStart", "OnServerStarted"}) do
    local event = Events[name]
    if event then event.Add(install) end
end
