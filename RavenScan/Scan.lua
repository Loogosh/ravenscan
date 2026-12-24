-- RavenScan :: скан и фильтрация
--
-- Только ScanUnits2: имя/реакция/бой уже в строке. Запрещено звать
-- UnitNameN / ReactionN / UnitPowerN из горячего пути скана —
-- FindObjByGuidScan ~0.9с/GUID → fps=1 после смены зоны (корабль и т.п.).

local ADDON, RS = ...

local function ParseMarks()
	local marks = {}
	-- ScanMarks отдаёт "n=1 8:13d8" первым значением; list бывает nil.
	local a, b = RS:Gate("ScanMarks")
	local text = type(b) == "string" and b or (type(a) == "string" and a)
	if text then
		for slot, guid in text:gmatch("(%d+):(%x+)") do
			marks[guid:lower()] = tonumber(slot)
		end
	end
	return marks
end

function RS.GuidLowKey(hex)
	if not hex then return nil end
	-- ScanUnits2 даёт "3230", UnitGUID — "00003230": сравниваем как число.
	local n = tonumber(tostring(hex), 16)
	if n then return string.format("%x", n) end
	return tostring(hex):lower():gsub("^0+", "")
end

local function GuidLowKey(hex)
	return RS.GuidLowKey(hex)
end

-- Имя игрока без DLL heap-скана: token → UnitName, иначе GetPlayerInfoByGUID.
local function PlayerGuidString(low)
	local n = tonumber(tostring(low), 16)
	if not n then return nil end
	local mine = UnitGUID("player")
	local prefix = mine and mine:match("^(Player%-%d+%-)")
	return (prefix or "Player-1-") .. string.format("%08X", n)
end

local function ResolveName(low, kind, dllName, tokenMap)
	if dllName and dllName ~= "" and dllName ~= "?" then return dllName end
	local tok = tokenMap and (tokenMap[tostring(low):lower()] or tokenMap[GuidLowKey(low)])
	if tok then
		local n = UnitName(tok)
		if n and n ~= "" then return n end
	end
	if kind == "p" and GetPlayerInfoByGUID then
		local g = PlayerGuidString(low)
		if g then
			local n = select(6, GetPlayerInfoByGUID(g))
			if n and n ~= "" then return n end
		end
	end
	return "?"
end

-- Один проход Lua UnitGUID → token. НИКОГДА не звать DLL TokenForGuid на скан:
-- там до ~59 ResolveTargetDesc + heap-scan; при лаге 1.3с × N юнитов = hard freeze
-- (RavenDiag 2026-11-11: TokenForGuid SLOW 1300ms, fps=1).
-- nameplate* добавляются последними → перекрывают party/raid при том же GUID.
function RS:BuildTokenMap()
	local map = {}
	local function add(unit)
		if not UnitExists(unit) then return end
		local guid = UnitGUID(unit)
		if not guid then return end
		local low = guid:match("(%x+)$")
		if low then
			map[low:lower()] = unit
			map[GuidLowKey(low)] = unit
		end
	end
	add("player"); add("target"); add("focus"); add("mouseover"); add("pet")
	add("targettarget")
	local n = (GetNumGroupMembers and GetNumGroupMembers()) or 0
	if IsInRaid and IsInRaid() then
		for i = 1, math.min(n, 40) do add("raid" .. i) end
	else
		for i = 1, math.min(math.max(n - 1, 0), 4) do add("party" .. i) end
	end
	for i = 1, 40 do add("nameplate" .. i) end
	return map
end

local function BuildTokenMap()
	return RS:BuildTokenMap()
end

-- Rank → status letter (creature_template / CreatureCache).
-- 0 normal, 1 elite, 2 rareelite, 3 worldboss, 4 rare
local function StatusFromRank(rank)
	rank = tonumber(rank) or 0
	if rank == 3 then return "B" end
	if rank == 2 or rank == 4 then return "R" end
	if rank == 1 then return "E" end
	return ""
end

-- R / B / E: DLL rank → nameplate UnitClassification → RareDB by name.
local function StatusOf(low, tokenMap, rank, name)
	local fromRank = StatusFromRank(rank)
	if fromRank ~= "" then
		local token = tokenMap and tokenMap[low:lower()]
		return fromRank, token
	end
	local token = tokenMap and tokenMap[low:lower()]
	if token and UnitExists(token) then
		local c = UnitClassification(token)
		if c == "worldboss" or c == "boss" then return "B", token end
		if c == "rareelite" or c == "rare" then return "R", token end
		if c == "elite" then return "E", token end
	end
	-- без неймплейта (Rumbler @ 80+ yd) — fallback по имени из creature_template
	local rares = RS.RARE_NAMES
	if rares and name and rares[name] then
		return StatusFromRank(rares[name]), token
	end
	return "", token
end

local function PassesReaction(db, reaction)
	-- 0 = неизвестно (после зоны/пока OM пуст) — не прячем, фильтр по реакциям не режем.
	if not reaction or reaction == 0 then return true end
	if reaction <= 3 then return db.includeHostile end
	if reaction == 4 then return db.includeNeutral end
	return db.includeFriendly
end

-- Цвета классов как pfUI (vanilla UpdateColors): синий шаман и т.д.
-- Не RAID_CLASS_COLORS клиента 1.14 — там другая палитра.
local PFUI_CLASS_COLORS = {
	WARRIOR = { 0.78, 0.61, 0.43 },
	MAGE    = { 0.41, 0.80, 0.94 },
	ROGUE   = { 1.00, 0.96, 0.41 },
	DRUID   = { 1.00, 0.49, 0.04 },
	HUNTER  = { 0.67, 0.83, 0.45 },
	SHAMAN  = { 0.14, 0.35, 1.00 },
	PRIEST  = { 1.00, 1.00, 1.00 },
	WARLOCK = { 0.58, 0.51, 0.79 },
	PALADIN = { 0.96, 0.55, 0.73 },
	DEATHKNIGHT = { 0.77, 0.12, 0.23 },
}

-- Ключ ОБЯЗАН быть GuidLowKey: ScanUnits2 даёт "71e0", UnitGUID — "000071E0".
local function ClassRgb(class)
	if not class then return nil end
	local c = PFUI_CLASS_COLORS[class]
	if c then return { c[1], c[2], c[3] } end
	return nil
end

local function BuildClassColors(tokenMap, entries)
	local map = {}

	local function addLow(low, class)
		local rgb = ClassRgb(class)
		if not rgb or not low then return end
		map[GuidLowKey(low)] = rgb
	end

	local function addUnit(unit)
		if not UnitExists(unit) or not UnitIsPlayer(unit) then return end
		local guid = UnitGUID(unit)
		local low = guid and guid:match("(%x+)$")
		if not low then return end
		local _, class = UnitClass(unit)
		addLow(low, class)
	end

	addUnit("player")
	addUnit("target")
	addUnit("focus")
	addUnit("mouseover")
	for i = 1, 4 do addUnit("party" .. i) end
	for i = 1, 40 do addUnit("raid" .. i) end
	for i = 1, 40 do addUnit("nameplate" .. i) end

	-- токены из текущего скана (на случай рассинхрона nameplate↔GUID)
	if tokenMap then
		for low, tok in pairs(tokenMap) do
			if type(tok) == "string" and UnitExists(tok) and UnitIsPlayer(tok) then
				local _, class = UnitClass(tok)
				addLow(low, class)
			end
		end
	end

	-- дальние / без неймплейта: кэш клиента по полному GUID
	if entries and GetPlayerInfoByGUID then
		for i = 1, #entries do
			local e = entries[i]
			if e and e.kind == "p" and e.low and not map[GuidLowKey(e.low)] then
				local g = PlayerGuidString(e.low)
				if g then
					local _, class = GetPlayerInfoByGUID(g)
					addLow(e.low, class)
				end
			end
		end
	end

	return map
end

-- ScanUnits2: guid;dist;hp;mx;lvl;kind;reaction;utype;name;hipart;reactRaw;pw;mpw;inCombat[;rank]
local function ParseScanUnits2(list)
	local raw = {}
	for entry in list:gmatch("[^|]+") do
		local p, i, st = {}, 1, 1
		while true do
			local a, b = entry:find(";", st, true)
			if not a then p[i] = entry:sub(st); break end
			p[i] = entry:sub(st, a - 1)
			i = i + 1
			st = b + 1
		end
		raw[#raw + 1] = {
			low = p[1],
			dist = tonumber(p[2]) or 0,
			hp = tonumber(p[3]) or 0,
			maxhp = tonumber(p[4]) or 0,
			level = tonumber(p[5]) or 0,
			kind = p[6] or "n",
			reaction = tonumber(p[7]) or 0,
			name = p[9] or "?",
			hipart = p[10],
			power = tonumber(p[12]) or 0,
			maxpower = tonumber(p[13]) or 0,
			serverCombat = (tonumber(p[14]) or 0) ~= 0,
			rank = tonumber(p[15]) or 0, -- new DLL; 0 on old builds
		}
	end
	return raw
end

-- OM flap: GUID в кэше ≤60с и опрашиваем; в UI только если есть live-данные
-- (ScanUnits2 / nameplate / ObjByGuid) не старше PLAYER_LIVE_SEC.
-- Stale вроде «завис на 164» в список не тащим. ObjByGuid miss — пауза 3с + лимит/скан.
local PLAYER_RETAIN_SEC = 60
local PLAYER_LIVE_SEC = 5
local OBJGUID_MISS_COOLDOWN = 3
local OBJGUID_MAX_PER_SCAN = 3

local function CopyScanItem(item)
	return {
		low = item.low,
		dist = item.dist,
		hp = item.hp,
		maxhp = item.maxhp,
		level = item.level,
		kind = item.kind,
		reaction = item.reaction,
		name = item.name,
		hipart = item.hipart,
		power = item.power,
		maxpower = item.maxpower,
		serverCombat = item.serverCombat,
		rank = item.rank,
		retained = item.retained,
	}
end

local function TokenDistYards(tok)
	if not tok or not UnitExists(tok) then return nil end
	if UnitDistanceSquared then
		local ok, d2 = pcall(UnitDistanceSquared, tok)
		if ok and type(d2) == "number" and d2 >= 0 then
			return math.sqrt(d2)
		end
	end
	return nil
end

local function DistFromObjByGuid(rs, low, meX, meY, meZ)
	if not meX then return nil end
	local s = select(1, rs:Gate("ObjByGuid", tostring(low)))
	if type(s) ~= "string" or not s:find("found=", 1, true) or s:find("found=null", 1, true) then
		return nil, false
	end
	local x, y, z = s:match("pos=([%-%d%.]+),([%-%d%.]+),([%-%d%.]+)")
	x, y, z = tonumber(x), tonumber(y), tonumber(z)
	if not x then return nil, true end
	local dx, dy, dz = x - meX, y - meY, (z or 0) - (meZ or 0)
	return math.sqrt(dx * dx + dy * dy + dz * dz), true
end

-- Добивает raw игроками из retain-кэша, которых ScanUnits2 сейчас не вернул.
local function MergeRetainedPlayers(rs, raw, tokenMap, radius)
	rs._playerRetain = rs._playerRetain or {}
	local cache = rs._playerRetain
	local now = GetTime()
	local inRaw = {}

	for i = 1, #raw do
		local item = raw[i]
		if item.kind == "p" and not item.retained then
			local k = GuidLowKey(item.low)
			inRaw[k] = true
			-- scanSeen/liveSeen только из настоящего ScanUnits2
			cache[k] = {
				scanSeen = now,
				liveSeen = now,
				item = CopyScanItem(item),
			}
		end
	end

	for k, ent in pairs(cache) do
		if (now - (ent.scanSeen or 0)) > PLAYER_RETAIN_SEC then
			cache[k] = nil
		end
	end

	local meX, meY, meZ
	local function ensureMe()
		if meX then return end
		-- Cached UnitPosN (was raw gate every retain miss → dungeon UnitPosN storm).
		local ok, x, y, z
		if rs.UnitPosCached then
			ok, x, y, z = rs:UnitPosCached("player", 0.25)
		else
			local gate = _G.RavenEraGateRaw or _G.RavenEraGate
			if type(gate) ~= "function" then return end
			local okp
			okp, ok, x, y, z = pcall(gate, "UnitPosN", "player")
			if not okp then return end
		end
		if ok and type(x) == "number" then
			meX, meY, meZ = x, y, z
		end
	end

	local added = 0
	local objCalls = 0
	for k, ent in pairs(cache) do
		if not inRaw[k] and ent.item and (now - (ent.scanSeen or 0)) <= PLAYER_RETAIN_SEC then
			local item = CopyScanItem(ent.item)
			item.retained = true
			local tok = tokenMap and (tokenMap[k] or tokenMap[tostring(item.low):lower()])
			local alive = false

			if tok and UnitExists(tok) then
				alive = true
				ent.objMissUntil = nil
				item.hp = UnitHealth(tok) or item.hp
				item.maxhp = UnitHealthMax(tok) or item.maxhp
				if item.maxhp <= 0 then item.maxhp = 1 end
				item.level = UnitLevel(tok) or item.level
				local d = TokenDistYards(tok)
				if d then item.dist = d end
				if UnitAffectingCombat and UnitAffectingCombat(tok) then
					item.serverCombat = true
				end
				local n = UnitName(tok)
				if n and n ~= "" then item.name = n end
			elseif not ent.objMissUntil or now >= ent.objMissUntil then
				if objCalls < OBJGUID_MAX_PER_SCAN then
					objCalls = objCalls + 1
					ensureMe()
					local d, objOk = DistFromObjByGuid(rs, item.low, meX, meY, meZ)
					if objOk then
						alive = true
						ent.objMissUntil = nil
						if d then item.dist = d end
					else
						ent.objMissUntil = now + OBJGUID_MISS_COOLDOWN
					end
				end
			end

			if alive then
				ent.liveSeen = now
				local keepSeen = ent.scanSeen
				ent.item = CopyScanItem(item)
				ent.item.retained = nil
				ent.scanSeen = keepSeen
			end

			-- UI: только если live-данные не старше 5с (кэш опрашиваем до 60с)
			if (now - (ent.liveSeen or 0)) <= PLAYER_LIVE_SEC then
				if not radius or item.dist <= (radius + 5) then
					raw[#raw + 1] = item
					added = added + 1
				end
			end
		end
	end
	return added
end

local function FlickerLog(line)
	if not RS._flickerLog then return end
	local gate = _G.RavenEraGateRaw or _G.RavenEraGate
	if type(gate) ~= "function" then return end
	-- AppendFile: path + SOH(\\1) + content (не `|`)
	pcall(gate, "AppendFile", "Logs/RS_Flicker.txt" .. string.char(1) .. tostring(GetTime()) .. " " .. line .. "\n")
end

function RS:StartFlickerLog(sec)
	self._flickerLog = true
	self._flickerPrevPlayers = self._flickerPrevPlayers or {}
	FlickerLog("START radius=" .. tostring(self.db and self.db.radius) .. " max=" .. tostring(self.db and self.db.maxTargets) .. " players=" .. tostring(self.db and self.db.includePlayers))
	local f = self._flickerStopFrame
	if not f then
		f = CreateFrame("Frame", "RavenScanFlickerStop")
		self._flickerStopFrame = f
	end
	f.t = 0
	f.limit = tonumber(sec) or 45
	f:SetScript("OnUpdate", function(self, dt)
		self.t = self.t + dt
		if self.t < self.limit then return end
		self:SetScript("OnUpdate", nil)
		FlickerLog("STOP")
		RS._flickerLog = false
		RS:Print("flicker log stop → Logs\\RS_Flicker.txt")
	end)
	self:Print("flicker log " .. tostring(f.limit) .. "s → Logs\\RS_Flicker.txt")
end

function RS:ApplyScanList(list2)
	-- Filter/sort/render a completed ScanUnits2 snapshot.
	local db = self.db
	local radius = tonumber(db.radius) or 40
	local raw = ParseScanUnits2(list2)

	local marks = ParseMarks()
	local search = (db.search or ""):lower()
	local found = {}
	-- токены рано: добиваем пустые имена игроков без DLL NameCache-скана
	local tokenMap = BuildTokenMap()
	-- игроки, выпавшие из OM vis: ≤60с держим GUID и освежаем точечно
	if db.includePlayers then
		local nRet = MergeRetainedPlayers(self, raw, tokenMap, radius)
		if self._flickerLog and nRet and nRet > 0 then
			FlickerLog(string.format("RETAIN_MERGE n=%d cache=%d", nRet, (function()
				local n = 0
				for _ in pairs(self._playerRetain or {}) do n = n + 1 end
				return n
			end)()))
		end
	end

	table.sort(raw, function(a, b) return a.dist < b.dist end)
	self.lastCount = #raw

	if #raw > 120 then
		for i = #raw, 121, -1 do raw[i] = nil end
	end

	for i = 1, #raw do
		local item = raw[i]
		local mark = marks[item.low:lower()]
		local reaction = item.reaction or 0
		local show

		-- Non-empty search bypasses every checkbox filter (reaction/dead/players/lvl1/critter).
		if search ~= "" then
			show = true
		elseif mark then
			show = (item.kind ~= "d" or db.includeDead)
		else
			-- Players: галка Players сама по себе (не требует Green/Friendly).
			-- NPC: hostile/neutral/friendly; reaction 0 — пропускаем фильтр.
			-- hideLevel1: critters/trivial (lvl<=1), плюс старый фильтр yellow maxhp<=8.
			local passDead = (item.kind ~= "d" or db.includeDead)
			local passPlayer = (item.kind ~= "p" or db.includePlayers)
			local passReact = (item.kind == "p") and true or PassesReaction(db, reaction)
			local passLvl = not (db.hideLevel1 and item.kind ~= "p" and (item.level or 0) <= 1)
			show = passDead and passPlayer and passReact and passLvl
				and not (item.kind ~= "p" and reaction == 4 and item.maxhp <= 8)
		end

		if show then
			local name = ResolveName(item.low, item.kind, item.name, tokenMap)
			if search == "" or name:lower():find(search, 1, true) then
				found[#found + 1] = {
					low = item.low,
					name = name,
					dist = item.dist,
					hp = item.hp,
					maxhp = item.maxhp > 0 and item.maxhp or 1,
					level = item.level,
					kind = item.kind,
					reaction = reaction,
					mark = mark,
					serverCombat = item.serverCombat,
					power = item.power or 0,
					maxpower = item.maxpower or 0,
					rank = item.rank or 0,
				}
			end
		end
	end

	self.lastFound = #found

	local sort = db.sort or "distance"
	if sort == "nearest" or sort == "farthest" then sort = "distance" end

	local function cmp(a, b)
		if sort == "hp" then
			local pa, pb = a.hp / a.maxhp, b.hp / b.maxhp
			if pa ~= pb then return pa < pb end
			return a.dist < b.dist
		elseif sort == "level" then
			if a.level ~= b.level then return a.level < b.level end
			return a.dist < b.dist
		end
		return a.dist < b.dist
	end

	local marked, normal = {}, {}
	for i = 1, #found do
		if found[i].mark then
			marked[#marked + 1] = found[i]
		else
			normal[#normal + 1] = found[i]
		end
	end
	table.sort(marked, function(a, b)
		if a.mark ~= b.mark then return a.mark < b.mark end
		return a.dist < b.dist
	end)
	table.sort(normal, cmp)

	if db.sortDir == "desc" then
		local reversed = {}
		for i = #normal, 1, -1 do reversed[#reversed + 1] = normal[i] end
		normal = reversed
	end

	local ordered = {}
	for i = 1, #marked do ordered[#ordered + 1] = marked[i] end
	for i = 1, #normal do ordered[#ordered + 1] = normal[i] end

	local anyPlayer = false
	for i = 1, #ordered do
		if ordered[i].kind == "p" then anyPlayer = true break end
	end
	local classColors = anyPlayer and BuildClassColors(tokenMap, ordered) or nil

	local maxTargets = tonumber(db.maxTargets) or 10
	local final = {}
	for i = 1, #ordered do
		local entry = ordered[i]
		-- бой уже из ScanUnits2 (desc+0x180); токен — только для E/R/B и ПКМ-меню
		entry.inCombat = entry.serverCombat and true or false
		local lowKey = GuidLowKey(entry.low)
		local tok = tokenMap[entry.low:lower()] or tokenMap[lowKey]
		if tok and UnitAffectingCombat and UnitAffectingCombat(tok) then
			entry.inCombat = true
		end
		entry.color = classColors and classColors[lowKey] or nil

		if entry.mark or not db.combatOnly or entry.inCombat then
			final[#final + 1] = entry
		end
		-- status/token только для строк, которые реально покажем
		if #final >= maxTargets * 2 and not db.combatOnly then break end
	end

	local tgtGuid = UnitGUID("target")
	local tgtLow = tgtGuid and tgtGuid:match("(%x+)$")
	local tgtKey = tgtLow and GuidLowKey(tgtLow) or nil

	local shown = {}
	for i = 1, math.min(#final, maxTargets) do
		local entry = final[i]
		local status, token = StatusOf(entry.low, tokenMap, entry.rank, entry.name)
		entry.status = status
		entry.token = token
		entry.isTarget = tgtKey ~= nil and GuidLowKey(entry.low) == tgtKey or false
		-- power уже из ScanUnits2; UnitPowerN запрещён (FindObjByGuidScan).
		shown[i] = entry
	end

	-- диагностика: игрок был в списке → пропал (дистанция при этом могла не меняться)
	if self._flickerLog then
		local rawBy, foundBy, shownBy = {}, {}, {}
		for i = 1, #raw do
			local e = raw[i]
			local k = GuidLowKey(e.low)
			rawBy[k] = e
		end
		for i = 1, #found do
			foundBy[GuidLowKey(found[i].low)] = found[i]
		end
		for i = 1, #shown do
			shownBy[GuidLowKey(shown[i].low)] = { i = i, e = shown[i] }
		end
		local prev = self._flickerPrevPlayers or {}
		for low, prevE in pairs(prev) do
			if not shownBy[low] then
				local r = rawBy[low]
				local fnd = foundBy[low]
				local reason
				if not r then
					reason = "not_in_ScanUnits2"
				elseif not fnd then
					reason = string.format("filtered kind=%s react=%s dead=%s name=%s",
						tostring(r.kind), tostring(r.reaction), tostring(r.kind == "d"), tostring(r.name))
				else
					-- в found, но не в top maxTargets
					local idx
					for j = 1, #ordered do
						if GuidLowKey(ordered[j].low) == low then idx = j break end
					end
					reason = string.format("cut_by_maxTargets idx=%s max=%s rawN=%s foundN=%s",
						tostring(idx), tostring(maxTargets), tostring(#raw), tostring(#found))
				end
				FlickerLog(string.format("DROP %s name=%s prevDist=%.1f %s",
					low, tostring(prevE.name), tonumber(prevE.dist) or -1, reason))
				if r then
					FlickerLog(string.format("  raw dist=%.1f hp=%s/%s kind=%s react=%s combat=%s retained=%s",
						tonumber(r.dist) or -1, tostring(r.hp), tostring(r.maxhp),
						tostring(r.kind), tostring(r.reaction), tostring(r.serverCombat),
						tostring(r.retained)))
				end
				-- OmGuidLoc на DROP убран: heap-scan при miss вешает кадр; OmDiag достаточно
				local diag = select(1, RS:Gate("OmDiag"))
				if diag then FlickerLog("  OmDiag " .. tostring(diag)) end
			end
		end
		local nextPrev = {}
		for low, pack in pairs(shownBy) do
			if pack.e.kind == "p" then
				nextPrev[low] = { name = pack.e.name, dist = pack.e.dist }
			end
		end
		-- также: игрок в raw, но не показан
		for low, r in pairs(rawBy) do
			if r.kind == "p" and not shownBy[low] and prev[low] then
				-- уже залогировали DROP
			elseif r.kind == "p" and not shownBy[low] and not prev[low] then
				FlickerLog(string.format("PLAYER_HIDDEN %s name=%s dist=%.1f inFound=%s",
					low, tostring(r.name), tonumber(r.dist) or -1, foundBy[low] and "yes" or "no"))
			end
		end
		self._flickerPrevPlayers = nextPrev
	end

	self.lastFinal = #final
	self.lastShown = #shown
	self.lastShownRows = shown
	self.lastShownAt = GetTime()
	self:ShowRows(shown)
end

local SU2_IDLE, SU2_RUNNING, SU2_READY, SU2_ERROR = 0, 1, 2, 3

function RS:RequestScanUnits2()
	-- Fast guard: after death/zone reload GetLocalPlayer can be null for a while.
	local playerAddr = self:Gate("GetLocalPlayer")
	if type(playerAddr) == "string" and playerAddr:match("^0+$") then
		self:SetPlayerFound(false)
		self._su2NextRequestAt = GetTime() + 0.5
		return nil
	end
	if type(playerAddr) == "string" and playerAddr ~= "" then
		self:SetPlayerFound(true)
	end
	local radius = tonumber(self.db.radius) or 40
	local gen = tonumber(self:Gate("ScanUnits2ReqN", tostring(radius)))
	if not gen or gen <= 0 then return nil end
	self._su2StartedAt = GetTime()
	return gen
end

function RS:ScanTick()
	-- Called every frame by the driver. Poll advances at most one 2-4 ms slice;
	-- once the DLL reports READY we apply the snapshot and schedule the next request.
	local db = self.db
	if not db or not db.enabled or not self.frame or not self.frame:IsShown() then return end
	local now = GetTime()
	if self.pauseUntil and now < self.pauseUntil then return end
	if self._su2NextRequestAt and now < self._su2NextRequestAt then return end

	local state, gen, ageMs, n2, list2, processed, total = self:Gate("ScanUnits2PollN")
	state = tonumber(state) or SU2_IDLE
	gen = tonumber(gen) or 0
	if state == SU2_READY then
		if gen ~= self._su2AppliedGen then
			self._su2LastList = list2
			self:ApplyScanList(list2)
			self._su2AppliedGen = gen
			self._su2LastAge = tonumber(ageMs) or 0
			self._su2LastCount = tonumber(n2) or 0
			self:SetPlayerFound(true)

			-- Adaptive cadence, as before, but measured from the whole async job.
			local elapsed = self._su2StartedAt and (now - self._su2StartedAt) or 0
			local interval = 0.25
			if elapsed > 0.12 then interval = 0.75
			elseif elapsed > 0.06 then interval = 0.40 end
			if self.lastCount and self.lastCount > 80 then interval = 0.75 end
			if self.OnUpdateFrame then self.OnUpdateFrame.interval = interval end
			self._su2NextRequestAt = now + interval
		end
		if not self._su2NextRequestAt or now >= self._su2NextRequestAt then
			if self:RequestScanUnits2() then self._su2NextRequestAt = nil end
		end
	elseif state == SU2_RUNNING then
		self._su2Processed = processed or 0
		self._su2Total = total or 0
	elseif state == SU2_ERROR then
		self:SetPlayerFound(false)
		if not self._su2NextRequestAt or now >= self._su2NextRequestAt then
			self._su2NextRequestAt = now + 0.5
			if self:RequestScanUnits2() then self._su2NextRequestAt = nil end
		end
	else -- SU2_IDLE: first request (or after a loader restart)
		if not self._su2NextRequestAt or now >= self._su2NextRequestAt then
			if self:RequestScanUnits2() then self._su2NextRequestAt = nil end
		end
	end
end

function RS:Scan()
	-- UI-facing refresh: filters/search/sort re-apply the last completed snapshot
	-- immediately; the driver (ScanTick) advances the async job every frame.
	local playerAddr = self:Gate("GetLocalPlayer")
	if type(playerAddr) == "string" and playerAddr:match("^0+$") then
		self:SetPlayerFound(false)
		return
	end
	if type(playerAddr) == "string" and playerAddr ~= "" then
		self:SetPlayerFound(true)
	end
	if self._su2LastList then
		self:ApplyScanList(self._su2LastList)
	end
	self:ScanTick()
end
