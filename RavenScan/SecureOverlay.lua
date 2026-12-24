-- RavenScan :: SecureUnitButton поверх строк
--
-- На Raven @mouseover со строки работает только через focus:
--   unit="focus" + FocusByGuid(guid) → mouseover=focus.
-- [@nameplateN] в /cast и SecureUnitButton unit=nameplateN — не кастят.
--
-- Геометрия: list[i] ВСЕГДА на rows[i] (не «ездит» за GUID).
-- Hover-focus: по координатам курсора после каждого remap / OnEnter / OnLeave,
-- а не по GetMouseFocus (после SetPoint он часто врёт без движения мыши).

local ADDON, RS = ...

local REMAP_INTERVAL = 0.10
local PARK_X, PARK_Y = -8000, -8000
local FOCUS_POOL = 40
local FOCUS_MAX_YARDS = 145

local savedFocusLow = nil
local savedFocusHad = false
local focusSaveDepth = 0
local hoverLow = nil -- GUID low, под который временно сели для hover
local syncPending = false

local function GuidLowKey(hex)
	if RS.GuidLowKey then return RS.GuidLowKey(hex) end
	local n = tonumber(tostring(hex), 16)
	if n then return string.format("%x", n) end
	return tostring(hex):lower():gsub("^0+", "")
end

local function SolidColor(t, r, g, b, a)
	if t.SetColorTexture then
		t:SetColorTexture(r, g, b, a)
	else
		t:SetTexture(r, g, b, a)
	end
end

local function ParkButton(b)
	if b._parked then return end
	b:ClearAllPoints()
	b:SetPoint("TOPLEFT", UIParent, "TOPLEFT", PARK_X, PARK_Y)
	b:SetSize(2, 2)
	b._rowLow = nil
	b._row = nil
	b._rowDist = nil
	b._parked = true
end

local function PlaceButton(b, row)
	if not b._parked and b._row == row then
		return false
	end
	b:ClearAllPoints()
	b:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
	b:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
	b._parked = false
	b._row = row
	return true
end

local function AddGreenEdges(b)
	if b.bg then
		b.bg:Hide()
		b.bg = nil
	end

	local EDGE = 1
	local er, eg, eb, ea = 1, 1, 1, 0.55
	b.edgeT = b:CreateTexture(nil, "ARTWORK")
	b.edgeT:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
	b.edgeT:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
	b.edgeT:SetHeight(EDGE)
	SolidColor(b.edgeT, er, eg, eb, ea)
	b.edgeB = b:CreateTexture(nil, "ARTWORK")
	b.edgeB:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
	b.edgeB:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
	b.edgeB:SetHeight(EDGE)
	SolidColor(b.edgeB, er, eg, eb, ea)
	b.edgeL = b:CreateTexture(nil, "ARTWORK")
	b.edgeL:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
	b.edgeL:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
	b.edgeL:SetWidth(EDGE)
	SolidColor(b.edgeL, er, eg, eb, ea)
	b.edgeR = b:CreateTexture(nil, "ARTWORK")
	b.edgeR:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
	b.edgeR:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
	b.edgeR:SetWidth(EDGE)
	SolidColor(b.edgeR, er, eg, eb, ea)
end

local function SaveFocusOnce()
	if focusSaveDepth > 0 then
		focusSaveDepth = focusSaveDepth + 1
		return
	end
	focusSaveDepth = 1
	if UnitExists("focus") then
		local g = UnitGUID("focus")
		local low = g and g:match("(%x+)$")
		savedFocusHad = true
		savedFocusLow = low and GuidLowKey(low) or nil
	else
		savedFocusHad = false
		savedFocusLow = nil
	end
end

local function RestoreFocus()
	if RS._holdFocus then return end
	if focusSaveDepth <= 0 then
		focusSaveDepth = 0
		hoverLow = nil
		return
	end
	focusSaveDepth = focusSaveDepth - 1
	if focusSaveDepth > 0 then return end
	focusSaveDepth = 0
	hoverLow = nil
	if savedFocusHad and savedFocusLow then
		RS:Gate("FocusByGuid", tostring(savedFocusLow))
	else
		RS:Gate("ClearFocus")
	end
	savedFocusHad = false
	savedFocusLow = nil
end

local function ForceRestoreFocus()
	if RS._holdFocus then return end
	if focusSaveDepth <= 0 then
		focusSaveDepth = 0
		hoverLow = nil
		return
	end
	focusSaveDepth = 1
	RestoreFocus()
end

local function FocusLowKey()
	if not UnitExists("focus") then return nil end
	local g = UnitGUID("focus")
	local low = g and g:match("(%x+)$")
	return low and GuidLowKey(low) or nil
end

local function ApplyFocusLow(low, dist)
	if not low then return false end
	low = GuidLowKey(tostring(low))
	if (tonumber(dist) or 9999) >= FOCUS_MAX_YARDS then return false end
	RS:Gate("FocusByGuid", tostring(low))
	local cur = FocusLowKey()
	return cur ~= nil and cur == low
end

-- Строка под курсором по экранным координатам (не GetMouseFocus).
local function RowUnderCursor()
	local rows = RS.rows
	if not rows then return nil, nil end
	local x, y = GetCursorPosition()
	local scale = UIParent:GetEffectiveScale() or 1
	if scale == 0 then return nil, nil end
	x, y = x / scale, y / scale
	for i = 1, #rows do
		local row = rows[i]
		if row and row:IsVisible() and row.data and row.data.low then
			local left, right, top, bottom = row:GetLeft(), row:GetRight(), row:GetTop(), row:GetBottom()
			if left and right and top and bottom
				and x >= left and x <= right and y >= bottom and y <= top then
				return row, i
			end
		end
	end
	return nil, nil
end

-- Единая точка правды: курсор → нужный GUID в focus (или restore).
local function SyncHoverFromCursor()
	syncPending = false
	if RS._holdFocus then return end
	if not RS.frame or not RS.frame:IsShown() then
		ForceRestoreFocus()
		return
	end

	local row = RowUnderCursor()
	if not row or not row.data or not row.data.low then
		ForceRestoreFocus()
		return
	end

	local low = GuidLowKey(row.data.low)
	local dist = tonumber(row.data.dist) or 9999
	if dist >= FOCUS_MAX_YARDS then
		ForceRestoreFocus()
		return
	end

	if FocusLowKey() == low then
		hoverLow = low
		if focusSaveDepth <= 0 then
			-- Курсор над строкой, focus уже совпал (Set Focus / прошлый hover).
			-- Не SaveFocusOnce — иначе «сохраним» сам hover GUID как оригинал.
			hoverLow = low
		end
		return
	end

	local savedBefore = focusSaveDepth
	if focusSaveDepth <= 0 then
		SaveFocusOnce()
	end
	if ApplyFocusLow(low, dist) then
		hoverLow = low
	else
		-- GUID не встал — не оставляем depth «висящим» от этой попытки.
		if savedBefore <= 0 and focusSaveDepth > 0 then
			focusSaveDepth = 0
			savedFocusHad = false
			savedFocusLow = nil
		end
		hoverLow = nil
	end
end

local function ScheduleSync()
	if syncPending then return end
	syncPending = true
	if C_Timer and C_Timer.After then
		C_Timer.After(0, SyncHoverFromCursor)
	else
		SyncHoverFromCursor()
	end
end

-- ПКМ-меню: не трогаем target. Сажаем GUID в focus, держим до закрытия меню.
function RS:BeginMenuFocus(low)
	if not low then return false end
	low = GuidLowKey(tostring(low))
	local depthBefore = focusSaveDepth
	if focusSaveDepth == 0 then
		SaveFocusOnce()
	end
	if not ApplyFocusLow(low, 0) then
		if depthBefore <= 0 then
			focusSaveDepth = 0
			savedFocusHad = false
			savedFocusLow = nil
		end
		return false
	end
	RS._holdFocus = true
	RS._keepMenuFocus = nil
	hoverLow = low
	return true
end

function RS:EndMenuFocus()
	if not RS._holdFocus then return end
	RS._holdFocus = false
	if RS._keepMenuFocus then
		RS._keepMenuFocus = nil
		focusSaveDepth = 0
		savedFocusHad = false
		savedFocusLow = nil
		hoverLow = nil
		return
	end
	ForceRestoreFocus()
	ScheduleSync()
end

function RS:ArmFocusMenuRelease()
	local list = _G.DropDownList1
	if not list then return end
	if list._rsFocusHook then return end
	list._rsFocusHook = true
	list:HookScript("OnHide", function()
		if RS._holdFocus then
			RS:EndMenuFocus()
		end
	end)
end

local function RowLowOf(self)
	local data = self._row and self._row.data
	local low = (data and data.low) or self._rowLow
	if not low then return nil, nil end
	return GuidLowKey(tostring(low)), data
end

local function MakeFocusButton(name, parent)
	local b = CreateFrame("Button", name, parent, "SecureUnitButtonTemplate")
	b.unit = "focus"
	b:SetAttribute("unit", "focus")
	-- type1 MUST stay nil. type1="target" makes the SecureUnitButton an active
	-- action button; in combat the host frame tree then blocks Row:Show() and
	-- RavenScanFrame:SetHeight (ADDON_ACTION_BLOCKED × thousands → empty list).
	-- LMB target = OnMouseDown → TargetByGuidLow (below). Hover cast still uses
	-- unit=focus + FocusByGuid.
	b:SetAttribute("type1", nil)
	b:SetAttribute("*type1", nil)
	b:SetAttribute("type2", nil)
	b:SetAttribute("*type2", nil)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:EnableMouse(true)
	b:SetAlpha(1)
	AddGreenEdges(b)

	b:SetScript("OnEnter", function(self)
		if self._parked then return end
		SyncHoverFromCursor()
		if hoverLow and FocusLowKey() == hoverLow then
			GameTooltip_SetDefaultAnchor(GameTooltip, self)
			GameTooltip:SetUnit("focus")
			GameTooltip:Show()
		else
			GameTooltip:Hide()
		end
	end)
	b:SetScript("OnLeave", function()
		GameTooltip:Hide()
		-- Remap ClearAllPoints часто шлёт ложный OnLeave — через тик
		-- Sync сам restore'ит, только если курсор уже не над строкой.
		ScheduleSync()
	end)

	-- Fallback if secure type1 didn't run (attribute stale / pre-combat pool).
	-- OnMouseDown fires before SecureUnitButton OnClick swallows the Up.
	b:SetScript("OnMouseDown", function(self, button)
		if self._parked or button ~= "LeftButton" then return end
		if not (RS.db and RS.db.clickTarget) then return end
		local low = RowLowOf(self)
		if low then
			RS:Gate("TargetByGuidLow", tostring(low))
		end
	end)

	b:SetScript("OnMouseUp", function(self, button)
		if self._parked or button ~= "RightButton" then return end
		local low, data = RowLowOf(self)
		if not low then return end
		if data then
			RS:ShowUnitMenu(data)
		else
			RS:ShowUnitMenu({ low = low })
		end
	end)

	return b
end

function RS:CreateSecurePool()
	if self.secureFocusBtns then return true end
	if not self.frame then return false end
	if InCombatLockdown and InCombatLockdown() then
		self._needSecurePool = true
		return false
	end

	local layer = CreateFrame("Frame", "RavenScanSecureLayer", self.frame)
	layer:SetAllPoints()
	layer:SetFrameStrata(self.frame:GetFrameStrata())
	layer:SetFrameLevel((self.frame:GetFrameLevel() or 1) + 200)
	layer:EnableMouse(false)

	local focusBtns = {}
	for i = 1, FOCUS_POOL do
		local b = MakeFocusButton("RavenScanSecureF_" .. i, layer)
		b._parked = false
		ParkButton(b)
		b:Show()
		focusBtns[i] = b
	end

	self.secureLayer = layer
	self.secureFocusBtns = focusBtns
	self.secureBtns = focusBtns
	self._needSecurePool = nil
	return true
end

function RS:ParkAllSecureOverlays()
	local fb = self.secureFocusBtns
	if not fb then return end
	for i = 1, #fb do ParkButton(fb[i]) end
end

-- In combat: no SetPoint/attrs, but refresh GUID cache so LMB matches the row
-- the player sees (list resorts every scan tick).
local function SoftSyncRowLows()
	local rows = RS.rows
	local list = RS.secureFocusBtns
	if not rows or not list then return end
	local n = math.min(#rows, #list)
	for i = 1, n do
		local row = rows[i]
		local b = list[i]
		if b and not b._parked and row and row:IsShown() and row.data and row.data.low then
			b._rowLow = GuidLowKey(row.data.low)
			b._rowDist = tonumber(row.data.dist) or 9999
		end
	end
end

function RS:RemapSecureOverlays()
	if InCombatLockdown and InCombatLockdown() then
		self._secureRemapPending = true
		-- Only refresh GUID cache — no ScheduleSync (FocusByGuid spam) and no SetPoint.
		SoftSyncRowLows()
		return
	end
	self._secureRemapPending = nil
	if not self.frame or not self.frame:IsShown() then
		self:ParkAllSecureOverlays()
		ForceRestoreFocus()
		return
	end
	if not self.secureFocusBtns and not self:CreateSecurePool() then
		return
	end

	local layer = self.secureLayer
	if layer then
		layer:SetFrameStrata(self.frame:GetFrameStrata())
		layer:SetFrameLevel((self.frame:GetFrameLevel() or 1) + 200)
	end

	local rows = self.rows
	local list = self.secureFocusBtns
	if not rows or not list then
		self:ParkAllSecureOverlays()
		ForceRestoreFocus()
		return
	end

	local map = self.BuildTokenMap and self:BuildTokenMap() or {}
	local baseLevel = (layer and layer:GetFrameLevel() or 200) + 10
	local n = math.min(#rows, #list)

	-- Стабильно: кнопка i ↔ строка i. Не таскаем кнопку за GUID по списку.
	for i = 1, n do
		local row = rows[i]
		local b = list[i]
		local data = row and row.data
		if row and row:IsShown() and data and data.low then
			local low = GuidLowKey(data.low)
			local dist = tonumber(data.dist) or 9999
			local tok = map[low] or map[tostring(data.low):lower()]
			if tok and UnitExists(tok) then
				local g = UnitGUID(tok)
				local gl = g and g:match("(%x+)$")
				if gl and GuidLowKey(gl) == low then
					data.token = tok
				end
			end

			if dist < FOCUS_MAX_YARDS then
				PlaceButton(b, row)
				b:SetFrameLevel(baseLevel + i)
				b._rowLow = low
				b._rowDist = dist
				-- Strip leftover type1="target" from the broken hotfix pool.
				if b:GetAttribute("type1") ~= nil then
					b:SetAttribute("type1", nil)
					b:SetAttribute("*type1", nil)
				end
				if not b:GetScript("OnMouseDown") then
					b:SetScript("OnMouseDown", function(self, button)
						if self._parked or button ~= "LeftButton" then return end
						if not (RS.db and RS.db.clickTarget) then return end
						local lo = RowLowOf(self)
						if lo then RS:Gate("TargetByGuidLow", tostring(lo)) end
					end)
				end
				row:EnableMouse(false)
			else
				ParkButton(b)
				row:EnableMouse(true)
			end
		else
			ParkButton(b)
			if row and row:IsShown() then
				row:EnableMouse(true)
			end
		end
	end
	for i = n + 1, #list do
		ParkButton(list[i])
	end

	SyncHoverFromCursor()
end

function RS:StartSecureRemap()
	if self.secureRemapFrame then return end

	local f = CreateFrame("Frame", "RavenScanSecureRemap", UIParent)
	f.elapsed = 0
	f:RegisterEvent("PLAYER_REGEN_ENABLED")
	-- FOCUS_CHANGED больше не трогаем: наш же FocusByGuid вызывал Remap
	-- и ломал hover (Park/OnLeave/restore гонка).
	f:RegisterEvent("NAME_PLATE_UNIT_ADDED")
	f:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
	f:RegisterEvent("GROUP_ROSTER_UPDATE")
	f:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_REGEN_ENABLED" then
			if RS._needSecurePool then
				RS:CreateSecurePool()
			end
			if RS._secureRemapPending or (RS.frame and RS.frame:IsShown()) then
				RS:RemapSecureOverlays()
			end
			return
		end
		RS:RemapSecureOverlays()
	end)
	f:SetScript("OnUpdate", function(_, dt)
		if not RS.db or not RS.db.enabled then return end
		if not RS.frame or not RS.frame:IsShown() then return end
		f.elapsed = f.elapsed + dt
		if f.elapsed < REMAP_INTERVAL then return end
		f.elapsed = 0
		RS:RemapSecureOverlays()
	end)
	self.secureRemapFrame = f
end
