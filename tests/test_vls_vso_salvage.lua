-- Pass VSO's 42/media/lua path as the second argument to use its real handler.
local root = assert(arg[1], "expected Mobile Living repository path")
local vso = arg[2]
local compat = root .. "/workshop/Contents/mods/VehicleLivingSlots/common/media/lua/shared/VLS_VehicleSalvageCompat.lua"

local function equal(actual, expected)
    assert(actual == expected, tostring(actual) .. " ~= " .. tostring(expected))
end

local function event()
    local callbacks = {}
    return {
        Add = function(callback) callbacks[#callbacks + 1] = callback end,
        fire = function(...) for _, callback in ipairs(callbacks) do callback(...) end end,
    }
end

local function fixture(role, lateVSO, vsoEnabled)
    local state = { removed = 0, menuCalls = 0, notices = 0, claim = true }
    VLS = {}
    ISVehicleSalvage, ISVehicleMenu, VRO_SalvageCommands = nil, nil, nil
    isClient = function() return role == "client" end
    isServer = function() return role == "server" end
    Events = {
        OnClientCommand = event(), OnGameBoot = event(), OnGameStart = event(),
        OnInitGlobalModData = event(), OnServerStarted = event(),
    }
    getText = function(key) return key end
    HaloTextHelper = { addBadText = function(_, key)
        equal(key, "ContextMenu_VLSUnloadBeforeSalvage")
        state.notices = state.notices + 1
    end }

    local vehicle = { parts = {} }
    function vehicle:getX() return 10 end
    function vehicle:getY() return 10 end
    function vehicle:getMaxPassengers() return 1 end
    function vehicle:getCharacter() return state.passenger end
    function vehicle:isRemovedFromWorld() return state.removed > 0 end
    function vehicle:permanentlyRemove() state.removed = state.removed + 1 end
    function vehicle:getPartCount() return #self.parts end
    function vehicle:getPartByIndex(index) return self.parts[index + 1] end

    local player = {}
    local torch = { getType = function() return "BlowTorch" end }
    function player:getX() return state.playerX or 10 end
    function player:getY() return 10 end
    function player:getPrimaryHandItem() if not state.noTorch then return torch end end
    AVCS = {
        checkPermission = function() return state.claim end,
        getSimpleBooleanPermission = function(result) return result end,
    }
    getVehicleById = function(id) if id == 41 then return vehicle end end

    local function removeOriginal(actor, args)
        local target = actor and args and getVehicleById(tonumber(args.vehicle))
        if target and not target:isRemovedFromWorld() and not state.passenger
                and state.claim and not state.noTorch and actor:getX() <= 20 then
            target:permanentlyRemove()
        end
    end

    local function setVSO()
        ISVehicleMenu = {
            onVehicleSalvage = function(player, target)
                state.menuCalls = state.menuCalls + 1
                return target == vehicle
            end,
        }
        ISVehicleSalvage = { isValid = function(action)
            return not action.vehicle:isRemovedFromWorld() and not state.noTorch
        end }
        if role == "client" then return end
        if vso then
            dofile(vso .. "/server/VRO_SalvageCommands.lua")
        else
            VRO_SalvageCommands = { removeVehicle = removeOriginal }
            Events.OnClientCommand.Add(function(module, command, actor, args)
                local handler = VRO_SalvageCommands[command]
                if module == "vro_salvage" and handler then handler(actor, args) end
            end)
        end
    end

    if lateVSO then dofile(compat) end
    if vsoEnabled then setVSO() end
    state.originalRemove = VRO_SalvageCommands and VRO_SalvageCommands.removeVehicle
    if not lateVSO then dofile(compat) end
    Events.OnGameBoot.fire()
    Events.OnInitGlobalModData.fire()
    Events.OnGameStart.fire()
    Events.OnServerStarted.fire()

    function state.request(targetId)
        Events.OnClientCommand.fire("vro_salvage", "removeVehicle", player, { vehicle = targetId or 41 })
    end
    function state.choose()
        return ISVehicleMenu.onVehicleSalvage(player, vehicle)
    end
    function state.valid()
        return ISVehicleSalvage.isValid({ vehicle = vehicle })
    end
    function state.part(id, installed, items)
        local part = { id = id, item = installed, items = items or {} }
        function part:getId() return self.id end
        function part:getInventoryItem() return self.item end
        function part:getItemContainer()
            return { isEmpty = function() return #self.items == 0 end }
        end
        vehicle.parts[#vehicle.parts + 1] = part
        return part
    end
    return state
end

local tests = 0
local function test(name, run)
    run()
    tests = tests + 1
    print("PASS " .. name)
end

test("VLS alone has no command or timed action hook", function()
    local state = fixture("solo", false, false)
    state.part("VLSRoofGenerator", {})
    equal(VRO_SalvageCommands, nil)
    equal(ISVehicleSalvage, nil)
    equal(ISVehicleMenu, nil)
end)

for _, late in ipairs({false, true}) do
    test("single-player protection in load order " .. tostring(late), function()
        local state = fixture("solo", late, true)
        local cargo = state.part("VLSFixedRoofRack", {}, {{} })
        equal(state.choose(), false)
        equal(state.menuCalls, 0)
        equal(state.notices, 1)
        equal(state.valid(), false)
        state.request()
        equal(state.removed, 0)
        cargo.item, cargo.items = nil, {}
        equal(state.choose(), true)
        equal(state.valid(), true)
        state.request()
        state.request()
        equal(state.removed, 1)
    end)
end

test("client preflight stops a queued cut if equipment arrives", function()
    local state = fixture("client", true, true)
    equal(state.choose(), true)
    equal(state.valid(), true)
    state.part("VLSRoofGenerator", { fuel = 3.75 })
    equal(state.valid(), false)
    equal(VRO_SalvageCommands, nil)
end)

test("dedicated server preserves nested bags and an independent empty-slot freezer", function()
    local state = fixture("server", true, true)
    local food = { condition = 19 }
    local pouch = { contents = { food } }
    local bag = { contents = { pouch } }
    local freezer = state.part("VLSUniversalFreezer", nil, {bag})
    state.request()
    state.request()
    equal(state.removed, 0)
    equal(freezer.items[1], bag)
    equal(bag.contents[1].contents[1], food)
    equal(food.condition, 19)
    equal(state.notices, 0)
end)

test("mounted generator and its saved state stay with the vehicle", function()
    local state = fixture("server", false, true)
    local dock = { x = 10, y = 10, z = 0 }
    local generator = { fuel = 3.75, condition = 62, dock = dock }
    local part = state.part("VLSRoofGenerator", generator)
    state.request()
    equal(state.removed, 0)
    equal(part.item, generator)
    equal(generator.dock, dock)
    equal(generator.fuel, 3.75)
    equal(generator.condition, 62)
end)

test("F700 generator is protected through its optional adapter", function()
    local state = fixture("server", true, true)
    local part = state.part("DAMNGenerator", { fuel = 7 })
    VLS.F700Roof = { isGenerator = function(candidate) return candidate == part end }
    state.request()
    equal(state.removed, 0)
    equal(part.item.fuel, 7)
end)

test("ordinary parts and unloaded VLS slots reach the upstream handler", function()
    local state = fixture("server", true, true)
    state.part("TruckBed", {}, {{}})
    state.part("VLSOverhead1")
    state.part("DAMNGenerator", {})
    state.request()
    equal(state.removed, 1)
end)

test("server leaves VSO permission and failure checks in place", function()
    local state = fixture("server", true, true)
    state.claim = false
    state.request()
    state.claim, state.passenger = true, {}
    state.request()
    state.passenger, state.noTorch = nil, true
    state.request()
    state.noTorch, state.playerX = false, 21
    state.request()
    state.playerX = 10
    state.request(999)
    equal(state.removed, 0)
    state.request()
    equal(state.removed, 1)
end)

test("repeated boot callbacks reuse the installed guard", function()
    local state = fixture("server", true, true)
    local guard = VRO_SalvageCommands.removeVehicle
    assert(guard ~= state.originalRemove)
    Events.OnServerStarted.fire()
    Events.OnInitGlobalModData.fire()
    equal(VRO_SalvageCommands.removeVehicle, guard)
end)

print("RESULT VSO salvage tests=" .. tests .. " failures=0 upstream=" .. tostring(vso ~= nil))
