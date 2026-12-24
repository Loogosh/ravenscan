-- RavenScan :: список ближайших юнитов вокруг игрока (Cursive-like)
--
-- Зачем: клиент 1.14 не рисует неймплейты дальше 41 ярда (nameplateMaxDistance
-- приходит с сервера). DLL RavenEra даёт ScanUnits/ReactionN/UnitNameN, поэтому
-- нужные цели можно показать обычным списком: имя, ХП, дистанция, метка.
--
-- v1: только список и настройки. Проклятия/DoT — отдельным слоем позже.

local ADDON, RS = ...
_G.RavenScan = RS

RS.version = "0.1.0"
RS.rows = {}          -- активные строки UI
RS.frame = nil

RS.defaults = {
	enabled = true,
	maxTargets = 10,
	radius = 100,
	sort = "distance",         -- distance | hp | level
	sortDir = "asc",           -- asc | desc
	includeHostile = true,     -- reaction <= 3
	includeNeutral = true,     -- reaction == 4 (жёлтые)
	includeFriendly = false,   -- reaction >= 5 (NPC); игроки не зависят от этой галки
	includePlayers = false,    -- показывать игроков (любая фракция), без Green/Friendly
	includeDead = false,
	hideLevel1 = true,          
	combatOnly = false,  -- показывать только тех, кто в бою
	search = "",
	showName = true,
	showHealth = true,
	showDistance = true,
	showRaidMark = true,
	clickTarget = true,
	clickFocus = true,
	scale = 1,
	point = "CENTER",
	x = 0,
	y = -180,
	width = 280,
	rowHeight = 18,

	minimap = { hide = false },

	-- Blue circle on minimap for current target (HBDPins / native).
	showTargetMinimap = true,
	targetMinimapSize = 11, -- ~75% of original 14
}

local function CopyDefaults(dst, src)
	for k, v in pairs(src) do
		if type(v) == "table" then
			if type(dst[k]) ~= "table" then dst[k] = {} end
			CopyDefaults(dst[k], v)
		elseif dst[k] == nil then
			dst[k] = v
		end
	end
	return dst
end

function RS:Print(msg)
	if DEFAULT_CHAT_FRAME then
		DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99RavenScan|r: " .. tostring(msg))
	end
end

function RS:InitDB()
	RavenScanDB = RavenScanDB or {}
	CopyDefaults(RavenScanDB, self.defaults)

	-- старые значения сортировки
	if RavenScanDB.sort == "nearest" or RavenScanDB.sort == "farthest" then
		RavenScanDB.sort = "distance"
	end
	-- Original pin default was 14; shrink once to ~75% (11).
	if RavenScanDB.targetMinimapSize == 14 then
		RavenScanDB.targetMinimapSize = 11
	end

	self.db = RavenScanDB
end

-- Обёртка над гейтом: DLL может отсутствовать, тогда список просто не работает.
-- Raw + Note: не через Diag-wrap (taint), но учёт времени для /rdiag dll.
function RS:Gate(cmd, payload)
	local gate = _G.RavenEraGateRaw or _G.RavenEraGate
	if type(gate) ~= "function" then return nil end
	local t0 = (debugprofilestop and debugprofilestop()) or 0
	local ok, a, b, c, d, e, f, g = pcall(gate, cmd, payload)
	local spent = ((debugprofilestop and debugprofilestop()) or 0) - t0
	if _G.RavenDiag and _G.RavenDiag.Note then
		_G.RavenDiag:Note("scan", cmd, spent)
	end
	if not ok then return nil end
	return a, b, c, d, e, f, g
end

local TITLE_PLAYER_OK = "|cff33ff99RavenScan|r"
local TITLE_PLAYER_NOT_FOUND = TITLE_PLAYER_OK .. " |cffff0000Player Not FOUND|r"

function RS:SetPlayerFound(found)
	if not self.frame or not self.frame.title then return end
	self.frame.title:SetText(found and TITLE_PLAYER_OK or TITLE_PLAYER_NOT_FOUND)
end

-- UnitPosN cache: dungeon freeze was ~40ms/call × dozens/sec from TargetMinimap.
-- TTL short enough for minimap pin, long enough to collapse duplicate player/target hits.
function RS:UnitPosCached(key, ttl)
	if not key then return nil end
	ttl = ttl or 0.25
	self._posCache = self._posCache or {}
	local now = GetTime()
	local e = self._posCache[key]
	if e and (now - e.t) < ttl then
		return e.ok, e.x, e.y, e.z, e.f
	end
	local ok, x, y, z, f = self:Gate("UnitPosN", tostring(key))
	self._posCache[key] = { t = now, ok = ok, x = x, y = y, z = z, f = f }
	return ok, x, y, z, f
end

function RS:HasGate()
	return type(_G.RavenEraGateRaw) == "function" or type(_G.RavenEraGate) == "function"
end


function RS:Start()
	self:InitDB()
	if not self:HasGate() then
		self:Print("RavenEra gate не найден — сканер выключен.")
		return
	end

	if not self.zoneFrame then
		local zoneFrame = CreateFrame("Frame")
		zoneFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
		zoneFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
		zoneFrame:SetScript("OnEvent", function()
			-- OM/дескрипторы после зоны/корабля ещё не готовы; 8с без ScanUnits2.
			RS.pauseUntil = GetTime() + 8
		end)
		self.zoneFrame = zoneFrame
	end

	if self.OnUpdateFrame then return end

	local driver = CreateFrame("Frame", "RavenScanDriver", UIParent)
	driver.elapsed = 0
	driver.errorAt = 0
	-- 0.25с ≈ плавная дистанция на бегу; раньше 0.6–1.5с давало скачки ~3–7 yd
	driver.interval = 0.25
	driver:SetScript("OnUpdate", function(_, delta)
		local db = RS.db
		if not db.enabled or not RS.frame or not RS.frame:IsShown() then return end

		-- После зоны/телепорта (хатстоун, портал) кадр может быть занят загрузкой:
		-- не дёргаем DLL несколько секунд и не даём ошибке повторяться каждый тик.
		if RS.pauseUntil and GetTime() < RS.pauseUntil then return end

		-- ScanTick опрашивает кооперативную задачу ScanUnits2 каждый кадр:
		-- не больше 2-4 мс работы за кадр; новый запрос — по driver.interval.
		local ok, err = pcall(RS.ScanTick, RS)
		if not ok and GetTime() - driver.errorAt > 5 then
			driver.errorAt = GetTime()
			RS:Print("scan error: " .. tostring(err))
		end
	end)
	self.OnUpdateFrame = driver

	if self.StartSecureRemap then
		self:StartSecureRemap()
	end
	if self.StartTargetMinimap then
		self:StartTargetMinimap()
	end

	-- Мгновенно обновить ">" у текущей цели без полного скана.
	if not self.targetMarkFrame then
		local f = CreateFrame("Frame")
		f:RegisterEvent("PLAYER_TARGET_CHANGED")
		f:SetScript("OnEvent", function()
			RS:RefreshTargetMarks()
		end)
		self.targetMarkFrame = f
	end
end

function RS:RefreshTargetMarks()
	-- In-place arrow only — full ShowRows/Remap in combat hits ADDON_ACTION_BLOCKED.
	local rows = self.lastShownRows
	local uiRows = self.rows
	if not rows or not uiRows then return end
	local keyFn = self.GuidLowKey
	if not keyFn then return end
	local tgtGuid = UnitGUID("target")
	local tgtLow = tgtGuid and tgtGuid:match("(%x+)$")
	local tgtKey = tgtLow and keyFn(tgtLow) or nil
	for i = 1, #rows do
		local e = rows[i]
		local want = tgtKey ~= nil and keyFn(e.low) == tgtKey or false
		e.isTarget = want
		local row = uiRows[i]
		if row and row.arrow then
			if want then
				row.arrow:SetText(">")
				row.arrow:Show()
			else
				row.arrow:SetText("")
				row.arrow:Hide()
			end
		end
	end
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
	RS:Start()
	if RS.CreateUI then RS:CreateUI() end
end)






