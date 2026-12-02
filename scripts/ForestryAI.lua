-- FS25_ForestryAI
-- AI lumberjack crew: fells marked trees, cuts logs to a chosen length, stacks them at a set pile spot.
-- Author: FS Modding

ForestryAI = {}
ForestryAI.modName = g_currentModName
ForestryAI.modDirectory = g_currentModDirectory
ForestryAI.samples = {}
ForestryAI.sawPlaying = false

ForestryAI.LENGTHS = {3, 4, 5, 6, 8, 10}
ForestryAI.MAX_MARKS = 1000
ForestryAI.CUT_HEIGHT = 0.4
ForestryAI.PLANE_SIZE = 3.0
ForestryAI.WALK_SPEED = 4.5
ForestryAI.CARRY_SPEED = 14.0
ForestryAI.PILE_COLUMNS = 5
ForestryAI.PILE_SPACING = 0.85
ForestryAI.MIN_REMAINDER = 0.6
ForestryAI.DELIMB_SIZE = 8.0
ForestryAI.DELIMB_ANGLES = 12
ForestryAI.DELIMB_STEP = 0.4

ForestryAI.CMD_MARK = 1
ForestryAI.CMD_PILE = 2
ForestryAI.CMD_TOGGLE = 3
ForestryAI.CMD_LENGTH = 4
ForestryAI.CMD_CLEAR = 5
ForestryAI.CMD_FLIP = 6
ForestryAI.CMD_UNPILE = 7
ForestryAI.CMD_MARKAREA = 8
ForestryAI.CMD_UNMARKAREA = 9
ForestryAI.CMD_SETTING = 10
ForestryAI.CMD_STUMP = 11
ForestryAI.CMD_STUMPAREA = 12
ForestryAI.CMD_MARKFARMLAND = 13

ForestryAI.marks = {}
-- only warnings and errors go to the game log; set DEBUG to true for details
ForestryAI.DEBUG = false
function ForestryAI.debugLog(...)
    if ForestryAI.DEBUG then
        Logging.info(...)
    end
end

-- wood triggers (sawmill, wood selling points) that have seen logs; used to process pile logs automatically
ForestryAI.woodTriggers = {}
ForestryAI.lastPlaceTime = -1000000
ForestryAI.woodTimer = 0

function ForestryAI.onWoodTriggerCallback(trigger)
    if g_server ~= nil and trigger ~= nil then
        ForestryAI.woodTriggers[trigger] = true
    end
end

if WoodUnloadTrigger ~= nil and WoodUnloadTrigger.woodTriggerCallback ~= nil then
    WoodUnloadTrigger.woodTriggerCallback = Utils.appendedFunction(WoodUnloadTrigger.woodTriggerCallback, ForestryAI.onWoodTriggerCallback)
end

-- stumps are searched again at the base of every felled tree, the cut result list alone is not reliable
ForestryAI.stumpSweeps = {}

function ForestryAI.sweepStumpsAt(x, y, z)
    ForestryAI.areaHits = {}
    overlapSphere(x, y + 0.3, z, 1.3, "onAreaOverlap", ForestryAI, CollisionFlag.TREE, true, true, true, true)
    local hits = ForestryAI.areaHits
    ForestryAI.areaHits = nil
    for shape, _ in pairs(hits or {}) do
        if entityExists(shape) and getRigidBodyType(shape) == RigidBodyType.STATIC then
            local sizeA, sizeB, sizeC = getSplitShapeStats(shape)
            if sizeA ~= nil and math.max(sizeA, sizeB, sizeC) < 2.5 then
                ForestryAI.removeStump(shape)
            end
        end
    end
end

function ForestryAI.updateStumpSweeps()
    local now = g_time or 0
    local i = 1
    while i <= #ForestryAI.stumpSweeps do
        local sweep = ForestryAI.stumpSweeps[i]
        if now >= sweep.time then
            ForestryAI.sweepStumpsAt(sweep.x, sweep.y, sweep.z)
            sweep.pass = sweep.pass + 1
            if sweep.pass >= 3 then
                table.remove(ForestryAI.stumpSweeps, i)
            else
                sweep.time = now + 1500
                i = i + 1
            end
        else
            i = i + 1
        end
    end
end

function ForestryAI.updateWoodTriggers(dt)
    ForestryAI.woodTimer = ForestryAI.woodTimer + dt
    if ForestryAI.woodTimer < 1500 then
        return
    end
    ForestryAI.woodTimer = 0
    -- only while the crew works or just placed a log, so logs of the player are never touched
    if not ForestryAI.running and (g_time or 0) - ForestryAI.lastPlaceTime > 60000 then
        return
    end
    for trigger, _ in pairs(ForestryAI.woodTriggers) do
        if trigger.triggerNode == nil or trigger.triggerNode == 0 then
            ForestryAI.woodTriggers[trigger] = nil
        elseif trigger.woodInTrigger ~= nil and next(trigger.woodInTrigger) ~= nil and not trigger.autoUnload then
            trigger:processWood(ForestryAI.getFarmId())
        end
    end
end

ForestryAI.piles = {}
ForestryAI.MAX_PILES = 8
ForestryAI.logLength = 5
ForestryAI.running = false
ForestryAI.paused = false
ForestryAI.status = "Idle"
ForestryAI.fellSign = 1

ForestryAI.CREW_COUNT = 8
ForestryAI.RADII = {15, 30, 50, 80, 2000}
ForestryAI.DIAMETERS = {0, 0.2, 0.3, 0.4, 0.5}
ForestryAI.CREW_SIZES = {1, 2, 3, 4, 6, 8}
ForestryAI.SPEEDS = {1, 1.5, 2, 3, 10, 20, 50}
ForestryAI.settings = {radius = 30, minDiameter = 0, species = "", crew = 4, speed = 1, fee = 0}
ForestryAI.report = ""
ForestryAI.reportUntil = 0
ForestryAI.stats = {trees = 0, logs = {}, cost = 0}
ForestryAI.speciesCache = nil
function ForestryAI.newWorker()
    return {
        phase = "idle",
        timer = 0,
        elapsed = 0,
        calm = 0,
        x = 0,
        z = 0,
        mark = nil,
        trunk = nil,
        current = nil,
        logs = {},
        carryIndex = 1,
        logLen = {}
    }
end

ForestryAI.crews = {}
for i = 1, ForestryAI.CREW_COUNT do
    ForestryAI.crews[i] = ForestryAI.newWorker()
end
-- the worker that is processed right now (all crew functions use this one)
ForestryAI.crew = ForestryAI.crews[1]

-- piles of the best matching length; with several of them every worker gets its own pile
function ForestryAI.choosePile(length, worker)
    local bestDiff = math.huge
    for _, pile in ipairs(ForestryAI.piles) do
        local diff = math.abs(pile.length - (length or ForestryAI.logLength))
        if diff < bestDiff then
            bestDiff = diff
        end
    end
    local matching = {}
    for _, pile in ipairs(ForestryAI.piles) do
        local diff = math.abs(pile.length - (length or ForestryAI.logLength))
        if diff <= bestDiff + 0.001 then
            table.insert(matching, pile)
        end
    end
    if #matching == 0 then
        return nil
    end
    local index = 1
    if worker ~= nil then
        for i, other in ipairs(ForestryAI.crews) do
            if other == worker then
                index = i
                break
            end
        end
    end
    return matching[((index - 1) % #matching) + 1]
end

function ForestryAI.nearestPile(x, z)
    local best = nil
    local bestDist = math.huge
    for _, pile in ipairs(ForestryAI.piles) do
        local dx = pile.x - x
        local dz = pile.z - z
        local dist = dx * dx + dz * dz
        if dist < bestDist then
            bestDist = dist
            best = pile
        end
    end
    return best
end

-- cut lengths that have a pile, longest first
function ForestryAI.getCutLengths()
    local lengths = {}
    for _, pile in ipairs(ForestryAI.piles) do
        table.insert(lengths, pile.length)
    end
    table.sort(lengths, function(a, b) return a > b end)
    return lengths
end

function ForestryAI.allIdle()
    for _, worker in ipairs(ForestryAI.crews) do
        if worker.phase ~= "idle" then
            return false
        end
    end
    return true
end


----------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------

ForestryAICommandEvent = {}
local ForestryAICommandEvent_mt = Class(ForestryAICommandEvent, Event)
if type(InitEventClass) == "function" then
    InitEventClass(ForestryAICommandEvent, "ForestryAICommandEvent")
    ForestryAI.eventsReady = true
end

function ForestryAICommandEvent.emptyNew()
    return Event.new(ForestryAICommandEvent_mt)
end

function ForestryAICommandEvent.new(cmd, shape, x, z, dx, dz, value, y1, y2)
    local self = ForestryAICommandEvent.emptyNew()
    self.cmd = cmd
    self.shape = shape or 0
    self.x = x or 0
    self.z = z or 0
    self.dx = dx or 0
    self.dz = dz or 1
    self.value = value or 0
    self.y1 = y1 or 0
    self.y2 = y2 or 0
    return self
end

function ForestryAICommandEvent:readStream(streamId, connection)
    self.cmd = streamReadUInt8(streamId)
    if self.cmd == ForestryAI.CMD_MARK then
        self.shape = readSplitShapeIdFromStream(streamId)
    end
    self.x = streamReadFloat32(streamId)
    self.z = streamReadFloat32(streamId)
    self.dx = streamReadFloat32(streamId)
    self.dz = streamReadFloat32(streamId)
    self.value = streamReadFloat32(streamId)
    self.y1 = streamReadFloat32(streamId)
    self.y2 = streamReadFloat32(streamId)
    self:run(connection)
end

function ForestryAICommandEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.cmd)
    if self.cmd == ForestryAI.CMD_MARK then
        writeSplitShapeIdToStream(streamId, self.shape)
    end
    streamWriteFloat32(streamId, self.x)
    streamWriteFloat32(streamId, self.z)
    streamWriteFloat32(streamId, self.dx)
    streamWriteFloat32(streamId, self.dz)
    streamWriteFloat32(streamId, self.value)
    streamWriteFloat32(streamId, self.y1)
    streamWriteFloat32(streamId, self.y2)
end

function ForestryAICommandEvent:run(connection)
    if not connection:getIsServer() then
        ForestryAI.execute(self.cmd, self.shape, self.x, self.z, self.dx, self.dz, self.value, self.y1, self.y2)
    end
end

ForestryAISyncEvent = {}
local ForestryAISyncEvent_mt = Class(ForestryAISyncEvent, Event)
if type(InitEventClass) == "function" then
    InitEventClass(ForestryAISyncEvent, "ForestryAISyncEvent")
end

function ForestryAISyncEvent.emptyNew()
    return Event.new(ForestryAISyncEvent_mt)
end

ForestryAISoundEvent = {}
local ForestryAISoundEvent_mt = Class(ForestryAISoundEvent, Event)
if type(InitEventClass) == "function" then
    InitEventClass(ForestryAISoundEvent, "ForestryAISoundEvent")
end

function ForestryAISoundEvent.emptyNew()
    return Event.new(ForestryAISoundEvent_mt)
end

function ForestryAISoundEvent.new(on, x, y, z)
    local self = ForestryAISoundEvent.emptyNew()
    self.on = on
    self.x = x or 0
    self.y = y or 0
    self.z = z or 0
    return self
end

function ForestryAISoundEvent:readStream(streamId, connection)
    self.on = streamReadBool(streamId)
    self.x = streamReadFloat32(streamId)
    self.y = streamReadFloat32(streamId)
    self.z = streamReadFloat32(streamId)
    self:run(connection)
end

function ForestryAISoundEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.on)
    streamWriteFloat32(streamId, self.x)
    streamWriteFloat32(streamId, self.y)
    streamWriteFloat32(streamId, self.z)
end

function ForestryAISoundEvent:run(connection)
    if g_server == nil then
        ForestryAI.playSaw(self.on, self.x, self.y, self.z)
    end
end

function ForestryAISyncEvent.new()
    return ForestryAISyncEvent.emptyNew()
end

function ForestryAISyncEvent:readStream(streamId, connection)
    local marks = {}
    local numMarks = streamReadUInt16(streamId)
    for i = 1, numMarks do
        local x = streamReadFloat32(streamId)
        local y = streamReadFloat32(streamId)
        local z = streamReadFloat32(streamId)
        table.insert(marks, {x = x, y = y, z = z})
    end
    local piles = {}
    local numPiles = streamReadUInt8(streamId)
    for i = 1, numPiles do
        local pile = {}
        pile.x = streamReadFloat32(streamId)
        pile.z = streamReadFloat32(streamId)
        pile.dx = streamReadFloat32(streamId)
        pile.dz = streamReadFloat32(streamId)
        pile.length = streamReadFloat32(streamId)
        pile.heights = {}
        table.insert(piles, pile)
    end
    local logLength = streamReadFloat32(streamId)
    local running = streamReadBool(streamId)
    local status = streamReadString(streamId)
    local settings = {}
    settings.radius = streamReadFloat32(streamId)
    settings.minDiameter = streamReadFloat32(streamId)
    settings.species = streamReadString(streamId)
    settings.crew = streamReadUInt8(streamId)
    settings.speed = streamReadFloat32(streamId)
    settings.fee = streamReadFloat32(streamId)
    local report = streamReadString(streamId)
    if g_server == nil then
        ForestryAI.settings = settings
        if report ~= ForestryAI.report and report ~= "" then
            ForestryAI.reportUntil = (g_time or 0) + 40000
            ForestryAI.showMessage(report)
        end
        ForestryAI.report = report
        ForestryAI.marks = marks
        ForestryAI.piles = piles
        ForestryAI.logLength = logLength
        ForestryAI.running = running
        ForestryAI.status = status
    end
end

function ForestryAISyncEvent:writeStream(streamId, connection)
    local numMarks = math.min(#ForestryAI.marks, ForestryAI.MAX_MARKS)
    streamWriteUInt16(streamId, numMarks)
    for i = 1, numMarks do
        local mark = ForestryAI.marks[i]
        streamWriteFloat32(streamId, mark.x)
        streamWriteFloat32(streamId, mark.y)
        streamWriteFloat32(streamId, mark.z)
    end
    local numPiles = math.min(#ForestryAI.piles, ForestryAI.MAX_PILES)
    streamWriteUInt8(streamId, numPiles)
    for i = 1, numPiles do
        local pile = ForestryAI.piles[i]
        streamWriteFloat32(streamId, pile.x)
        streamWriteFloat32(streamId, pile.z)
        streamWriteFloat32(streamId, pile.dx)
        streamWriteFloat32(streamId, pile.dz)
        streamWriteFloat32(streamId, pile.length)
    end
    streamWriteFloat32(streamId, ForestryAI.logLength)
    streamWriteBool(streamId, ForestryAI.running)
    streamWriteString(streamId, ForestryAI.status)
    local settings = ForestryAI.settings
    streamWriteFloat32(streamId, settings.radius)
    streamWriteFloat32(streamId, settings.minDiameter)
    streamWriteString(streamId, settings.species)
    streamWriteUInt8(streamId, settings.crew)
    streamWriteFloat32(streamId, settings.speed)
    streamWriteFloat32(streamId, settings.fee)
    streamWriteString(streamId, ForestryAI.report)
end

function ForestryAISyncEvent:run(connection)
end

----------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------

function ForestryAI.getFarmId()
    local farmId = g_currentMission:getFarmId()
    if farmId == nil or farmId == 0 then
        farmId = 1
    end
    return farmId
end

function ForestryAI.broadcast()
    if g_server ~= nil and ForestryAI.eventsReady then
        g_server:broadcastEvent(ForestryAISyncEvent.new(), false)
    end
end

function ForestryAI.setStatus(text)
    if ForestryAI.status ~= text then
        ForestryAI.status = text
        ForestryAI.debugLog("[ForestryAI] %s", text)
        ForestryAI.broadcast()
    end
end

function ForestryAI.sendCommand(cmd, shape, x, z, dx, dz, value, y1, y2)
    if g_server ~= nil then
        ForestryAI.execute(cmd, shape, x, z, dx, dz, value, y1, y2)
    elseif g_client ~= nil and ForestryAI.eventsReady then
        g_client:getServerConnection():sendEvent(ForestryAICommandEvent.new(cmd, shape, x, z, dx, dz, value, y1, y2))
    end
end

function ForestryAI.getCameraRay()
    local camera = g_cameraManager:getActiveCamera()
    if camera == nil or camera == 0 then
        return nil
    end
    local x, y, z = getWorldTranslation(camera)
    local dx, dy, dz = localDirectionToWorld(camera, 0, 0, -1)
    return x, y, z, dx, dy, dz
end

function ForestryAI.findTreeInView()
    local x, y, z, dx, dy, dz = ForestryAI.getCameraRay()
    if x == nil then
        return nil
    end
    ForestryAI.rayShape = nil
    raycastClosest(x, y, z, dx, dy, dz, 40, "onTreeRaycast", ForestryAI, CollisionFlag.TREE)
    return ForestryAI.rayShape
end

function ForestryAI:onTreeRaycast(hitObjectId, x, y, z, distance)
    if hitObjectId ~= nil and hitObjectId ~= 0 and entityExists(hitObjectId) then
        if getHasClassId(hitObjectId, ClassIds.MESH_SPLIT_SHAPE) then
            if getRigidBodyType(hitObjectId) == RigidBodyType.STATIC then
                ForestryAI.rayShape = hitObjectId
                ForestryAI.rayX = x
                ForestryAI.rayY = y
                ForestryAI.rayZ = z
            end
        end
    end
end

function ForestryAI.showMessage(text)
    if g_currentMission ~= nil and g_currentMission.showBlinkingWarning ~= nil then
        g_currentMission:showBlinkingWarning(text, 2500)
    end
end

function ForestryAI.findMarkIndexByShape(shape)
    for i, mark in ipairs(ForestryAI.marks) do
        if mark.shape == shape then
            return i
        end
    end
    return nil
end

function ForestryAI.isOwnLand(x, z)
    if g_farmlandManager == nil then
        return true
    end
    local farmlandId = g_farmlandManager:getFarmlandIdAtWorldPosition(x, z)
    if farmlandId == nil or farmlandId == 0 then
        return false
    end
    return g_farmlandManager:getFarmlandOwner(farmlandId) == ForestryAI.getFarmId()
end

function ForestryAI.markShape(shape, toggle, view)
    if g_server == nil or shape == nil or shape == 0 or not entityExists(shape) then
        return
    end
    local index = ForestryAI.findMarkIndexByShape(shape)
    if index ~= nil then
        if toggle then
            table.remove(ForestryAI.marks, index)
            ForestryAI.setStatus("Tree unmarked (" .. #ForestryAI.marks .. " marked)")
        end
    elseif #ForestryAI.marks < ForestryAI.MAX_MARKS then
        local bx, by, bz = getWorldTranslation(shape)
        if not ForestryAI.isOwnLand(bx, bz) then
            ForestryAI.setStatus("This tree is not on your land")
            ForestryAI.broadcast()
            return
        end
        table.insert(ForestryAI.marks, {shape = shape, x = bx, y = by, z = bz})
        ForestryAI.paused = false
        ForestryAI.setStatus("Tree marked (" .. #ForestryAI.marks .. " marked)")
        if view ~= nil then
            ForestryAI.paintMarker(shape, view)
        end
    end
    ForestryAI.broadcast()
end

function ForestryAI.getCrossTypeIndex()
    local system = g_currentMission.treeMarkerSystem
    if system == nil then
        return 1
    end
    local numTypes = system:getNumOfTreeMarkerTypes()
    for i = 1, numTypes do
        local markerType = system:getTreeMarkerTypeByIndex(i)
        if markerType ~= nil and markerType.iconFilename ~= nil then
            if string.find(string.lower(markerType.iconFilename), "cross", 1, true) ~= nil then
                return i
            end
        end
    end
    return 1
end

-- paints the same white marker the spray can paints
function ForestryAI.paintMarker(shape, view)
    local system = g_currentMission.treeMarkerSystem
    if system == nil or system.addTreeMarkerCameraBased == nil then
        return
    end
    system:addTreeMarkerCameraBased(shape, ForestryAI.getCrossTypeIndex(), 1, 1, 1, 1, view.camX, view.camY, view.camZ, view.hitX, view.hitY, view.hitZ, false)
end

-- called after the game's spray can marks a tree
function ForestryAI.onSprayMarker(treeMarkerSystem, splitShapeId, treeMarkerTypeIndex)
    if g_server == nil then
        return
    end
    if type(splitShapeId) ~= "number" or splitShapeId == 0 or not entityExists(splitShapeId) then
        return
    end
    if not getHasClassId(splitShapeId, ClassIds.MESH_SPLIT_SHAPE) then
        return
    end
    if getRigidBodyType(splitShapeId) ~= RigidBodyType.STATIC then
        return
    end
    ForestryAI.markShape(splitShapeId, false)
end

if TreeMarkerSystem ~= nil and TreeMarkerSystem.addTreeMarkerCameraBased ~= nil then
    TreeMarkerSystem.addTreeMarkerCameraBased = Utils.appendedFunction(TreeMarkerSystem.addTreeMarkerCameraBased, ForestryAI.onSprayMarker)
else
    Logging.warning("[ForestryAI] TreeMarkerSystem not found, spray can marking is not available")
end

----------------------------------------------------------------------------------------------
-- Command execution (server)
----------------------------------------------------------------------------------------------

function ForestryAI.getSpeciesList()
    if ForestryAI.speciesCache == nil then
        local list = {}
        local seen = {}
        if g_splitShapeManager ~= nil and g_splitShapeManager.getSplitTypeByIndex ~= nil then
            for index = 1, 80 do
                local splitType = g_splitShapeManager:getSplitTypeByIndex(index)
                if splitType ~= nil and splitType.name ~= nil and not seen[splitType.name] then
                    seen[splitType.name] = true
                    table.insert(list, splitType.name)
                end
            end
        end
        table.sort(list)
        ForestryAI.speciesCache = list
    end
    return ForestryAI.speciesCache
end

function ForestryAI.getSpeciesName(shape)
    if getSplitType == nil or g_splitShapeManager == nil then
        return nil
    end
    local index = getSplitType(shape)
    if index == nil or index == 0 then
        return nil
    end
    local splitType = g_splitShapeManager:getSplitTypeByIndex(index)
    if splitType == nil then
        return nil
    end
    return splitType.name
end

-- trunk thickness in meters at about chest height, nil when it cannot be measured
function ForestryAI.measureDiameter(shape)
    local bx, by, bz = getWorldTranslation(shape)
    local size = 3.0
    local minY, maxY, minZ, maxZ = testSplitShape(shape, bx - size * 0.5, by + 1.3, bz - size * 0.5, 0, -1, 0, 1, 0, 0, size, size)
    if minY == nil or maxY == nil or minZ == nil or maxZ == nil then
        return nil
    end
    return math.max(maxY - minY, maxZ - minZ)
end

function ForestryAI.passesFilters(shape)
    local settings = ForestryAI.settings
    if settings.species ~= "" then
        local name = ForestryAI.getSpeciesName(shape)
        if name ~= settings.species then
            return false
        end
    end
    if settings.minDiameter > 0 then
        local diameter = ForestryAI.measureDiameter(shape)
        if diameter ~= nil and diameter < settings.minDiameter then
            return false
        end
    end
    return true
end

function ForestryAI:onAreaOverlap(hitObjectId, x, y, z, distance)
    if hitObjectId ~= nil and hitObjectId ~= 0 and entityExists(hitObjectId) then
        if getHasClassId(hitObjectId, ClassIds.MESH_SPLIT_SHAPE) and getRigidBodyType(hitObjectId) == RigidBodyType.STATIC then
            ForestryAI.areaHits[hitObjectId] = true
        end
    end
    return true
end

function ForestryAI.markArea(x, z)
    local radius = ForestryAI.settings.radius
    local py = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    ForestryAI.areaHits = {}
    overlapSphere(x, py + 20, z, math.max(radius, 25), "onAreaOverlap", ForestryAI, CollisionFlag.TREE, true, true, true, true)
    local added = 0
    local skipped = 0
    local foreign = 0
    local ordered = {}
    for shape, _ in pairs(ForestryAI.areaHits) do
        if entityExists(shape) then
            local bx, by, bz = getWorldTranslation(shape)
            local dx, dz = bx - x, bz - z
            table.insert(ordered, {shape = shape, d = dx * dx + dz * dz})
        end
    end
    table.sort(ordered, function(a, b) return a.d < b.d end)
    for _, entry in ipairs(ordered) do
        local shape = entry.shape
        if ForestryAI.findMarkIndexByShape(shape) == nil then
            local bx, by, bz = getWorldTranslation(shape)
            local dx, dz = bx - x, bz - z
            if dx * dx + dz * dz <= radius * radius then
                if #ForestryAI.marks >= ForestryAI.MAX_MARKS then
                    skipped = skipped + 1
                elseif not ForestryAI.isOwnLand(bx, bz) then
                    foreign = foreign + 1
                elseif ForestryAI.passesFilters(shape) then
                    table.insert(ForestryAI.marks, {shape = shape, x = bx, y = by, z = bz})
                    added = added + 1
                end
            end
        end
    end
    ForestryAI.areaHits = nil
    ForestryAI.paused = false
    ForestryAI.setStatus(string.format("Area marked: %d trees added, %d not on your land (%d marked)", added, foreign, #ForestryAI.marks))
end

-- marks every tree on the farmland the player stands on
function ForestryAI.markFarmland(x, z)
    if g_farmlandManager == nil then
        return
    end
    local farmlandId = g_farmlandManager:getFarmlandIdAtWorldPosition(x, z)
    if farmlandId == nil or farmlandId == 0 then
        ForestryAI.setStatus("You are not standing on a farmland")
        return
    end
    if g_farmlandManager:getFarmlandOwner(farmlandId) ~= ForestryAI.getFarmId() then
        ForestryAI.setStatus(string.format("Farmland %d is not yours", farmlandId))
        return
    end
    local py = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    ForestryAI.areaHits = {}
    overlapSphere(x, py + 20, z, 1000, "onAreaOverlap", ForestryAI, CollisionFlag.TREE, true, true, true, true)
    local ordered = {}
    for shape, _ in pairs(ForestryAI.areaHits) do
        if entityExists(shape) then
            local bx, by, bz = getWorldTranslation(shape)
            local dx, dz = bx - x, bz - z
            table.insert(ordered, {shape = shape, d = dx * dx + dz * dz})
        end
    end
    table.sort(ordered, function(a, b) return a.d < b.d end)
    local added = 0
    local skipped = 0
    for _, entry in ipairs(ordered) do
        local shape = entry.shape
        local bx, by, bz = getWorldTranslation(shape)
        if g_farmlandManager:getFarmlandIdAtWorldPosition(bx, bz) == farmlandId and ForestryAI.findMarkIndexByShape(shape) == nil then
            if #ForestryAI.marks >= ForestryAI.MAX_MARKS then
                skipped = skipped + 1
            elseif ForestryAI.passesFilters(shape) then
                table.insert(ForestryAI.marks, {shape = shape, x = bx, y = by, z = bz})
                added = added + 1
            end
        end
    end
    ForestryAI.areaHits = nil
    ForestryAI.paused = false
    ForestryAI.setStatus(string.format("Farmland %d marked: %d trees added (%d marked, %d over the limit)", farmlandId, added, #ForestryAI.marks, skipped))
end

function ForestryAI.unmarkArea(x, z)
    local radius = ForestryAI.settings.radius
    local kept = {}
    local removed = 0
    for _, mark in ipairs(ForestryAI.marks) do
        local dx, dz = mark.x - x, mark.z - z
        if dx * dx + dz * dz <= radius * radius then
            removed = removed + 1
        else
            table.insert(kept, mark)
        end
    end
    ForestryAI.marks = kept
    ForestryAI.setStatus(string.format("Area unmarked: %d trees removed (%d marked)", removed, #ForestryAI.marks))
end

function ForestryAI.cycleValue(list, current, dir)
    local index = 1
    for i, entry in ipairs(list) do
        if math.abs(entry - current) < 0.001 then
            index = i
        end
    end
    local nextIndex = index + ((dir or 1) < 0 and -1 or 1)
    if nextIndex > #list then
        nextIndex = 1
    elseif nextIndex < 1 then
        nextIndex = #list
    end
    return list[nextIndex]
end

function ForestryAI.changeSetting(id, amount)
    local settings = ForestryAI.settings
    local dir = (id ~= 6 and amount ~= nil and amount < 0) and -1 or 1
    if id == 1 then
        settings.radius = ForestryAI.cycleValue(ForestryAI.RADII, settings.radius, dir)
        ForestryAI.setStatus(string.format("Area radius %.0f m", settings.radius))
    elseif id == 2 then
        settings.minDiameter = ForestryAI.cycleValue(ForestryAI.DIAMETERS, settings.minDiameter, dir)
        if settings.minDiameter > 0 then
            ForestryAI.setStatus(string.format("Marking only trunks thicker than %.0f cm", settings.minDiameter * 100))
        else
            ForestryAI.setStatus("Thickness filter off")
        end
    elseif id == 3 then
        local list = ForestryAI.getSpeciesList()
        local current = 0
        if settings.species ~= "" then
            for i, name in ipairs(list) do
                if name == settings.species then
                    current = i
                end
            end
        end
        local nextIndex = current + dir
        if nextIndex > #list then
            nextIndex = 0
        elseif nextIndex < 0 then
            nextIndex = #list
        end
        if nextIndex == 0 or #list == 0 then
            settings.species = ""
            ForestryAI.setStatus("Species filter off (all species)")
        else
            settings.species = list[nextIndex]
            ForestryAI.setStatus("Marking only species: " .. settings.species)
        end
    elseif id == 4 then
        settings.crew = ForestryAI.cycleValue(ForestryAI.CREW_SIZES, settings.crew, dir)
        ForestryAI.setStatus(string.format("Crew size %d workers", settings.crew))
    elseif id == 5 then
        settings.speed = ForestryAI.cycleValue(ForestryAI.SPEEDS, settings.speed, dir)
        ForestryAI.setStatus(string.format("Animation speed x%.1f", settings.speed))
    elseif id == 6 then
        settings.fee = math.max(0, math.min(100000, amount or 0))
        ForestryAI.setStatus(string.format("Fee per felled tree: %.0f", settings.fee))
    end
end

function ForestryAI.buildReport()
    local stats = ForestryAI.stats
    local lengths = {}
    for length, _ in pairs(stats.logs) do
        table.insert(lengths, length)
    end
    table.sort(lengths, function(a, b) return a > b end)
    local parts = {}
    for _, length in ipairs(lengths) do
        table.insert(parts, string.format("%d logs of %.0f m", stats.logs[length], length))
    end
    local text = string.format("Report: %d trees felled", stats.trees)
    if #parts > 0 then
        text = text .. ", " .. table.concat(parts, ", ")
    end
    if stats.cost > 0 then
        text = text .. string.format(", cost %.0f", stats.cost)
    end
    return text
end

-- a stump is a standing (static) split shape that is low and thick enough not to be a sapling
function ForestryAI.isStump(shape)
    if shape == nil or shape == 0 or not entityExists(shape) then
        return false
    end
    if getRigidBodyType(shape) ~= RigidBodyType.STATIC then
        return false
    end
    local sizeA, sizeB, sizeC = getSplitShapeStats(shape)
    if sizeA == nil then
        return false
    end
    local sizes = {sizeA, sizeB, sizeC}
    table.sort(sizes)
    return sizes[3] < 1.6 and sizes[2] >= 0.2
end

function ForestryAI.removeStump(shape)
    local bx, by, bz = getWorldTranslation(shape)
    if g_currentMission ~= nil then
        g_currentMission:removeKnownSplitShape(shape)
    end
    if g_treePlantManager ~= nil and g_treePlantManager.removingSplitShape ~= nil then
        g_treePlantManager:removingSplitShape(shape)
    end
    if g_densityMapHeightManager ~= nil then
        g_densityMapHeightManager:setCollisionMapAreaDirty(bx - 3, bz - 3, bx + 3, bz + 3, true)
    end
    -- split shapes must be removed with deleteSplitShape, a plain delete leaves the stump behind
    if deleteSplitShape ~= nil then
        deleteSplitShape(shape)
    else
        delete(shape)
    end
end

ForestryAI.stumpMarks = {}

function ForestryAI.markStumpsArea(x, z)
    local radius = ForestryAI.settings.radius
    local py = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    ForestryAI.areaHits = {}
    overlapSphere(x, py + 2, z, radius, "onAreaOverlap", ForestryAI, CollisionFlag.TREE, true, true, true, true)
    local added = 0
    local foreign = 0
    local known = {}
    for _, mark in ipairs(ForestryAI.stumpMarks) do
        known[mark.shape] = true
    end
    for shape, _ in pairs(ForestryAI.areaHits) do
        if not known[shape] and ForestryAI.isStump(shape) then
            local bx, by, bz = getWorldTranslation(shape)
            local dx, dz = bx - x, bz - z
            if dx * dx + dz * dz <= radius * radius then
                if ForestryAI.isOwnLand(bx, bz) then
                    table.insert(ForestryAI.stumpMarks, {shape = shape, x = bx, y = by, z = bz})
                    added = added + 1
                else
                    foreign = foreign + 1
                end
            end
        end
    end
    ForestryAI.areaHits = nil
    ForestryAI.setStatus(string.format("Stumps marked: %d added, %d not on your land (%d marked, Ctrl+Alt+K removes them)", added, foreign, #ForestryAI.stumpMarks))
end

function ForestryAI.removeMarkedStumps()
    local removed = 0
    for _, mark in ipairs(ForestryAI.stumpMarks) do
        if ForestryAI.isStump(mark.shape) and ForestryAI.isOwnLand(mark.x, mark.z) then
            ForestryAI.removeStump(mark.shape)
            removed = removed + 1
        end
    end
    local total = #ForestryAI.stumpMarks
    ForestryAI.stumpMarks = {}
    if total == 0 then
        ForestryAI.setStatus("No stumps marked (Ctrl+Alt+Z marks them)")
    else
        ForestryAI.setStatus(string.format("Stumps removed: %d of %d", removed, total))
    end
end

function ForestryAI.execute(cmd, shape, x, z, dx, dz, value, y1, y2)
    if g_server == nil then
        return
    end

    if cmd == ForestryAI.CMD_MARK then
        ForestryAI.markShape(shape, true, {hitX = x, hitY = y1 or 0, hitZ = z, camX = dx, camY = y2 or 0, camZ = dz})
    elseif cmd == ForestryAI.CMD_PILE then
        local length = math.sqrt(dx * dx + dz * dz)
        if length < 0.001 then
            dx = 0
            dz = 1
        else
            dx = dx / length
            dz = dz / length
        end
        local pileLength = ForestryAI.logLength
        local newPile = {x = x, z = z, dx = dx, dz = dz, length = pileLength, heights = {}}
        local replaced = false
        for i, pile in ipairs(ForestryAI.piles) do
            if math.abs(pile.length - pileLength) < 0.01 then
                ForestryAI.piles[i] = newPile
                replaced = true
            end
        end
        if not replaced then
            if #ForestryAI.piles >= ForestryAI.MAX_PILES then
                table.remove(ForestryAI.piles, 1)
            end
            table.insert(ForestryAI.piles, newPile)
        end
        ForestryAI.setStatus(string.format("Pile for %.0f m logs set (%d piles)", pileLength, #ForestryAI.piles))
    elseif cmd == ForestryAI.CMD_TOGGLE then
        if ForestryAI.running then
            ForestryAI.running = false
            ForestryAI.paused = true
            ForestryAI.setStatus("Crew stopped")
        else
            ForestryAI.paused = false
            if #ForestryAI.piles == 0 then
                ForestryAI.setStatus("Set the pile spot first")
            elseif #ForestryAI.marks == 0 and ForestryAI.allIdle() then
                ForestryAI.setStatus("No marked trees (use the spray can)")
            else
                ForestryAI.startCrew()
            end
        end
    elseif cmd == ForestryAI.CMD_LENGTH then
        if value > 0.5 and value < 40 then
            ForestryAI.logLength = value
        else
            local nextIndex = 1
            for i, length in ipairs(ForestryAI.LENGTHS) do
                if math.abs(length - ForestryAI.logLength) < 0.01 then
                    nextIndex = i % #ForestryAI.LENGTHS + 1
                end
            end
            ForestryAI.logLength = ForestryAI.LENGTHS[nextIndex]
        end
        ForestryAI.setStatus(string.format("Log length %.1f m", ForestryAI.logLength))
    elseif cmd == ForestryAI.CMD_CLEAR then
        ForestryAI.marks = {}
        ForestryAI.stumpMarks = {}
        ForestryAI.setStatus("All marks cleared")
    elseif cmd == ForestryAI.CMD_UNPILE then
        local pile = ForestryAI.nearestPile(x, z)
        if pile == nil then
            ForestryAI.setStatus("No pile to remove")
        else
            for i, entry in ipairs(ForestryAI.piles) do
                if entry == pile then
                    table.remove(ForestryAI.piles, i)
                    break
                end
            end
            ForestryAI.setStatus(string.format("Pile for %.0f m logs removed (%d piles)", pile.length, #ForestryAI.piles))
        end
    elseif cmd == ForestryAI.CMD_STUMP then
        ForestryAI.removeMarkedStumps()
    elseif cmd == ForestryAI.CMD_STUMPAREA then
        ForestryAI.markStumpsArea(x, z)
    elseif cmd == ForestryAI.CMD_MARKFARMLAND then
        ForestryAI.markFarmland(x, z)
    elseif cmd == ForestryAI.CMD_MARKAREA then
        ForestryAI.markArea(x, z)
    elseif cmd == ForestryAI.CMD_UNMARKAREA then
        ForestryAI.unmarkArea(x, z)
    elseif cmd == ForestryAI.CMD_SETTING then
        ForestryAI.changeSetting(math.floor(value + 0.5), y1)
    elseif cmd == ForestryAI.CMD_FLIP then
        ForestryAI.fellSign = -ForestryAI.fellSign
        ForestryAI.setStatus("Fell direction flipped")
    end

    ForestryAI.broadcast()
end

----------------------------------------------------------------------------------------------
-- Crew simulation (server)
----------------------------------------------------------------------------------------------

function ForestryAI.startCrew()
    ForestryAI.running = true
    ForestryAI.batchIndex = 0
    ForestryAI.batchTotal = math.ceil(#ForestryAI.marks / ForestryAI.settings.crew)
    ForestryAI.stats = {trees = 0, logs = {}, cost = 0}
    if #ForestryAI.piles > 0 then
        for _, worker in ipairs(ForestryAI.crews) do
            if worker.phase == "idle" then
                worker.x = ForestryAI.piles[1].x
                worker.z = ForestryAI.piles[1].z
            end
        end
    end
    ForestryAI.setStatus(string.format("Crew started: %d trees, %d batches", #ForestryAI.marks, ForestryAI.batchTotal))
end

function ForestryAI.finishTree()
    local crew = ForestryAI.crew
    crew.mark = nil
    crew.trunk = nil
    crew.current = nil
    crew.logs = {}
    crew.logLen = {}
    crew.carryIndex = 1
    crew.carryWait = nil
    crew.delimbed = nil
    crew.phase = "idle"
    crew.timer = 0
end

function ForestryAI.distance2D(x1, z1, x2, z2)
    local dx = x2 - x1
    local dz = z2 - z1
    return math.sqrt(dx * dx + dz * dz)
end

function ForestryAI.pickNextMark()
    local crew = ForestryAI.crew
    local bestIndex = nil
    local bestDistance = math.huge
    for i, mark in ipairs(ForestryAI.marks) do
        local distance = ForestryAI.distance2D(crew.x, crew.z, mark.x, mark.z)
        if distance < bestDistance then
            bestDistance = distance
            bestIndex = i
        end
    end
    if bestIndex == nil then
        return nil, 0
    end
    local mark = ForestryAI.marks[bestIndex]
    table.remove(ForestryAI.marks, bestIndex)
    ForestryAI.broadcast()
    return mark, bestDistance
end

function ForestryAI.fellTree(mark)
    local shape = mark.shape
    if shape == nil or not entityExists(shape) or getRigidBodyType(shape) ~= RigidBodyType.STATIC then
        return nil, "Tree no longer exists"
    end

    local farmId = ForestryAI.getFarmId()
    local bx, by, bz = getWorldTranslation(shape)

    if not ForestryAI.isOwnLand(bx, bz) then
        return nil, "Tree is not on your land"
    end

    if g_splitShapeManager ~= nil and not g_splitShapeManager:getIsShapeCutAllowed(bx, bz, shape, farmId) then
        return nil, "Tree is on land you cannot cut"
    end

    local dx, dz
    local fallPile = ForestryAI.nearestPile(bx, bz)
    if fallPile ~= nil then
        dx = fallPile.x - bx
        dz = fallPile.z - bz
    else
        dx = bx - ForestryAI.crew.x
        dz = bz - ForestryAI.crew.z
    end
    local length = math.sqrt(dx * dx + dz * dz)
    if length < 0.01 then
        dx = 1
        dz = 0
    else
        dx = dx / length
        dz = dz / length
    end

    local yx = dx * ForestryAI.fellSign
    local yz = dz * ForestryAI.fellSign
    local zx = -yz
    local zz = yx
    local size = ForestryAI.PLANE_SIZE
    local cy = by + ForestryAI.CUT_HEIGHT

    -- origin at a corner of the cut rectangle so the trunk is covered
    local ox = bx - yx * size * 0.5 - zx * size * 0.5
    local oy = cy
    local oz = bz - yz * size * 0.5 - zz * size * 0.5

    local minY = testSplitShape(shape, ox, oy, oz, 0, -1, 0, yx, 0, yz, size, size)
    if minY == nil then
        ox = bx
        oz = bz
        minY = testSplitShape(shape, ox, oy, oz, 0, -1, 0, yx, 0, yz, size, size)
    end
    if minY == nil then
        return nil, "Could not place the felling cut"
    end

    ChainsawUtil.cutSplitShape(shape, ox, oy, oz, 0, -1, 0, yx, 0, yz, size, size, farmId)

    local trunk = nil
    local stumps = {}
    if ChainsawUtil.curSplitShapes ~= nil then
        for _, part in ipairs(ChainsawUtil.curSplitShapes) do
            if entityExists(part.shape) then
                if getRigidBodyType(part.shape) == RigidBodyType.DYNAMIC then
                    trunk = part.shape
                elseif getRigidBodyType(part.shape) == RigidBodyType.STATIC or part.isBelow == true then
                    table.insert(stumps, part.shape)
                end
            end
        end
    end
    table.insert(ForestryAI.stumpSweeps, {x = bx, y = by, z = bz, time = (g_time or 0) + 300, pass = 0})
    -- remove the stump left behind by the felling cut automatically
    if trunk ~= nil then
        for _, stump in ipairs(stumps) do
            if entityExists(stump) then
                ForestryAI.removeStump(stump)
            end
        end
    end
    if trunk == nil then
        return nil, "Felling cut failed"
    end
    return trunk, nil
end

function ForestryAI.addLog(crew, shape, length)
    if shape == nil or not entityExists(shape) then
        return
    end
    if length == nil then
        local ox, oy, oz = getWorldTranslation(shape)
        local ax, ay, az = localDirectionToWorld(shape, 0, 1, 0)
        local below, above = getSplitShapePlaneExtents(shape, ox, oy, oz, ax, ay, az)
        if below ~= nil and above ~= nil then
            length = below + above
        end
    end
    table.insert(crew.logs, shape)
    crew.logLen[shape] = length
end

function ForestryAI.cutNextLog()
    local crew = ForestryAI.crew
    local shape = crew.current
    if shape == nil or not entityExists(shape) then
        crew.phase = "carry"
        crew.timer = 0
        crew.carryIndex = 1
        return
    end

    local ax, ay, az = localDirectionToWorld(shape, 0, 1, 0)
    local ox, oy, oz = getWorldTranslation(shape)

    if math.abs(ay) >= 0.8 then
        -- trunk is not lying down, do not cut it
        ForestryAI.addLog(crew, shape, nil)
        crew.current = nil
        crew.phase = "carry"
        crew.timer = 0
        crew.carryIndex = 1
        return
    end

    local below, above = getSplitShapePlaneExtents(shape, ox, oy, oz, ax, ay, az)
    if below == nil or above == nil then
        ForestryAI.addLog(crew, shape, nil)
        crew.current = nil
        crew.phase = "carry"
        crew.timer = 0
        crew.carryIndex = 1
        return
    end

    local total = below + above
    local logLength = nil
    for _, length in ipairs(ForestryAI.getCutLengths()) do
        if total >= length + ForestryAI.MIN_REMAINDER then
            logLength = length
            break
        end
    end
    if logLength == nil then
        ForestryAI.addLog(crew, shape, nil)
        crew.current = nil
        crew.phase = "carry"
        crew.timer = 0
        crew.carryIndex = 1
        return
    end

    local offset = logLength - below
    local px = ox + ax * offset
    local py = oy + ay * offset
    local pz = oz + az * offset

    local zx, zy, zz = localDirectionToWorld(shape, 0, 0, 1)
    -- second plane axis
    local cx = ay * zz - az * zy
    local cy = az * zx - ax * zz
    local cz = ax * zy - ay * zx
    local size = ForestryAI.PLANE_SIZE
    local sx = px - zx * size * 0.5 - cx * size * 0.5
    local sy = py - zy * size * 0.5 - cy * size * 0.5
    local sz = pz - zz * size * 0.5 - cz * size * 0.5

    ChainsawUtil.cutSplitShape(shape, sx, sy, sz, ax, ay, az, zx, zy, zz, size, size, ForestryAI.getFarmId())

    local parts = ChainsawUtil.curSplitShapes
    if parts == nil or #parts ~= 2 then
        if entityExists(shape) then
            ForestryAI.addLog(crew, shape, nil)
        elseif parts ~= nil then
            for _, part in ipairs(parts) do
                ForestryAI.addLog(crew, part.shape, nil)
            end
        end
        crew.current = nil
        crew.phase = "carry"
        crew.timer = 0
        crew.carryIndex = 1
        return
    end

    local logShape = nil
    local remainder = nil
    for _, part in ipairs(parts) do
        if part.isBelow then
            logShape = part.shape
        else
            remainder = part.shape
        end
    end
    if logShape == nil or remainder == nil then
        logShape = parts[1].shape
        remainder = parts[2].shape
    end

    ForestryAI.addLog(crew, logShape, logLength)
    crew.current = remainder
end

function ForestryAI.placeLog(shape)
    if shape == nil or not entityExists(shape) then
        return
    end
    local crew = ForestryAI.crew
    local pile = ForestryAI.choosePile(crew.logLen[shape], crew)
    if pile == nil then
        return
    end

    local ox, oy, oz = getWorldTranslation(shape)
    local lax, lay, laz = localDirectionToWorld(shape, 0, 1, 0)
    local below, above = getSplitShapePlaneExtents(shape, ox, oy, oz, lax, lay, laz)
    local centerOffset = 0
    if below ~= nil and above ~= nil then
        centerOffset = (above - below) * 0.5
    end

    local sizeA, sizeB, sizeC = getSplitShapeStats(shape)
    local diameter = 0.4
    if sizeA ~= nil then
        local sizes = {sizeA, sizeB, sizeC}
        table.sort(sizes)
        diameter = math.max(0.15, math.min(0.9, sizes[2]))
    end

    local columns = ForestryAI.PILE_COLUMNS
    local bestColumn = 1
    local bestHeight = math.huge
    for column = 1, columns do
        local height = pile.heights[column] or 0
        if height < bestHeight - 0.01 then
            bestHeight = height
            bestColumn = column
        end
    end

    local fx = pile.dx
    local fz = pile.dz
    local rx = fz
    local rz = -fx
    local lateral = (bestColumn - (columns + 1) * 0.5) * ForestryAI.PILE_SPACING

    local cx = pile.x + rx * lateral
    local cz = pile.z + rz * lateral
    local terrainY = getTerrainHeightAtWorldPos(g_terrainNode, cx, 0, cz)
    local cy = terrainY + bestHeight + diameter * 0.5 + 0.1

    pile.heights[bestColumn] = bestHeight + diameter * 0.9
    ForestryAI.lastPlaceTime = g_time or 0
    local key = pile.length
    ForestryAI.stats.logs[key] = (ForestryAI.stats.logs[key] or 0) + 1

    removeFromPhysics(shape)
    setWorldTranslation(shape, cx - fx * centerOffset, cy, cz - fz * centerOffset)
    setDirection(shape, rx, 0, rz, fx, 0, fz)
    addToPhysics(shape)
    setLinearVelocity(shape, 0, 0, 0)
    setAngularVelocity(shape, 0, 0, 0)
end

function ForestryAI.delimbTree(shape)
    if shape == nil or not entityExists(shape) or findAndRemoveSplitShapeAttachments == nil then
        return 0
    end
    local ox, oy, oz = getWorldTranslation(shape)
    local ax, ay, az = localDirectionToWorld(shape, 0, 1, 0)
    local below, above = getSplitShapePlaneExtents(shape, ox, oy, oz, ax, ay, az)
    if below == nil or above == nil then
        return 0
    end
    -- two vectors perpendicular to the trunk axis
    local px, py, pz = -az, 0, ax
    if math.abs(px) + math.abs(pz) < 0.01 then
        px, py, pz = 1, 0, 0
    end
    local plen = math.sqrt(px * px + py * py + pz * pz)
    px, py, pz = px / plen, py / plen, pz / plen
    local qx = ay * pz - az * py
    local qy = az * px - ax * pz
    local qz = ax * py - ay * px
    local removed = 0
    local size = ForestryAI.DELIMB_SIZE
    local angles = ForestryAI.DELIMB_ANGLES
    local t = -below
    while t <= above do
        local x = ox + ax * t
        local y = oy + ay * t
        local z = oz + az * t
        -- cross section slab
        if findAndRemoveSplitShapeAttachments(x, y, z, ax, ay, az, px, py, pz, 0.7, size, size) then
            removed = removed + 1
        end
        -- planes that contain the trunk axis, turned around it
        for i = 0, angles - 1 do
            local angle = math.pi * i / angles
            local c = math.cos(angle)
            local s = math.sin(angle)
            local nx = px * c + qx * s
            local ny = py * c + qy * s
            local nz = pz * c + qz * s
            if findAndRemoveSplitShapeAttachments(x, y, z, nx, ny, nz, ax, ay, az, 0.7, size, size) then
                removed = removed + 1
            end
        end
        t = t + ForestryAI.DELIMB_STEP
    end
    return removed
end

function ForestryAI.loadSounds()
    if g_soundManager == nil or getRootNode == nil or g_dedicatedServer ~= nil then
        return
    end
    local xml = loadXMLFile("ForestryAISounds", ForestryAI.modDirectory .. "sounds/forestrySounds.xml")
    if xml == nil or xml == 0 then
        Logging.warning("[ForestryAI] sound file not found")
        return
    end
    for _, name in ipairs({"chainsaw", "engine"}) do
        local sample = g_soundManager:loadSampleFromXML(xml, "sounds", name, ForestryAI.modDirectory, getRootNode(), 0, AudioGroup.ENVIRONMENT, nil, nil)
        if sample ~= nil then
            table.insert(ForestryAI.samples, sample)
        else
            Logging.warning("[ForestryAI] sound %s could not be loaded", name)
        end
    end
    delete(xml)
    ForestryAI.debugLog("[ForestryAI] %d chainsaw sounds loaded", #ForestryAI.samples)
end

function ForestryAI.playSaw(want, x, y, z)
    if #ForestryAI.samples == 0 then
        return
    end
    if want then
        for _, sample in ipairs(ForestryAI.samples) do
            if sample.soundNode ~= nil and x ~= nil then
                setWorldTranslation(sample.soundNode, x, y, z)
            end
        end
        if not ForestryAI.sawPlaying then
            ForestryAI.sawPlaying = true
            for _, sample in ipairs(ForestryAI.samples) do
                g_soundManager:playSample(sample)
            end
        end
    elseif ForestryAI.sawPlaying then
        ForestryAI.sawPlaying = false
        for _, sample in ipairs(ForestryAI.samples) do
            g_soundManager:stopSample(sample)
        end
    end
end

-- server side: plays the sound here and tells the clients
function ForestryAI.updateSaw(want, x, y, z)
    ForestryAI.playSaw(want, x, y, z)
    if g_server ~= nil and ForestryAI.eventsReady then
        local last = ForestryAI.lastSaw
        local send = false
        if last == nil or last.want ~= want then
            send = true
        elseif want and x ~= nil then
            local dx, dz = x - last.x, z - last.z
            if dx * dx + dz * dz > 16 then
                send = true
            end
        end
        if send then
            ForestryAI.lastSaw = {want = want, x = x or 0, z = z or 0}
            g_server:broadcastEvent(ForestryAISoundEvent.new(want, x, y, z), false)
        end
    end
end

function ForestryAI.updateCrewSound()
    local want = false
    local x, y, z = nil, nil, nil
    for _, crew in ipairs(ForestryAI.crews) do
        local phase = crew.phase
        if phase == "walk" and crew.timer <= 1800 and crew.mark ~= nil then
            want = true
            x, y, z = crew.mark.x, crew.mark.y, crew.mark.z
        elseif phase == "delimb" or phase == "cut" then
            local shape = crew.current or crew.trunk
            if shape ~= nil and entityExists(shape) then
                want = true
                x, y, z = getWorldTranslation(shape)
            elseif crew.mark ~= nil then
                want = true
                x, y, z = crew.mark.x, crew.mark.y, crew.mark.z
            end
        end
        if want and x ~= nil then
            break
        end
        want = false
    end
    ForestryAI.updateSaw(want, x, y, z)
end

function ForestryAI.assignBatch()
    ForestryAI.batchIndex = (ForestryAI.batchIndex or 0) + 1
    local assigned = 0
    for workerIndex, worker in ipairs(ForestryAI.crews) do
        if workerIndex > ForestryAI.settings.crew then
            break
        end
        if worker.phase == "idle" then
            ForestryAI.crew = worker
            local mark, distance = ForestryAI.pickNextMark()
            if mark == nil then
                break
            end
            worker.mark = mark
            worker.phase = "walk"
            worker.elapsed = 0
            worker.timer = math.min(700 + distance / ForestryAI.WALK_SPEED * 1000, 15000)
            assigned = assigned + 1
        end
    end
    ForestryAI.crew = ForestryAI.crews[1]
    ForestryAI.setStatus(string.format("Batch %d of %d: %d trees, %d left", ForestryAI.batchIndex, math.max(ForestryAI.batchTotal or 1, ForestryAI.batchIndex), assigned, #ForestryAI.marks))
end

function ForestryAI.updateCrews(dt)
    if ForestryAI.running and ForestryAI.allIdle() then
        if #ForestryAI.marks == 0 then
            ForestryAI.running = false
            ForestryAI.setStatus("Work finished, mark more trees and press the start key")
            ForestryAI.report = ForestryAI.buildReport()
            ForestryAI.reportUntil = (g_time or 0) + 40000
            ForestryAI.showMessage(ForestryAI.report)
            ForestryAI.broadcast()
        else
            ForestryAI.assignBatch()
        end
    end
    for _, worker in ipairs(ForestryAI.crews) do
        ForestryAI.crew = worker
        -- the speed multiplies the animation time in small steps; the physics wait after a felled tree stays in real time
        local remaining = dt * ForestryAI.settings.speed
        local guard = 0
        while remaining > 0 and guard < 400 do
            guard = guard + 1
            local step
            if worker.phase == "settle" then
                step = dt
                remaining = 0
            else
                step = math.min(remaining, 150)
                remaining = remaining - step
            end
            ForestryAI.updateCrew(step)
        end
    end
    ForestryAI.crew = ForestryAI.crews[1]
end

function ForestryAI.updateCrew(dt)
    local crew = ForestryAI.crew
    if crew.phase == "idle" then
        -- trees are handed out per batch by updateCrews
        return
    end

    crew.timer = crew.timer - dt
    crew.elapsed = crew.elapsed + dt

    if crew.phase == "walk" then
        if crew.timer <= 0 then
            local trunk, errorText = ForestryAI.fellTree(crew.mark)
            if trunk == nil then
                ForestryAI.setStatus("Skipped tree: " .. errorText)
                ForestryAI.finishTree()
                return
            end
            ForestryAI.stats.trees = ForestryAI.stats.trees + 1
            if ForestryAI.settings.fee > 0 and g_currentMission ~= nil then
                g_currentMission:addMoney(-ForestryAI.settings.fee, ForestryAI.getFarmId(), MoneyType.OTHER, true)
                ForestryAI.stats.cost = ForestryAI.stats.cost + ForestryAI.settings.fee
            end
            crew.x = crew.mark.x
            crew.z = crew.mark.z
            crew.trunk = trunk
            crew.phase = "settle"
            crew.elapsed = 0
            crew.calm = 0
            crew.timer = 500
            ForestryAI.setStatus("Tree felled, waiting for it to settle")
        end
    elseif crew.phase == "settle" then
        if crew.timer <= 0 then
            crew.timer = 500
            local trunk = crew.trunk
            if trunk == nil or not entityExists(trunk) then
                ForestryAI.finishTree()
                return
            end
            local vx, vy, vz = getLinearVelocity(trunk)
            local wx, wy, wz = getAngularVelocity(trunk)
            local speed = 0
            if vx ~= nil then
                speed = math.sqrt(vx * vx + vy * vy + vz * vz) + math.sqrt(wx * wx + wy * wy + wz * wz)
            end
            if speed < 0.12 then
                crew.calm = crew.calm + 500
            else
                crew.calm = 0
            end
            if (crew.calm >= 1000 and crew.elapsed >= 1500) or crew.elapsed > 25000 then
                crew.current = trunk
                crew.logs = {}
                crew.phase = "delimb"
                crew.timer = 0
                ForestryAI.setStatus("Trimming branches")
            end
        end
    elseif crew.phase == "delimb" then
        if crew.timer <= 0 then
            if not crew.delimbed then
                crew.delimbed = true
                local removed = ForestryAI.delimbTree(crew.current)
                ForestryAI.debugLog("[ForestryAI] delimb pass 1, branches removed: %d", removed)
                crew.timer = 700
            elseif crew.delimbed == true then
                crew.delimbed = 2
                local removed = ForestryAI.delimbTree(crew.current)
                ForestryAI.debugLog("[ForestryAI] delimb pass 2, branches removed: %d", removed)
                crew.timer = 700
            else
                crew.delimbed = nil
                crew.phase = "cut"
                crew.timer = 300
                ForestryAI.setStatus("Cutting logs")
            end
        end
    elseif crew.phase == "cut" then
        if crew.timer <= 0 then
            crew.timer = 250
            ForestryAI.cutNextLog()
        end
    elseif crew.phase == "carry" then
        if crew.timer <= 0 then
            local shape = crew.logs[crew.carryIndex]
            if shape == nil then
                ForestryAI.finishTree()
                return
            end
            if entityExists(shape) then
                local x, y, z = getWorldTranslation(shape)
                local pile = ForestryAI.choosePile(crew.logLen[shape], crew)
                local distance = 0
                if pile ~= nil then
                    distance = ForestryAI.distance2D(x, z, pile.x, pile.z)
                end
                if crew.carryWait == nil then
                    ForestryAI.delimbTree(shape)
                    crew.carryWait = true
                    crew.timer = math.min(150 + distance / ForestryAI.CARRY_SPEED * 1000, 4000)
                    ForestryAI.setStatus(string.format("Carrying log %d of %d to the pile", crew.carryIndex, #crew.logs))
                    return
                end
                crew.carryWait = nil
                ForestryAI.placeLog(shape)
            end
            crew.carryIndex = crew.carryIndex + 1
            crew.timer = 30
        end
    end
end

----------------------------------------------------------------------------------------------
-- Input, console, draw
----------------------------------------------------------------------------------------------

function ForestryAI.actionMark()
    local x, y, z, dx, dy, dz = ForestryAI.getCameraRay()
    if x == nil then
        return
    end
    local shape = ForestryAI.findTreeInView()
    if shape == nil then
        ForestryAI.showMessage("No tree in view")
        return
    end
    local hitX = ForestryAI.rayX or x
    local hitY = ForestryAI.rayY or y
    local hitZ = ForestryAI.rayZ or z
    ForestryAI.sendCommand(ForestryAI.CMD_MARK, shape, hitX, hitZ, x, z, 0, hitY, y)
end

function ForestryAI.actionPile()
    local x, y, z, dx, dy, dz = ForestryAI.getCameraRay()
    if x == nil then
        return
    end
    ForestryAI.sendCommand(ForestryAI.CMD_PILE, 0, x, z, dx, dz, 0)
end

function ForestryAI.actionUnpile()
    local x, y, z = ForestryAI.getCameraRay()
    if x == nil then
        return
    end
    ForestryAI.sendCommand(ForestryAI.CMD_UNPILE, 0, x, z, 0, 0, 0)
end

function ForestryAI.actionArea(unmark)
    local x, y, z = ForestryAI.getCameraRay()
    if x == nil then
        return
    end
    local cmd = unmark and ForestryAI.CMD_UNMARKAREA or ForestryAI.CMD_MARKAREA
    local px, py, pz = x, y, z
    if g_localPlayer ~= nil and g_localPlayer.rootNode ~= nil then
        px, py, pz = getWorldTranslation(g_localPlayer.rootNode)
    end
    ForestryAI.sendCommand(cmd, 0, px, pz, 0, 0, 0)
end

function ForestryAI.actionFarmland()
    local px, pz = 0, 0
    if g_localPlayer ~= nil and g_localPlayer.rootNode ~= nil then
        local py
        px, py, pz = getWorldTranslation(g_localPlayer.rootNode)
    else
        local x, y, z = ForestryAI.getCameraRay()
        if x == nil then
            return
        end
        px, pz = x, z
    end
    ForestryAI.sendCommand(ForestryAI.CMD_MARKFARMLAND, 0, px, pz, 0, 0, 0)
end

function ForestryAI.actionSetting(id, amount)
    ForestryAI.sendCommand(ForestryAI.CMD_SETTING, 0, 0, 0, 0, 0, id, amount or 0, 0)
end

function ForestryAI.actionStump()
    ForestryAI.sendCommand(ForestryAI.CMD_STUMP, 0, 0, 0, 0, 0, 0)
end

function ForestryAI.actionStumpArea()
    local x, y, z = ForestryAI.getCameraRay()
    if x == nil then
        return
    end
    local px, py, pz = x, y, z
    if g_localPlayer ~= nil and g_localPlayer.rootNode ~= nil then
        px, py, pz = getWorldTranslation(g_localPlayer.rootNode)
    end
    ForestryAI.sendCommand(ForestryAI.CMD_STUMPAREA, 0, px, pz, 0, 0, 0)
end

function ForestryAI.actionToggle()
    ForestryAI.sendCommand(ForestryAI.CMD_TOGGLE, 0, 0, 0, 0, 0, 0)
end

function ForestryAI.actionLength(value)
    ForestryAI.sendCommand(ForestryAI.CMD_LENGTH, 0, 0, 0, 0, 0, value or 0)
end

ForestryAI.ACTIONS = {
    {name = "FAI_MARK", callback = "onActionMark"},
    {name = "FAI_PILE", callback = "onActionPile"},
    {name = "FAI_UNPILE", callback = "onActionUnpile"},
    {name = "FAI_TOGGLE", callback = "onActionToggle"},
    {name = "FAI_LENGTH", callback = "onActionLength"},
    {name = "FAI_AREA", callback = "onActionArea"},
    {name = "FAI_UNAREA", callback = "onActionUnarea"},
    {name = "FAI_CLEAR", callback = "onActionClear"},
    {name = "FAI_RADIUS", callback = "onActionRadius"},
    {name = "FAI_DIAMETER", callback = "onActionDiameter"},
    {name = "FAI_SPECIES", callback = "onActionSpecies"},
    {name = "FAI_CREW", callback = "onActionCrew"},
    {name = "FAI_SPEED", callback = "onActionSpeed"},
    {name = "FAI_STUMP", callback = "onActionStump"},
    {name = "FAI_STUMPS", callback = "onActionStumps"},
    {name = "FAI_FARMLAND", callback = "onActionFarmland"}
}

function ForestryAI:onActionStump(actionName, inputValue)
    ForestryAI.actionStump()
end

function ForestryAI:onActionFarmland(actionName, inputValue)
    ForestryAI.actionFarmland()
end

function ForestryAI:onActionStumps(actionName, inputValue)
    ForestryAI.actionStumpArea()
end

function ForestryAI:onActionArea(actionName, inputValue)
    ForestryAI.actionArea(false)
end

function ForestryAI:onActionUnarea(actionName, inputValue)
    ForestryAI.actionArea(true)
end

function ForestryAI:onActionClear(actionName, inputValue)
    ForestryAI.sendCommand(ForestryAI.CMD_CLEAR, 0, 0, 0, 0, 0, 0)
end

function ForestryAI:onActionRadius(actionName, inputValue)
    ForestryAI.actionSetting(1)
end

function ForestryAI:onActionDiameter(actionName, inputValue)
    ForestryAI.actionSetting(2)
end

function ForestryAI:onActionSpecies(actionName, inputValue)
    ForestryAI.actionSetting(3)
end

function ForestryAI:onActionCrew(actionName, inputValue)
    ForestryAI.actionSetting(4)
end

function ForestryAI:onActionSpeed(actionName, inputValue)
    ForestryAI.actionSetting(5)
end

function ForestryAI:onActionMark(actionName, inputValue)
    ForestryAI.debugLog("[ForestryAI] key Mark")
    ForestryAI.actionMark()
end

function ForestryAI:onActionPile(actionName, inputValue)
    ForestryAI.debugLog("[ForestryAI] key Pile")
    ForestryAI.actionPile()
end

function ForestryAI:onActionUnpile(actionName, inputValue)
    ForestryAI.actionUnpile()
end

function ForestryAI:onActionToggle(actionName, inputValue)
    ForestryAI.debugLog("[ForestryAI] key Toggle")
    ForestryAI.actionToggle()
end

function ForestryAI:onActionLength(actionName, inputValue)
    ForestryAI.debugLog("[ForestryAI] key Length")
    ForestryAI.actionLength(0)
end

function ForestryAI.registerActionEvents(playerInput)
    if playerInput == nil or playerInput.player == nil or not playerInput.player.isOwner then
        return
    end
    g_inputBinding:beginActionEventsModification(PlayerInputComponent.INPUT_CONTEXT_NAME)
    for _, def in ipairs(ForestryAI.ACTIONS) do
        local action = InputAction[def.name]
        if action ~= nil then
            local valid, eventId = g_inputBinding:registerActionEvent(action, ForestryAI, ForestryAI[def.callback], false, true, false, true, nil, true)
            if valid and eventId ~= nil then
                g_inputBinding:setActionEventTextVisibility(eventId, false)
            end
        else
            Logging.warning("[ForestryAI] input action %s not found", def.name)
        end
    end
    g_inputBinding:endActionEventsModification()
end

function ForestryAI.unregisterActionEvents(playerInput)
    if playerInput == nil or playerInput.player == nil or not playerInput.player.isOwner then
        return
    end
    g_inputBinding:beginActionEventsModification(PlayerInputComponent.INPUT_CONTEXT_NAME)
    g_inputBinding:removeActionEventsByTarget(ForestryAI)
    g_inputBinding:endActionEventsModification()
end

if PlayerInputComponent ~= nil and PlayerInputComponent.registerActionEvents ~= nil then
    PlayerInputComponent.registerActionEvents = Utils.appendedFunction(PlayerInputComponent.registerActionEvents, ForestryAI.registerActionEvents)
    PlayerInputComponent.unregisterActionEvents = Utils.appendedFunction(PlayerInputComponent.unregisterActionEvents, ForestryAI.unregisterActionEvents)
else
    Logging.warning("[ForestryAI] PlayerInputComponent not found, key bindings are not available")
end

function ForestryAI:consoleProbe()
    local names = {"HumanGraphicsComponent", "HumanModel", "PlayerStyle", "PlayerModel", "AnimatedCharacter", "HandToolChainsaw"}
    for _, className in ipairs(names) do
        local class = _G[className]
        if type(class) == "table" then
            local keys = {}
            local node = class
            local depth = 0
            while type(node) == "table" and depth < 4 do
                for key, value in pairs(node) do
                    if type(value) == "function" then
                        table.insert(keys, tostring(key))
                    end
                end
                local mt = getmetatable(node)
                node = mt ~= nil and mt.__index or nil
                depth = depth + 1
            end
            table.sort(keys)
            ForestryAI.debugLog("[ForestryAI] probe %s: %s", className, table.concat(keys, ", "))
        else
            ForestryAI.debugLog("[ForestryAI] probe %s: %s", className, type(class))
        end
    end
    return "Probe written to log"
end

function ForestryAI:consoleUnpile()
    ForestryAI.actionUnpile()
    return "Remove pile requested"
end

function ForestryAI:consoleLength(value)
    local length = tonumber(value)
    if length == nil then
        return "Usage: faiLength <meters>"
    end
    ForestryAI.actionLength(length)
    return string.format("Log length requested: %.1f m", length)
end

function ForestryAI:consoleMark()
    ForestryAI.actionMark()
    return "Mark requested"
end

function ForestryAI:consolePile()
    ForestryAI.actionPile()
    return "Pile spot requested"
end

function ForestryAI:consoleStart()
    if not ForestryAI.running then
        ForestryAI.actionToggle()
    end
    return "Start requested"
end

function ForestryAI:consoleStop()
    if ForestryAI.running then
        ForestryAI.actionToggle()
    end
    return "Stop requested"
end

function ForestryAI:consoleClear()
    ForestryAI.sendCommand(ForestryAI.CMD_CLEAR, 0, 0, 0, 0, 0, 0)
    return "Clear requested"
end

function ForestryAI:consoleFlip()
    ForestryAI.sendCommand(ForestryAI.CMD_FLIP, 0, 0, 0, 0, 0, 0)
    return "Flip requested"
end

function ForestryAI:consoleArea()
    ForestryAI.actionArea(false)
    return "Area mark requested"
end

function ForestryAI:consoleUnarea()
    ForestryAI.actionArea(true)
    return "Area unmark requested"
end

function ForestryAI:consoleFee(value)
    local amount = tonumber(value)
    if amount == nil then
        return "Usage: faiFee <money per felled tree>"
    end
    ForestryAI.actionSetting(6, amount)
    return string.format("Fee requested: %.0f", amount)
end

function ForestryAI:consoleSetting(name)
    local ids = {radius = 1, diameter = 2, species = 3, crew = 4, speed = 5}
    local id = ids[tostring(name)]
    if id == nil then
        return "Usage: faiSetting radius|diameter|species|crew|speed"
    end
    ForestryAI.actionSetting(id)
    return "Setting change requested"
end

function ForestryAI:consoleStump()
    ForestryAI.actionStump()
    return "Remove marked stumps requested"
end

function ForestryAI:consoleStumps()
    ForestryAI.actionStumpArea()
    return "Mark stumps in radius requested"
end

function ForestryAI:consoleStatus()
    return string.format("ForestryAI: running=%s, marked=%d, length=%.1f m, piles=%d, status=%s",
        tostring(ForestryAI.running), #ForestryAI.marks, ForestryAI.logLength, #ForestryAI.piles, ForestryAI.status)
end

function ForestryAI:loadMap(name)
    ForestryAI.loadSounds()
    ForestryAI.debugLog("[ForestryAI] loadMap, server=%s eventsReady=%s", tostring(g_server ~= nil), tostring(ForestryAI.eventsReady))
    addConsoleCommand("faiLength", "Set the log length in meters", "consoleLength", ForestryAI, "meters")
    addConsoleCommand("faiMark", "Mark or unmark the tree you look at", "consoleMark", ForestryAI)
    addConsoleCommand("faiPile", "Set the pile spot where you stand", "consolePile", ForestryAI)
    addConsoleCommand("faiStart", "Start the lumberjack crew", "consoleStart", ForestryAI)
    addConsoleCommand("faiStop", "Stop the lumberjack crew", "consoleStop", ForestryAI)
    addConsoleCommand("faiClear", "Clear all marked trees", "consoleClear", ForestryAI)
    addConsoleCommand("faiFlip", "Flip the felling direction", "consoleFlip", ForestryAI)
    addConsoleCommand("faiUnpile", "Remove the pile nearest to you", "consoleUnpile", ForestryAI)
    addConsoleCommand("faiArea", "Mark all trees around you within the radius", "consoleArea", ForestryAI)
    addConsoleCommand("faiUnarea", "Unmark all trees around you within the radius", "consoleUnarea", ForestryAI)
    addConsoleCommand("faiFee", "Set the fee per felled tree", "consoleFee", ForestryAI, "amount")
    addConsoleCommand("faiSetting", "Cycle a setting: radius, diameter, species, crew, speed", "consoleSetting", ForestryAI, "name")
    addConsoleCommand("faiStump", "Remove the marked stumps", "consoleStump", ForestryAI)
    addConsoleCommand("faiStumps", "Mark all stumps around you within the radius", "consoleStumps", ForestryAI)
    addConsoleCommand("faiProbe", "Write class info to the log", "consoleProbe", ForestryAI)
    addConsoleCommand("faiStatus", "Show the crew status", "consoleStatus", ForestryAI)
end

function ForestryAI:deleteMap()
    ForestryAI.updateSaw(false)
    for _, sample in ipairs(ForestryAI.samples) do
        g_soundManager:deleteSample(sample)
    end
    ForestryAI.samples = {}
    removeConsoleCommand("faiLength")
    removeConsoleCommand("faiMark")
    removeConsoleCommand("faiPile")
    removeConsoleCommand("faiStart")
    removeConsoleCommand("faiStop")
    removeConsoleCommand("faiClear")
    removeConsoleCommand("faiFlip")
    removeConsoleCommand("faiUnpile")
    removeConsoleCommand("faiArea")
    removeConsoleCommand("faiUnarea")
    removeConsoleCommand("faiFee")
    removeConsoleCommand("faiSetting")
    removeConsoleCommand("faiStump")
    removeConsoleCommand("faiStumps")
    removeConsoleCommand("faiProbe")
    removeConsoleCommand("faiStatus")
end

function ForestryAI:update(dt)
    if g_server ~= nil then
        ForestryAI.updateWoodTriggers(dt)
        ForestryAI.updateStumpSweeps()
        ForestryAI.updateCrews(dt)
        ForestryAI.updateCrewSound()
    end
end

function ForestryAI.drawText(x, y, size, text, r, g, b, bold)
    setTextBold(bold == true)
    setTextAlignment(RenderText.ALIGN_LEFT)
    local o = size * 0.07
    setTextColor(0, 0, 0, 1)
    for _, off in ipairs({{-o, 0}, {o, 0}, {0, -o}, {0, o}, {-o, -o}, {o, -o}, {-o, o}, {o, o}}) do
        renderText(x + off[1], y + off[2], size, text)
    end
    setTextColor(r, g, b, 1)
    renderText(x, y, size, text)
    setTextBold(false)
end

function ForestryAI:draw()
    if g_currentMission == nil then
        return
    end
    local showLabels = ForestryAIPanel == nil or ForestryAIPanel.ui == nil or ForestryAIPanel.ui.labels
    local T = ForestryAIPanel ~= nil and ForestryAIPanel.T or function(key, fallback) return fallback end
    if showLabels then
        for i, mark in ipairs(ForestryAI.marks) do
            Utils.renderTextAtWorldPosition(mark.x, mark.y + 3, mark.z, T("fai_world_marked", "MARKED"), 0.016, 0, 0.2, 1, 0.2, 1)
        end
        for _, mark in ipairs(ForestryAI.stumpMarks) do
            if entityExists(mark.shape) then
                Utils.renderTextAtWorldPosition(mark.x, mark.y + 1, mark.z, T("fai_world_stump", "STUMP"), 0.016, 1, 0.5, 0.1, 1)
            end
        end
        for _, pile in ipairs(ForestryAI.piles) do
            local py = getTerrainHeightAtWorldPos(g_terrainNode, pile.x, 0, pile.z)
            Utils.renderTextAtWorldPosition(pile.x, py + 1.5, pile.z, string.format("%s %.0f m", T("fai_world_pile", "LOG PILE"), pile.length), 0.02, 0, 1, 0.8, 0.2, 1)
        end
    end
    for _, pile in ipairs(ForestryAI.piles) do
        local halfW = ForestryAI.PILE_COLUMNS * ForestryAI.PILE_SPACING * 0.5 + 0.3
        local halfL = pile.length * 0.5 + 0.3
        local fx, fz = pile.dx, pile.dz
        local rx, rz = fz, -fx
        local corners = {}
        for _, sign in ipairs({{1, 1}, {1, -1}, {-1, -1}, {-1, 1}}) do
            local cx = pile.x + rx * halfW * sign[1] + fx * halfL * sign[2]
            local cz = pile.z + rz * halfW * sign[1] + fz * halfL * sign[2]
            table.insert(corners, {cx, getTerrainHeightAtWorldPos(g_terrainNode, cx, 0, cz) + 0.15, cz})
        end
        for i = 1, 4 do
            local a = corners[i]
            local b = corners[i % 4 + 1]
            drawDebugLine(a[1], a[2], a[3], 1, 0.8, 0.2, b[1], b[2], b[3], 1, 0.8, 0.2)
        end
    end
    if ForestryAIPanel == nil then
        if ForestryAI.running or #ForestryAI.marks > 0 or #ForestryAI.piles > 0 then
            local settings = ForestryAI.settings
            ForestryAI.drawText(0.012, 0.595, 0.015, string.format("Radius %.0f m | min thickness %s | species %s | crew %d | speed x%.1f | fee %.0f",
                settings.radius, settings.minDiameter > 0 and string.format("%.0f cm", settings.minDiameter * 100) or "off",
                settings.species ~= "" and settings.species or "all", settings.crew, settings.speed, settings.fee), 0.6, 0.9, 1, true)
        end
        if ForestryAI.report ~= "" and (g_time or 0) < ForestryAI.reportUntil then
            ForestryAI.drawText(0.012, 0.565, 0.019, ForestryAI.report, 1, 0.9, 0.2, true)
        end
        if ForestryAI.running or #ForestryAI.marks > 0 or #ForestryAI.piles > 0 then
            local pileTexts = {}
            for _, pile in ipairs(ForestryAI.piles) do
                table.insert(pileTexts, string.format("%.0f", pile.length))
            end
            local pilesStr = #pileTexts > 0 and table.concat(pileTexts, ", ") or "none"
            local line = string.format("Forestry AI: %s | marked %d | selected %.0f m | piles: %s",
                ForestryAI.status, #ForestryAI.marks, ForestryAI.logLength, pilesStr)
            ForestryAI.drawText(0.012, 0.625, 0.017, line, 0.4, 1, 0.4, true)
        end
    end
end

addModEventListener(ForestryAI)
