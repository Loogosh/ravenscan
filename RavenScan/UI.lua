-- RavenScan :: окно-список в стиле ElvUI
--
-- Крестик не выключает аддон: окно сворачивается, а в списке кнопок под миникартой
-- остаётся иконка (LibDBIcon). Клик по иконке возвращает окно.
local ADDON, RS = ...

local ROW_PADDING = 2
local HEADER_HEIGHT = 22
local SEARCH_HEIGHT = 20

local REACTION_COLORS = {
	[1] = { 0.8, 0.1, 0.1 },
	[2] = { 0.8, 0.1, 0.1 },
	[3] = { 0.9, 0.5, 0.1 },
	[4] = { 0.9, 0.8, 0.1 },
	[5] = { 0.1, 0.8, 0.2 },
	[6] = { 0.1, 0.8, 0.2 },
	[7] = { 0.1, 0.8, 0.2 },
	[8] = { 0.1, 0.8, 0.2 },
}

local POWER_COLORS = {
	MANA = { 0.2, 0.5, 1.0 },
	RAGE = { 1.0, 0.2, 0.2 },
	ENERGY = { 1.0, 0.9, 0.2 },
	FOCUS = { 1.0, 0.5, 0.2 },
}

local ICON_TEXTURE = "Interface\\Icons\\Ability_Hunter_EagleEye"
local GEAR_TEXTURE = "Interface\\Icons\\Trade_Engineering"
local LOCK_TEXTURE = "Interface\\Buttons\\LockButton-Locked-Up"
local UNLOCK_TEXTURE = "Interface\\Buttons\\LockButton-Unlocked-Up"

local function ElvUI()
	local addon = _G.ElvUI
	if not addon then return nil end
	return addon[1] or addon
end

local function StylePanel(frame)
	local E = ElvUI()
	if E and frame.CreateBackdrop then
		frame:CreateBackdrop("Transparent")
		if frame.SetTemplate then frame:SetTemplate("Transparent") end
	else
		frame.bg = frame:CreateTexture(nil, "BACKGROUND")
		frame.bg:SetAllPoints()
		frame.bg:SetTexture(0.06, 0.06, 0.06, 0.85)
	end
end

local function FontPath()
	local E = ElvUI()
	if E and E.media and E.media.normFont then return E.media.normFont end
	return "Fonts\\FRIZQT__.TTF"
end

local function StatusBarTexture()
	local E = ElvUI()
	if E and E.media and E.media.normTex then return E.media.normTex end
	return "Interface\\TargetingFrame\\UI-StatusBar"
end

local function RowColor(reaction)
	return REACTION_COLORS[reaction] or REACTION_COLORS[2]
end

-- ПКМ <145 yd: своё окно (не EasyMenu) — SetRaidTarget только из Button:OnClick.
local MENU_MAX_YARDS = 145
-- порядок как в стоковом UnitPopup: череп → … → звезда
local RAID_MARKS = {
	{ 8, "Череп" }, { 7, "Крест" }, { 6, "Квадрат" }, { 5, "Луна" },
	{ 4, "Треугольник" }, { 3, "Ромб" }, { 2, "Круг" }, { 1, "Звезда" },
}

local function SolidBg(tex, r, g, b, a)
	-- на Raven SetTexture(r,g,b,a) часто не рисует — нужен WHITE8X8 + VertexColor
	tex:SetTexture("Interface\\Buttons\\WHITE8X8")
	tex:SetVertexColor(r, g, b, a or 1)
end

local function EnsureMarkMenu()
	if RS.markMenu and RS.markMenu._menuVer == 3 then return RS.markMenu end
	if RS.markMenu then
		RS.markMenu:Hide()
		if RS.markMenu.sink then RS.markMenu.sink:Hide() end
		RS.markMenu = nil
	end

	local f = CreateFrame("Frame", "RavenScanMarkMenu", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetFrameStrata("FULLSCREEN_DIALOG")
	f:SetFrameLevel(200)
	f:SetWidth(168)
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:Hide()
	f._menuVer = 3

	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Buttons\\WHITE8X8",
			edgeSize = 1,
			insets = { left = 1, right = 1, top = 1, bottom = 1 },
		})
		f:SetBackdropColor(0.06, 0.06, 0.06, 0.94)
		f:SetBackdropBorderColor(0.2, 0.65, 0.3, 0.95)
	else
		f.bg = f:CreateTexture(nil, "BACKGROUND")
		f.bg:SetAllPoints()
		SolidBg(f.bg, 0.06, 0.06, 0.06, 0.94)
	end
	-- ElvUI transparent если есть
	StylePanel(f)

	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.title:SetPoint("TOPLEFT", 8, -6)
	f.title:SetPoint("TOPRIGHT", -8, -6)
	f.title:SetJustifyH("LEFT")

	local function MakeBtn(name, y, label, onClick)
		local b = CreateFrame("Button", name, f)
		b:SetSize(152, 20)
		b:SetPoint("TOPLEFT", 8, y)
		b:RegisterForClicks("LeftButtonUp")
		b.bg = b:CreateTexture(nil, "BACKGROUND")
		b.bg:SetAllPoints()
		SolidBg(b.bg, 0.14, 0.14, 0.14, 0.95)
		b:SetHighlightTexture("Interface\\Buttons\\UI-Listbox-Highlight", "ADD")
		b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		b.text:SetPoint("LEFT", 22, 0)
		b.text:SetText(label)
		b.icon = b:CreateTexture(nil, "ARTWORK")
		b.icon:SetSize(14, 14)
		b.icon:SetPoint("LEFT", 4, 0)
		b.icon:Hide()
		b:SetScript("OnClick", onClick)
		return b
	end

	local y = -26
	f.setFocusBtn = MakeBtn(nil, y, "Set Focus", function()
		-- focus уже выставлен BeginMenuFocus; закрепить.
		-- EndMenuFocus дергает OnHide — второй вызов не нужен.
		RS._keepMenuFocus = true
		f:Hide()
	end)
	y = y - 22

	f.markBtns = {}
	for i = 1, #RAID_MARKS do
		local idx, label = RAID_MARKS[i][1], RAID_MARKS[i][2]
		local b = MakeBtn(nil, y, label, function()
			local low = RS._menuLow
			-- перед меткой снова сажаем GUID в focus (на случай отката)
			if low and RS.Gate then RS:Gate("FocusByGuid", tostring(low)) end
			if SetRaidTarget and UnitExists("focus") then
				SetRaidTarget("focus", idx)
			end
			f:Hide()
			if RS.EndMenuFocus then RS:EndMenuFocus() end
		end)
		b.icon:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_" .. idx)
		b.icon:Show()
		f.markBtns[i] = b
		y = y - 22
	end

	f.clearBtn = MakeBtn(nil, y, "Убрать метку", function()
		local low = RS._menuLow
		if low and RS.Gate then RS:Gate("FocusByGuid", tostring(low)) end
		if SetRaidTarget and UnitExists("focus") then
			SetRaidTarget("focus", 0)
		end
		f:Hide()
		if RS.EndMenuFocus then RS:EndMenuFocus() end
	end)
	y = y - 22

	f.closeBtn = MakeBtn(nil, y, "Закрыть", function()
		f:Hide()
		if RS.EndMenuFocus then RS:EndMenuFocus() end
	end)

	-- высота по последней кнопке (title 26 + 11×22 + низ 10)
	f:SetHeight((-y) + 20 + 10)

	-- клик мимо — закрыть
	f.sink = CreateFrame("Button", nil, UIParent)
	f.sink:SetAllPoints(UIParent)
	f.sink:SetFrameStrata("FULLSCREEN")
	f.sink:SetFrameLevel(1)
	f.sink:Hide()
	f.sink:SetScript("OnClick", function()
		f:Hide()
		f.sink:Hide()
		if RS.EndMenuFocus then RS:EndMenuFocus() end
	end)
	f:HookScript("OnShow", function() f.sink:Show() end)
	f:HookScript("OnHide", function()
		f.sink:Hide()
		-- любой Hide (не только «Закрыть») обязан снять временный focus
		if RS.EndMenuFocus then RS:EndMenuFocus() end
	end)

	RS.markMenu = f
	return f
end

function RS:ShowUnitMenu(data)
	if not data or not data.low then return end

	local dist = tonumber(data.dist) or 9999
	if dist >= MENU_MAX_YARDS then
		self:Print(string.format("слишком далеко (%.0f yd, нужно < %d)", dist, MENU_MAX_YARDS))
		return
	end

	if not self.BeginMenuFocus or not self:BeginMenuFocus(data.low) then
		self:Print("нет объекта для меню (далеко / не в OM)")
		return
	end

	self._menuLow = tostring(data.low)
	local f = EnsureMarkMenu()
	f.title:SetText(data.name or UnitName("focus") or "Unit")
	f:ClearAllPoints()
	local scale = UIParent:GetEffectiveScale() or 1
	local x, y = GetCursorPosition()
	x, y = x / scale, y / scale
	f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x + 8, y - 8)
	f:Show()
end

local function CreateRow(parent, index)
	local font = FontPath()
	local row = CreateFrame("Button", "RavenScanRow" .. index, parent)
	row:SetHeight(RS.db.rowHeight)
	row:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, -(HEADER_HEIGHT + SEARCH_HEIGHT + 8 + (index - 1) * (RS.db.rowHeight + ROW_PADDING)))
	row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -8, -(HEADER_HEIGHT + SEARCH_HEIGHT + 8 + (index - 1) * (RS.db.rowHeight + ROW_PADDING)))

	row.bg = row:CreateTexture(nil, "BACKGROUND")
	row.bg:SetAllPoints()
	-- пустая часть полоски; не темнить залитый цвет через alpha бара
	SolidBg(row.bg, 0.08, 0.08, 0.08, 0.40)

	row.health = CreateFrame("StatusBar", nil, row)
	row.health:SetPoint("TOPLEFT", 1, -1)
	row.health:SetPoint("BOTTOMRIGHT", -1, 1)
	row.health:SetStatusBarTexture(StatusBarTexture())
	row.health:SetMinMaxValues(0, 1)
	row.health:EnableMouse(false)
	row.health:SetValue(1)
	row.health:SetFrameLevel(row:GetFrameLevel() + 1)
	-- alpha < 1 смешивает с тёмным bg → «пыльные» цвета класса
	row.health:SetAlpha(1)

	-- текст/иконки НАД непрозрачным health (иначе alpha=1 полностью их кроет)
	row.overlay = CreateFrame("Frame", nil, row)
	row.overlay:SetAllPoints()
	row.overlay:SetFrameLevel(row.health:GetFrameLevel() + 2)
	row.overlay:EnableMouse(false)

	row.mark = row.overlay:CreateTexture(nil, "OVERLAY")
	row.mark:SetSize(12, 12)
	row.mark:SetPoint("LEFT", 4, 0)
	row.mark:Hide()

	-- ">" напротив текущей цели (UnitGUID target)
	row.arrow = row.overlay:CreateFontString(nil, "OVERLAY")
	row.arrow:SetFont(font, 12)
	row.arrow:SetPoint("LEFT", 2, 0)
	row.arrow:SetWidth(10)
	row.arrow:SetJustifyH("LEFT")
	row.arrow:SetTextColor(1.0, 0.85, 0.2)
	row.arrow:SetText("")

	-- без OUTLINE: на яркой непрозрачной полоске обводка даёт лишний контраст
	row.name = row.overlay:CreateFontString(nil, "OVERLAY")
	row.name:SetFont(font, 11)
	row.name:SetPoint("LEFT", 4, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.name:SetTextColor(0.95, 0.95, 0.95)

	row.level = row.overlay:CreateFontString(nil, "OVERLAY")
	row.level:SetFont(font, 11)
	row.level:SetPoint("LEFT", 4, 0)
	row.level:SetWidth(20)
	row.level:SetJustifyH("LEFT")
	row.level:SetTextColor(0.85, 0.85, 0.85)

	row.status = row.overlay:CreateFontString(nil, "OVERLAY")
	row.status:SetFont(font, 11)
	row.status:SetPoint("LEFT", 26, 0)
	row.status:SetWidth(14)
	row.status:SetJustifyH("LEFT")
	row.status:SetTextColor(1, 0.85, 0.35)

	row.hp = row.overlay:CreateFontString(nil, "OVERLAY")
	row.hp:SetFont(font, 11)
	row.hp:SetPoint("RIGHT", -78, 0)
	row.hp:SetJustifyH("RIGHT")
	row.hp:SetTextColor(0.95, 0.95, 0.95)

	row.power = row.overlay:CreateFontString(nil, "OVERLAY")
	row.power:SetFont(font, 11)
	row.power:SetPoint("RIGHT", -38, 0)
	row.power:SetJustifyH("RIGHT")

	row.dist = row.overlay:CreateFontString(nil, "OVERLAY")
	row.dist:SetFont(font, 11)
	row.dist:SetPoint("RIGHT", -4, 0)
	row.dist:SetJustifyH("RIGHT")
	row.dist:SetTextColor(0.92, 0.92, 0.92)

	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

	row:SetScript("OnClick", function(self, button)
		if not self.data then return end
		if button == "LeftButton" and RS.db.clickTarget then
			RS:Gate("TargetByGuidLow", self.data.low)
		elseif button == "RightButton" then
			RS:ShowUnitMenu(self.data)
		end
	end)

	row:SetScript("OnEnter", function(self)
		if not self.data then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(self.data.name, 1, 1, 1)
		GameTooltip:AddLine(("Уровень %d, %.1f ярда"):format(self.data.level, self.data.dist), 0.8, 0.8, 0.8)
		GameTooltip:AddLine(("HP %d / %d"):format(self.data.hp, self.data.maxhp), 0.8, 0.8, 0.8)
		if self.data.maxpower and self.data.maxpower > 0 then
			GameTooltip:AddLine(("Ресурс %d / %d"):format(self.data.power or 0, self.data.maxpower), 0.6, 0.8, 1)
		end
		GameTooltip:AddLine("ЛКМ — цель, ПКМ — меню", 0.5, 0.5, 0.5)
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)

	row:Hide()
	return row
end

local function UpdateRow(row, data)
	row.data = data
	local c = data.color or RowColor(data.reaction)
	local r, g, b = c[1], c[2], c[3]

	row.health:SetMinMaxValues(0, data.maxhp)
	row.health:SetValue(data.hp)
	row.health:SetStatusBarColor(r, g, b)

	-- Hot-reload: rows created before arrow existed.
	if not row.arrow then
		local font = FontPath()
		row.arrow = row.overlay:CreateFontString(nil, "OVERLAY")
		row.arrow:SetFont(font, 12)
		row.arrow:SetWidth(10)
		row.arrow:SetJustifyH("LEFT")
		row.arrow:SetTextColor(1.0, 0.85, 0.2)
	end

	local showMark = RS.db.showRaidMark and data.mark
	local isTarget = data.isTarget and true or false
	local left = 4
	if isTarget then
		row.arrow:SetText(">")
		row.arrow:Show()
		row.arrow:ClearAllPoints()
		row.arrow:SetPoint("LEFT", 2, 0)
		left = 12
	else
		row.arrow:SetText("")
		row.arrow:Hide()
	end
	if showMark then
		row.mark:Show()
		row.mark:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_" .. data.mark)
		row.mark:ClearAllPoints()
		row.mark:SetPoint("LEFT", left, 0)
		left = left + 14
	else
		row.mark:Hide()
	end

	row.level:ClearAllPoints()
	row.level:SetPoint("LEFT", left, 0)
	row.status:ClearAllPoints()
	row.status:SetPoint("LEFT", left + 21, 0)
	row.name:ClearAllPoints()
	row.name:SetPoint("LEFT", left + 35, 0)

	row.name:SetText(RS.db.showName and data.name or "")
	row.dist:SetText(RS.db.showDistance and ("%.0f"):format(data.dist) or "")
	row.level:SetText(data.level and data.level > 0 and tostring(data.level) or "")
	row.status:SetText(data.status or "")
	if data.status == "R" then
		row.status:SetTextColor(1.0, 0.82, 0.2)
	elseif data.status == "B" then
		row.status:SetTextColor(1.0, 0.3, 0.3)
	elseif data.status == "E" then
		row.status:SetTextColor(1.0, 0.9, 0.35)
	else
		row.status:SetTextColor(1, 0.8, 0.2)
	end

	-- длинные имена не должны налезать на цифры ХП
	if RS.db.showName then
		local limit = (RS.db.width or 280) - (left + 35) - 92
		if limit < 40 then limit = 40 end
		if row.name:GetStringWidth() > limit then
			local name = data.name
			for n = #name - 1, 1, -1 do
				row.name:SetText(name:sub(1, n) .. "...")
				if row.name:GetStringWidth() <= limit then break end
			end
		end
	end

	if data.status == "R" then
		row.name:SetTextColor(1.0, 0.82, 0.2) -- rare: gold
	elseif data.inCombat then
		row.name:SetTextColor(1, 0.55, 0)
	else
		row.name:SetTextColor(0.95, 0.95, 0.95)
	end

	if RS.db.showHealth then
		row.hp:SetText(("%d"):format(data.hp))
		row.hp:Show()
	else
		row.hp:Hide()
	end

	if data.maxpower and data.maxpower > 0 then
		local color = POWER_COLORS[data.powerType or "MANA"] or POWER_COLORS.MANA
		row.power:SetText(tostring(data.power or 0))
		row.power:SetTextColor(color[1], color[2], color[3])
		row.power:Show()
	else
		row.power:Hide()
	end

	if not row:IsShown() then
		row:Show()
	end
end

function RS:ShowRows(rows)
	if not self.frame then return end
	self.rows = self.rows or {}

	for i = 1, #rows do
		local row = self.rows[i]
		if not row then
			row = CreateRow(self.frame, i)
			self.rows[i] = row
		end
		UpdateRow(row, rows[i])
	end

	for i = #rows + 1, #self.rows do
		local dead = self.rows[i]
		if dead:IsShown() then
			dead:Hide()
		end
		dead.data = nil
		dead:EnableMouse(true)
	end

	-- SecureUnitButton children on this frame → SetHeight is combat-locked
	-- (ADDON_ACTION_BLOCKED → "Interface action failed because of an AddOn").
	local height = HEADER_HEIGHT + SEARCH_HEIGHT + 16 + math.max(#rows, 1) * (self.db.rowHeight + ROW_PADDING)
	if math.abs((self.frame:GetHeight() or 0) - height) > 0.5 then
		if InCombatLockdown and InCombatLockdown() then
			self._pendingFrameHeight = height
			if not self._heightRegen then
				self._heightRegen = CreateFrame("Frame")
				self._heightRegen:RegisterEvent("PLAYER_REGEN_ENABLED")
				self._heightRegen:SetScript("OnEvent", function()
					local h = RS._pendingFrameHeight
					RS._pendingFrameHeight = nil
					if h and RS.frame and not (InCombatLockdown and InCombatLockdown()) then
						if math.abs((RS.frame:GetHeight() or 0) - h) > 0.5 then
							RS.frame:SetHeight(h)
						end
					end
				end)
			end
		else
			self._pendingFrameHeight = nil
			self.frame:SetHeight(height)
		end
	end

	if self.RemapSecureOverlays then
		self:RemapSecureOverlays()
	end
end

--------------------------------------------------------------------------------
-- настройки
--------------------------------------------------------------------------------

local function MakeCheck(parent, label, key, y)
	local check = CreateFrame("Button", nil, parent)
	check:SetSize(16, 16)
	check:SetPoint("TOPLEFT", 10, y)
	check.box = check:CreateTexture(nil, "ARTWORK")
	check.box:SetAllPoints()
	check.box:SetTexture(0.2, 0.2, 0.2, 0.9)

	check.mark = check:CreateTexture(nil, "OVERLAY")
	check.mark:SetPoint("CENTER")
	check.mark:SetSize(10, 10)
	check.mark:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
	check.mark:SetVertexColor(0.2, 1, 0.4)

	check.label = check:CreateFontString(nil, "OVERLAY")
	check.label:SetFont(FontPath(), 11, "OUTLINE")
	check.label:SetPoint("LEFT", check, "RIGHT", 4, 0)
	check.label:SetText(label)

	check:SetScript("OnClick", function()
		RS.db[key] = not RS.db[key]
		check.mark:SetShown(RS.db[key] and true or false)
		RS:Scan()
	end)

	check.mark:SetShown(RS.db[key] and true or false)
	return check
end

local function MakeStepper(parent, label, key, min, max, step, y)
	local box = CreateFrame("Frame", nil, parent)
	box:SetPoint("TOPLEFT", 10, y)
	box:SetSize(190, 16)

	local text = box:CreateFontString(nil, "OVERLAY")
	text:SetFont(FontPath(), 11, "OUTLINE")
	text:SetPoint("LEFT")
	text:SetText(label)

	local minus = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
	minus:SetSize(18, 16)
	minus:SetPoint("LEFT", text, "RIGHT", 8, 0)
	minus:SetText("-")
	minus:SetScript("OnClick", function()
		RS.db[key] = math.max(min, (tonumber(RS.db[key]) or min) - step)
		text:SetText(label .. ": " .. RS.db[key])
		RS:Scan()
	end)

	local plus = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
	plus:SetSize(18, 16)
	plus:SetPoint("LEFT", minus, "RIGHT", 2, 0)
	plus:SetText("+")
	plus:SetScript("OnClick", function()
		RS.db[key] = math.min(max, (tonumber(RS.db[key]) or min) + step)
		text:SetText(label .. ": " .. RS.db[key])
		RS:Scan()
	end)

	text:SetText(label .. ": " .. tostring(RS.db[key]))
end

function RS:CreateOptions()
	if self.options then return self.options end

	local panel = CreateFrame("Frame", "RavenScanOptions", UIParent)
	panel:SetSize(220, 300)
	panel:SetPoint("TOPLEFT", self.frame, "TOPRIGHT", 6, 0)
	panel:SetFrameStrata("DIALOG")
	panel:SetClampedToScreen(true)
	StylePanel(panel)

	local title = panel:CreateFontString(nil, "OVERLAY")
	title:SetFont(FontPath(), 12, "OUTLINE")
	title:SetPoint("TOPLEFT", 10, -8)
	title:SetText("RavenScan")

	local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
	close:SetSize(18, 18)
	close:SetPoint("TOPRIGHT", -2, -2)
	close:SetScript("OnClick", function() panel:Hide() end)

	MakeStepper(panel, "Максимум строк", "maxTargets", 1, 40, 1, -34)
	MakeStepper(panel, "Радиус, ярды", "radius", 10, 200, 10, -56)

	local SORT_LABELS = { distance = "distance", hp = "HP", level = "level" }
	local SORT_ORDER = { "distance", "hp", "level" }

	local sort = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	sort:SetSize(190, 18)
	sort:SetPoint("TOPLEFT", 10, -80)
	sort:SetText("Sort: " .. (SORT_LABELS[RS.db.sort] or "distance"))
	sort:SetScript("OnClick", function(self)
		local nextSort = "distance"
		for i = 1, #SORT_ORDER do
			if SORT_ORDER[i] == RS.db.sort then nextSort = SORT_ORDER[(i % #SORT_ORDER) + 1] end
		end
		RS.db.sort = nextSort
		self:SetText("Sort: " .. (SORT_LABELS[nextSort] or nextSort))
		RS:Scan()
	end)

	MakeCheck(panel, "Red (hostile)", "includeHostile", -108)
	MakeCheck(panel, "Yellow (neutral)", "includeNeutral", -130)
	MakeCheck(panel, "Green (friendly)", "includeFriendly", -152)
	MakeCheck(panel, "Players", "includePlayers", -174)
	MakeCheck(panel, "Dead", "includeDead", -196)
	MakeCheck(panel, "Hide level 1", "hideLevel1", -218)
	MakeCheck(panel, "In combat only", "combatOnly", -240)
	MakeCheck(panel, "Raid marks", "showRaidMark", -262)

	panel:Hide()
	self.options = panel
	return panel
end

--------------------------------------------------------------------------------
-- окно
--------------------------------------------------------------------------------

function RS:UpdateLockButton()
	if not self.frame or not self.frame.lock then return end
	self.frame.lock:SetNormalTexture(self.db.locked and LOCK_TEXTURE or UNLOCK_TEXTURE)
end

function RS:CreateUI()
	if self.frame then return self.frame end

	local db = self.db
	local frame = CreateFrame("Frame", "RavenScanFrame", UIParent)
	frame:SetSize(db.width, HEADER_HEIGHT + SEARCH_HEIGHT + 60)
	frame:SetPoint(db.point or "CENTER", UIParent, db.point or "CENTER", db.x or 0, db.y or 0)
	frame:SetScale(tonumber(db.scale) or 1)
	frame:SetFrameStrata("MEDIUM")
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:SetUserPlaced(true)
	StylePanel(frame)

	frame.header = CreateFrame("Frame", nil, frame)
	frame.header:SetHeight(HEADER_HEIGHT)
	frame.header:SetPoint("TOPLEFT")
	frame.header:SetPoint("TOPRIGHT")
	frame.header:EnableMouse(true)
	frame.header:RegisterForDrag("LeftButton")
	frame.header:SetScript("OnDragStart", function()
		if not RS.db.locked then frame:StartMoving() end
	end)
	frame.header:SetScript("OnDragStop", function()
		frame:StopMovingOrSizing()
		local point, _, _, x, y = frame:GetPoint()
		RS.db.point, RS.db.x, RS.db.y = point, x, y
	end)
	frame.header:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("RavenScan")
		if RS.db.locked then
			GameTooltip:AddLine("Окно заблокировано: нажмите замок, чтобы двигать", 0.8, 0.8, 0.8)
		else
			GameTooltip:AddLine("ЛКМ и перетащите, чтобы двигать окно", 0.8, 0.8, 0.8)
		end
		GameTooltip:Show()
	end)
	frame.header:SetScript("OnLeave", function() GameTooltip:Hide() end)

	frame.title = frame.header:CreateFontString(nil, "OVERLAY")
	frame.title:SetFont(FontPath(), 12, "OUTLINE")
	frame.title:SetPoint("LEFT", 8, 0)
	frame.title:SetText("|cff33ff99RavenScan|r")

	frame.close = CreateFrame("Button", nil, frame.header, "UIPanelCloseButton")
	frame.close:SetSize(18, 18)
	frame.close:SetPoint("RIGHT", -2, 0)
	frame.close:SetScript("OnClick", function() frame:Hide() end)

	frame.gear = CreateFrame("Button", nil, frame.header)
	frame.gear:SetSize(16, 16)
	frame.gear:SetPoint("RIGHT", frame.close, "LEFT", -2, 0)
	frame.gear:SetNormalTexture(GEAR_TEXTURE)
	frame.gear:SetScript("OnClick", function() RS:ToggleOptions() end)

	frame.lock = CreateFrame("Button", nil, frame.header)
	frame.lock:SetSize(16, 16)
	frame.lock:SetPoint("RIGHT", frame.gear, "LEFT", -2, 0)
	frame.lock:SetScript("OnClick", function()
		RS.db.locked = not RS.db.locked
		RS:UpdateLockButton()
	end)
	frame.lock:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(RS.db.locked and "Окно заблокировано" or "Окно можно двигать")
		GameTooltip:AddLine("Нажмите, чтобы " .. (RS.db.locked and "разблокировать" or "заблокировать"), 0.8, 0.8, 0.8)
		GameTooltip:Show()
	end)
	frame.lock:SetScript("OnLeave", function() GameTooltip:Hide() end)

	frame.search = CreateFrame("EditBox", "RavenScanSearch", frame, "InputBoxTemplate")
	frame.search:SetHeight(SEARCH_HEIGHT - 4)
	frame.search:SetPoint("TOPLEFT", 10, -(HEADER_HEIGHT + 2))
	frame.search:SetPoint("TOPRIGHT", -34, -(HEADER_HEIGHT + 2))
	frame.search:SetAutoFocus(false)
	frame.search:SetText(db.search or "")
	frame.search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	frame.search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	frame.search:SetScript("OnTextChanged", function(self)
		RS.db.search = self:GetText() or ""
		if RS.Scan then RS:Scan() end
	end)

	frame.sortDir = CreateFrame("Button", nil, frame)
	frame.sortDir:SetSize(20, SEARCH_HEIGHT - 4)
	frame.sortDir:SetPoint("TOPRIGHT", -10, -(HEADER_HEIGHT + 2))
	frame.sortDir.text = frame.sortDir:CreateFontString(nil, "OVERLAY")
	frame.sortDir.text:SetFont(FontPath(), 12, "OUTLINE")
	frame.sortDir.text:SetPoint("CENTER")
	frame.sortDir:SetScript("OnClick", function()
		RS.db.sortDir = (RS.db.sortDir == "desc") and "asc" or "desc"
		frame.sortDir.text:SetText(RS.db.sortDir == "desc" and "v" or "^")
		RS:Scan()
	end)
	frame.sortDir:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Направление сортировки")
		GameTooltip:AddLine(RS.db.sortDir == "desc" and "от конца к началу" or "от начала к концу", 0.8, 0.8, 0.8)
		GameTooltip:AddLine("Помеченные мобы всегда сверху", 0.6, 0.6, 0.6)
		GameTooltip:Show()
	end)
	frame.sortDir:SetScript("OnLeave", function() GameTooltip:Hide() end)
	frame.sortDir.text:SetText(RS.db.sortDir == "desc" and "v" or "^")

	self.frame = frame
	frame:SetScript("OnShow", function()
		if RS.Scan then RS:Scan() end
		if RS.RemapSecureOverlays then RS:RemapSecureOverlays() end
	end)

	if self.CreateSecurePool then self:CreateSecurePool() end
	if self.StartSecureRemap then self:StartSecureRemap() end
	self:UpdateLockButton()
	self:CreateMinimapButton()
	frame:Show()
	return frame
end

function RS:Toggle()
	local frame = self:CreateUI()
	if frame:IsShown() then
		frame:Hide()
	else
		frame:Show()
	end
end

function RS:ToggleOptions()
	local panel = self:CreateOptions()
	if panel:IsShown() then panel:Hide() else panel:Show() end
end

--------------------------------------------------------------------------------
-- иконка в списке кнопок под миникартой (LibDBIcon, ElvUI её подхватывает)
--------------------------------------------------------------------------------

function RS:CreateMinimapButton()
	if self.iconRegistered then return end

	local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
	local LDBIcon = LibStub and LibStub("LibDBIcon-1.0", true)
	if not (LDB and LDBIcon) then return end

	self.db.minimap = self.db.minimap or { hide = false }

	local data = LDB:NewDataObject("RavenScan", {
		type = "launcher",
		label = "RavenScan",
		icon = ICON_TEXTURE,
		OnClick = function(_, button)
			if button == "RightButton" then
				RS:ToggleOptions()
			else
				RS:Toggle()
			end
		end,
		OnTooltipShow = function(tooltip)
			tooltip:AddLine("RavenScan")
			tooltip:AddLine("ЛКМ — окно, ПКМ — настройки", 0.8, 0.8, 0.8)
		end,
	})

	LDBIcon:Register("RavenScan", data, self.db.minimap)
	self.iconRegistered = true
end

