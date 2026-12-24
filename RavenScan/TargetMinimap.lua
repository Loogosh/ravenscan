-- RavenScan :: blue circle on minimap for the current target (Questie/HBDPins style).
-- World coords: ObjByGuid (fast) for NPCs; UnitPosition for player.
-- UnitPosN is ~40ms and often returns false for "player" — avoid as primary path.
-- HBD world axes swap UnitPosition/DLL (x,y) → (y,x); see HereBeDragons GetPlayerWorldPosition.

local ADDON, RS = ...

local PIN_REF = "RavenScan"
local UPDATE_INTERVAL = 0.35
local POS_TTL = 0.30

-- Same outdoor/indoor radii as HereBeDragons-Pins-2.0 (Questie path).
local MINIMAP_SIZE = {
	indoor = { [0] = 300, [1] = 240, [2] = 180, [3] = 120, [4] = 80, [5] = 50 },
	outdoor = {
		[0] = 466 + 2 / 3,
		[1] = 400,
		[2] = 333 + 1 / 3,
		[3] = 266 + 2 / 6,
		[4] = 200,
		[5] = 133 + 1 / 3,
	},
}

local function ResolvePins()
	if not LibStub then
		return nil, nil
	end
	local HBD = LibStub("HereBeDragons-2.0", true) or LibStub("HereBeDragonsQuestie-2.0", true)
	local Pins = LibStub("HereBeDragons-Pins-2.0", true) or LibStub("HereBeDragonsQuestie-Pins-2.0", true)
	if Pins and type(Pins.AddMinimapIconWorld) == "function" then
		return HBD, Pins
	end
	return HBD, nil
end

-- DLL / UnitPosition space → HBD world space.
local function ToHbdWorld(dllX, dllY)
	return dllY, dllX
end

local function GuidLowFromUnit(unit)
	if not UnitExists(unit) then
		return nil
	end
	local guid = UnitGUID(unit)
	local low = guid and guid:match("(%x+)$")
	return low and RS.GuidLowKey(low) or nil
end

local function InstanceId()
	local _, _, _, instanceID = UnitPosition("player")
	return instanceID
end

-- ObjByGuid ≈0.03ms; UnitPosN ≈40ms and often fails — GUID path first.
local function PosForGuidLow(low)
	if not low then
		return false
	end
	local s = select(1, RS:Gate("ObjByGuid", tostring(low)))
	if type(s) == "string" then
		local px, py = s:match("pos=([%-%d%.]+),([%-%d%.]+),")
		px, py = tonumber(px), tonumber(py)
		if px and py then
			local hx, hy = ToHbdWorld(px, py)
			return true, hx, hy, InstanceId()
		end
	end
	local ok, x, y = RS:UnitPosCached(tostring(low), POS_TTL)
	if ok and type(x) == "number" and type(y) == "number" then
		local hx, hy = ToHbdWorld(x, y)
		return true, hx, hy, InstanceId()
	end
	return false
end

local function EnsurePin()
	if RS.targetMinimapPin then
		return RS.targetMinimapPin
	end
	local size = (RS.db and tonumber(RS.db.targetMinimapSize)) or 11
	local pin = CreateFrame("Frame", "RavenScanTargetMinimapPin", Minimap)
	pin:SetSize(size, size)
	pin:SetFrameStrata(Minimap:GetFrameStrata() or "MEDIUM")
	pin:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 8)
	pin:EnableMouse(false)
	pin:Hide()

	local tex = pin:CreateTexture(nil, "OVERLAY")
	tex:SetAllPoints()
	pin.texture = tex
	RS.targetMinimapPin = pin
	RS:StyleTargetMinimapPin()
	return pin
end

function RS:StyleTargetMinimapPin()
	local pin = self.targetMinimapPin
	if not pin or not pin.texture then
		return
	end
	-- White circular mask so vertex color is true blue (Indicator-Yellow kills B channel).
	pin.texture:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
	pin.texture:SetVertexColor(0.25, 0.85, 1.0, 1.0)
end

local function HidePin()
	local pin = RS.targetMinimapPin
	if not pin then
		return
	end
	local _, Pins = ResolvePins()
	if Pins and Pins.RemoveMinimapIcon then
		pcall(Pins.RemoveMinimapIcon, Pins, PIN_REF, pin)
	end
	pin:Hide()
	pin:ClearAllPoints()
end

-- Native placement (HBD Pins math) when Questie/GatherMate Pins are absent.
local function PlaceNative(pin, hbdX, hbdY)
	-- UnitPosition ~0.01ms; UnitPosN("player") ~40ms and returns false on current DLL.
	local ux, uy = UnitPosition("player")
	if not ux then
		pin:Hide()
		return
	end
	local lastXY, lastYY = ToHbdWorld(ux, uy)

	local zoom = Minimap:GetZoom() or 0
	local indoors = GetCVar("minimapZoom") + 0 == zoom and "outdoor" or "indoor"
	local mapRadius = (MINIMAP_SIZE[indoors] and MINIMAP_SIZE[indoors][zoom]) or MINIMAP_SIZE.outdoor[0]
	if C_Minimap and C_Minimap.GetViewRadius then
		mapRadius = C_Minimap.GetViewRadius() or mapRadius
	end

	local xDist = lastXY - hbdX
	local yDist = lastYY - hbdY

	if GetCVar("rotateMinimap") == "1" then
		local facing = GetPlayerFacing() or 0
		local mapCos, mapSin = math.cos(facing), math.sin(facing)
		local dx, dy = xDist, yDist
		xDist = dx * mapCos - dy * mapSin
		yDist = dx * mapSin + dy * mapCos
	end

	local diffX = xDist / mapRadius
	local diffY = yDist / mapRadius
	local dist = (diffX * diffX + diffY * diffY) / (0.9 * 0.9)
	if dist > 1 then
		local len = dist ^ 0.5
		diffX, diffY = diffX / len, diffY / len
	end

	local w = Minimap:GetWidth() / 2
	local h = Minimap:GetHeight() / 2
	pin:ClearAllPoints()
	pin:SetParent(Minimap)
	pin:SetPoint("CENTER", Minimap, "CENTER", diffX * w, -diffY * h)
	pin:Show()
end

local function PlacePin(hbdX, hbdY, instanceID)
	local pin = EnsurePin()
	RS:StyleTargetMinimapPin()
	local size = (RS.db and tonumber(RS.db.targetMinimapSize)) or 11
	if pin:GetWidth() ~= size then
		pin:SetSize(size, size)
	end

	local _, Pins = ResolvePins()
	if Pins and instanceID then
		local ok = pcall(Pins.AddMinimapIconWorld, Pins, PIN_REF, pin, instanceID, hbdX, hbdY, true)
		if ok then
			pin:Show()
			return
		end
	end
	PlaceNative(pin, hbdX, hbdY)
end

function RS:UpdateTargetMinimap()
	local db = self.db
	if not db or db.showTargetMinimap == false then
		HidePin()
		return
	end
	if not UnitExists("target") then
		HidePin()
		return
	end

	local low = GuidLowFromUnit("target")
	local ok, hx, hy, instanceID = PosForGuidLow(low)
	if not ok then
		HidePin()
		return
	end
	PlacePin(hx, hy, instanceID)
end

function RS:StartTargetMinimap()
	if self.targetMinimapDriver then
		return
	end

	local driver = CreateFrame("Frame", "RavenScanTargetMinimapDriver")
	driver.elapsed = 0
	driver:RegisterEvent("PLAYER_TARGET_CHANGED")
	driver:RegisterEvent("PLAYER_ENTERING_WORLD")
	driver:SetScript("OnEvent", function()
		RS:UpdateTargetMinimap()
	end)
	driver:SetScript("OnUpdate", function(_, delta)
		local db = RS.db
		if not db or db.showTargetMinimap == false then
			return
		end
		if not UnitExists("target") then
			return
		end
		driver.elapsed = driver.elapsed + delta
		if driver.elapsed < UPDATE_INTERVAL then
			return
		end
		driver.elapsed = 0
		RS:UpdateTargetMinimap()
	end)
	self.targetMinimapDriver = driver
	self:UpdateTargetMinimap()
end
