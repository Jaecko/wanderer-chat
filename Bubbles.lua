local _, ns = ...

-- The speech bubbles the game draws over heads in the world (say, yell, what an NPC says, your group), dressed as
-- Wanderer's tooltips (the kit's own tooltip skin, whatever the chat's look or the colors chosen in it): the kit's font, the words in a neutral light, the speaker's name on top (the
-- class color for a player, a soft gold for a creature). The game's own bubble option stays the player's: no
-- bubble is made here, only the ones the game shows are dressed.
-- Safe by construction: the game forbids touching bubbles in an instance (C_ChatBubbles hands none out there, and
-- nothing is tried): they stay the game's own, silently. Looked for only after a chat line that makes a bubble (the
-- next frame, then a moment later), never each frame. Each bubble is dressed once, then kept dressed (its words
-- and name read again when the game gives it a new line). Off: every piece back as it was.

local W = Wanderer
local U = W and W.Util
local Skin = W and W.Skin
local Clean = U and U.Clean

local WORDS = { 0.95, 0.93, 0.88 } -- the words, in the tooltips' light
local NAME_SCALE = 0.85
local NAME_AIR = 3 -- room under the name
local NAME_PAD = 12 -- the name's distance from the bubble's sides
local KEEP, MOST = 30, 16 -- seconds a line is remembered for its speaker, how many lines

-- The events that make a bubble: said near you (the world), a creature, your group (when the game shows them).
local EVENTS = { CHAT_MSG_SAY = false, CHAT_MSG_YELL = false, CHAT_MSG_MONSTER_SAY = true, CHAT_MSG_MONSTER_YELL = true,
	CHAT_MSG_MONSTER_PARTY = true, CHAT_MSG_PARTY = false, CHAT_MSG_PARTY_LEADER = false, CHAT_MSG_RAID = false,
	CHAT_MSG_RAID_LEADER = false }

local dressed = setmetatable({}, { __mode = "k" }) -- holder -> what it was, and what is drawn on it
local recent = {} -- { text, name, guid, npc, at }, the newest last
local scheduled = false

local function Gold()
	local colors = rawget(Skin, "SCREEN_COLORS") or Skin.COLORS
	return colors.gold
end

local function Wanted()
	local settings = ns.Settings()
	return ns.On() and settings and settings.worldBubbles and not ns.Yields("chatLook")
		and C_ChatBubbles ~= nil and C_ChatBubbles.GetAllChatBubbles ~= nil and true or false
end

-- The game keeps its bubbles in an instance: nothing is touched there.
local function Forbidden()
	return Clean(U.Safe(IsInInstance)) and true or false
end

-- What was heard -------------------------------------------------------------------------------------------------

local function Hear(_, event, text, sender, _, _, _, _, _, _, _, _, _, guid)
	if EVENTS[event] == nil or not Wanted() then return false end
	text, sender, guid = Clean(text), Clean(sender), Clean(guid)
	if type(text) ~= "string" or text == "" or type(sender) ~= "string" then return false end
	local now = GetTime()
	for index = #recent, 1, -1 do
		if now - recent[index].at > KEEP then table.remove(recent, index) end
	end
	recent[#recent + 1] = { text = text, name = ns.Who(sender) or sender, guid = guid, npc = EVENTS[event], at = now }
	if #recent > MOST then table.remove(recent, 1) end
	return true
end

-- Who said these words (the last line with the same words).
local function Speaker(text)
	if type(text) ~= "string" then return nil end
	for index = #recent, 1, -1 do
		if recent[index].text == text then return recent[index] end
	end
end

-- Dressing -------------------------------------------------------------------------------------------------------

local function FontPath()
	local object = Skin.FontFor and Skin.FontFor("GameTooltipText")
	if type(object) == "table" and object.GetFont then return (object:GetFont()) end
end

-- The game's art of the bubble (its nine pieces), told apart from its words and its tail.
local function Pieces(holder)
	local list = {}
	for _, region in ipairs({ holder:GetRegions() }) do
		if region ~= holder.String and region ~= holder.Tail and region.GetObjectType and region:GetObjectType() == "Texture"
			and not region.wandererBubble then
			list[#list + 1] = region
		end
	end
	if holder.NineSlice and holder.NineSlice.SetAlpha then list[#list + 1] = holder.NineSlice end
	return list
end

local function Make(holder)
	local state = { texts = {} }
	-- The ground, a tooltip of the kit under the bubble's words (a frame of the bubble itself, one level below it).
	local parent = holder:GetParent() or holder
	local ok, plate = pcall(CreateFrame, "Frame", nil, parent, "TooltipBackdropTemplate")
	if not (ok and plate) then plate = CreateFrame("Frame", nil, parent) end
	plate.wandererBubble = true
	plate:SetFrameStrata(holder:GetFrameStrata())
	plate:SetFrameLevel(math.max(0, holder:GetFrameLevel() - 1))
	state.skin = Skin.Attach and Skin.Attach(plate)
	if state.skin then state.skin.minOpacity = rawget(Skin, "TOOLTIP_MIN_OPACITY") or state.skin.minOpacity end
	state.plate = plate
	state.name = plate:CreateFontString(nil, "OVERLAY")
	state.name.wandererBubble = true
	state.name:SetJustifyH("LEFT")
	if state.name.SetWordWrap then state.name:SetWordWrap(false) end
	if state.name.SetShadowOffset then
		state.name:SetShadowOffset(1, -1)
		state.name:SetShadowColor(0, 0, 0, 0.9)
	end
	-- (what the game had: to give back)
	local string = holder.String
	state.fontObject = string.GetFontObject and string:GetFontObject() or nil
	state.font, state.size, state.flags = string:GetFont()
	state.r, state.g, state.b, state.a = string:GetTextColor()
	if holder.Tail then state.tailAlpha = holder.Tail:GetAlpha() end
	state.pieces = {}
	for _, region in ipairs(Pieces(holder)) do
		state.pieces[#state.pieces + 1] = { region, region:GetAlpha() }
	end
	return state
end

-- The ground over the bubble: a line higher for the name (only when the speaker is known), wider when the name is
-- longer than the words. The bubble's own points are never touched: the game lays its bubbles out again each frame.
local function Room(holder, state, height, wider)
	if state.room == height and state.wider == wider then return end
	state.room, state.wider = height, wider
	state.plate:ClearAllPoints()
	state.plate:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, height)
	state.plate:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", wider, 0)
	if state.skin and state.skin.Layout then pcall(state.skin.Layout, state.skin) end
end

-- The name's color: the class color for a player, a soft gold for a creature.
local function NameColor(who)
	local r, g, b
	if not who.npc then
		local _, class = U.Safe(GetPlayerInfoByGUID, who.guid)
		r, g, b = U.ClassColor(Clean(class))
	end
	if not r then r, g, b = unpack(Gold()) end
	return r, g, b
end

-- The words and the speaker, read again when the bubble holds other words.
local function Fill(holder, state)
	local string = holder.String
	local text = Clean(string:GetText())
	if state.text == text and state.filled then return end
	state.text, state.filled = text, true
	-- (the game's bubble art, its tail, its words' color: set again, the game may have set them for these words)
	for _, each in ipairs(state.pieces) do each[1]:SetAlpha(0) end
	if holder.Tail then holder.Tail:SetAlpha(0) end
	string:SetTextColor(WORDS[1], WORDS[2], WORDS[3], 1)
	local who = Speaker(text)
	local path = FontPath() or state.font
	if who and path and state.size then
		local size = math.max(8, math.floor(state.size * NAME_SCALE + 0.5))
		state.name:SetFont(path, size, "")
		state.name:SetTextColor(NameColor(who))
		state.name:SetText(who.name)
		state.name:ClearAllPoints()
		state.name:SetPoint("TOPLEFT", holder, "TOPLEFT", NAME_PAD, size - 3)
		state.name:Show()
		-- (a name longer than the words: the ground grows to the right, the name never cut)
		local width = Clean(U.Safe(holder.GetWidth, holder)) or 0
		local need = (Clean(U.Safe(state.name.GetStringWidth, state.name)) or 0) + NAME_PAD * 2
		Room(holder, state, size + NAME_AIR, math.max(0, math.ceil(need - width)))
	else
		state.name:SetText("")
		state.name:Hide()
		Room(holder, state, 0, 0)
	end
end

local function Dress(holder)
	local state = dressed[holder]
	if not state then
		state = Make(holder)
		dressed[holder] = state
	end
	if not state.on then
		state.on = true
		local path = FontPath()
		if path and state.size then holder.String:SetFont(path, state.size, state.flags or "") end
	end
	state.plate:Show()
	-- (the tooltips' look as it is now: their style may have changed since)
	if state.skin and state.skin.ApplyStyle then pcall(state.skin.ApplyStyle, state.skin) end
	Fill(holder, state)
end

local function Undress(holder, state)
	state.plate:Hide()
	state.name:SetText("")
	for _, each in ipairs(state.pieces) do each[1]:SetAlpha(each[2] or 1) end
	if holder.Tail then holder.Tail:SetAlpha(state.tailAlpha or 1) end
	local string = holder.String
	if state.fontObject and string.SetFontObject then
		string:SetFontObject(state.fontObject)
	elseif state.font then
		string:SetFont(state.font, state.size or 12, state.flags or "")
	end
	string:SetTextColor(state.r or 1, state.g or 1, state.b or 1, state.a or 1)
	state.on, state.filled, state.text = false, false, nil
end

-- A look at the bubbles standing now ---------------------------------------------------------------------------------

function ns.ScanBubbles()
	if not Wanted() or Forbidden() then return 0 end
	local ok, bubbles = pcall(C_ChatBubbles.GetAllChatBubbles)
	if not ok or type(bubbles) ~= "table" then return 0 end
	local count = 0
	for _, frame in pairs(bubbles) do
		-- (the one child holds the bubble; another addon's own dressing is left to it)
		local holder = not rawget(frame, "IsSkinnedElvUI") and frame.GetChildren and (frame:GetChildren())
		if type(holder) == "table" and holder.String and holder.GetRegions and not holder:IsForbidden() then
			Dress(holder)
			count = count + 1
		end
	end
	return count
end

-- Every bubble given back to the game.
-- (the game recycles its bubbles: one we dressed may be shown again in an instance, so our own regions go first,
-- whatever the rest does)
local function UndressAll()
	for holder, state in pairs(dressed) do
		pcall(state.plate.Hide, state.plate)
		pcall(Undress, holder, state)
	end
end

function ns.RefreshBubbles()
	if Wanted() and not Forbidden() then
		ns.ScanBubbles()
	else
		UndressAll()
	end
end

-- (tests) how many bubbles hold the glass now
function ns.BubblesDressed()
	local count = 0
	for _, state in pairs(dressed) do
		if state.filled then count = count + 1 end
	end
	return count
end

function ns.InitBubbles()
	if not Skin then return end
	local events = CreateFrame("Frame")
	for event in pairs(EVENTS) do pcall(events.RegisterEvent, events, event) end
	events:RegisterEvent("PLAYER_ENTERING_WORLD")
	events:SetScript("OnEvent", function(_, event, ...)
		if event == "PLAYER_ENTERING_WORLD" then
			-- (a new place: what was said before is no one's now; in an instance, the game's own bubbles)
			wipe(recent)
			if not Wanted() or Forbidden() then UndressAll() end
			return
		end
		if not Hear(_, event, ...) or scheduled then return end
		-- (the bubble is made after the line: the next frame, then once more when the game has laid it out)
		scheduled = true
		C_Timer.After(0, ns.ScanBubbles)
		C_Timer.After(0.3, function()
			scheduled = false
			ns.ScanBubbles()
		end)
	end)
	ns.RefreshBubbles()
end
