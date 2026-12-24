-- RavenScan :: slash-команды (лёгкие опции без Ace/ElvUI)
local ADDON, RS = ...

local function Bool(v)
	if v == "on" or v == "1" or v == "true" then return true end
	if v == "off" or v == "0" or v == "false" then return false end
	return nil
end

local function Help()
	RS:Print("/ravenscan — показать/скрыть окно")
	RS:Print("/ravenscan max 10 | radius 40 | sort nearest|farthest|hp")
	RS:Print("/ravenscan hostile on|off | neutral on|off | friendly on|off | players on|off | level1 on|off | dead on|off | combat on|off")
	RS:Print("/ravenscan targetmap on|off | targetmap size 11")
	RS:Print("/ravenscan search текст | lock | reset")
end

function RS:HandleCommand(msg)
	local db = self.db
	local cmd, rest = msg:match("^(%S*)%s*(.*)$")
	cmd = (cmd or ""):lower()
	rest = rest or ""

	if cmd == "" then
		self:Toggle()
		return
	elseif cmd == "help" then
		Help()
		return
	elseif cmd == "max" then
		local n = tonumber(rest)
		if n and n >= 1 and n <= 40 then
			db.maxTargets = math.floor(n)
			self:Print("maxTargets = " .. db.maxTargets)
			self:Scan()
		end
		return
	elseif cmd == "radius" then
		local n = tonumber(rest)
		if n and n >= 5 and n <= 200 then
			db.radius = n
			self:Print("radius = " .. n)
			self:Scan()
		end
		return
	elseif cmd == "sort" then
		local v = rest:lower()
		if v == "nearest" or v == "farthest" then v = "distance" end
		if v == "distance" or v == "hp" or v == "level" then
			db.sort = v
			self:Print("sort = " .. v)
			self:Scan()
		end
		return
	elseif cmd == "search" then
		db.search = rest
		if self.frame and self.frame.search then self.frame.search:SetText(rest) end
		self:Scan()
		return
	elseif cmd == "lock" then
		db.locked = not db.locked
		if self.UpdateLockButton then self:UpdateLockButton() end
		self:Print("locked = " .. tostring(db.locked))
		return
	elseif cmd == "targetmap" or cmd == "minimaptarget" then
		local sub, rest2 = rest:match("^(%S*)%s*(.*)$")
		sub = (sub or ""):lower()
		if sub == "size" then
			local n = tonumber(rest2)
			if n and n >= 8 and n <= 32 then
				db.targetMinimapSize = math.floor(n)
				self:Print("targetMinimapSize = " .. db.targetMinimapSize)
				if self.UpdateTargetMinimap then self:UpdateTargetMinimap() end
			end
			return
		end
		local value = Bool(sub ~= "" and sub or rest)
		if value ~= nil then
			db.showTargetMinimap = value
			self:Print("showTargetMinimap = " .. tostring(value))
			if self.UpdateTargetMinimap then self:UpdateTargetMinimap() end
		else
			self:Print("showTargetMinimap = " .. tostring(db.showTargetMinimap ~= false)
				.. " size=" .. tostring(db.targetMinimapSize or 11))
		end
		return
	elseif cmd == "reset" then
		local enabled = db.enabled
		for k, v in pairs(self.defaults) do db[k] = v end
		db.enabled = enabled
		if self.frame then
			self.frame:SetScale(db.scale)
			self.frame:ClearAllPoints()
			self.frame:SetPoint(db.point, UIParent, db.point, db.x, db.y)
		end
		self:Print("настройки сброшены")
		self:Scan()
		return
	end

	local value = Bool(rest)
	if value ~= nil then
		if cmd == "hostile" then db.includeHostile = value
		elseif cmd == "neutral" then db.includeNeutral = value
		elseif cmd == "friendly" then db.includeFriendly = value
		elseif cmd == "players" then db.includePlayers = value
		elseif cmd == "level1" or cmd == "trivial" then db.hideLevel1 = value
		elseif cmd == "dead" then db.includeDead = value
		elseif cmd == "combat" then db.combatOnly = value
		elseif cmd == "targetmap" then
			db.showTargetMinimap = value
			self:Print("showTargetMinimap = " .. tostring(value))
			if self.UpdateTargetMinimap then self:UpdateTargetMinimap() end
			return
		elseif cmd == "on" or cmd == "enable" then db.enabled = true
		elseif cmd == "off" or cmd == "disable" then db.enabled = false
		end
		self:Print(cmd .. " = " .. tostring(value))
		self:Scan()
		return
	end

	if cmd == "on" or cmd == "enable" then
		db.enabled = true
		self:Print("включён")
	elseif cmd == "off" or cmd == "disable" then
		db.enabled = false
		self:Print("выключен")
	else
		Help()
	end
end

SLASH_RAVENSCAN1 = "/ravenscan"
SLASH_RAVENSCAN2 = "/rs"
SlashCmdList["RAVENSCAN"] = function(msg)
	if not RS.db then return end
	RS:HandleCommand(msg or "")
end
