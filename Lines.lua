local _, ns = ...
local L = ns.L

-- The chat with a controller. The cross never goes into the game's chat, and the game's chat line wants a keyboard:
-- * the lines of a tab in a window of ours, one under the other: a line chosen gives its card (answer the person, greet
--   them, quote the line, what is known of them, invite them; its links read, tried on, said again);
-- * what opens the chat's line with a mouse (Reply on a card, a greeting, a quote) asks for the words instead, on
--   Wanderer's keyboard, and sends them on the press.
-- Reading only, nothing kept. Lines the game keeps secret are left out.

local W = Wanderer
local U = W and W.Util
local Skin = W and W.Skin
local Safe, Clean = U and U.Safe, U and U.Clean

local WIDTH, ROWS, ROW_HEIGHT = 620, 11, 36
local MOST = 300 -- lines read, the newest
local LINKS_MOST = 6 -- links of one line told on its card
local WORDS_MOST = 255

local window, area
local rows = {}
local lines = {} -- { text, r, g, b }, the oldest first
local offset = 0 -- lines skipped from the newest
local source -- the chat window read, nil for a list given

local function Pad() return U.UsingPad and U.UsingPad() or false end

-- Writing -----------------------------------------------------------------------------------------------------------

local KINDS = { ["/g"] = "GUILD", ["/o"] = "OFFICER", ["/p"] = "PARTY", ["/raid"] = "RAID", ["/i"] = "INSTANCE_CHAT", ["/s"] = "SAY" }

-- The words the chat's line would open with ("/g Re: ", "/w Name "): asked for, then sent there. False when that is no
-- line this can write.
function ns.PadWrite(text)
	local slash, rest = (text or ""):match("^(/%S+)%s*(.*)$")
	local kind, who = slash and KINDS[slash:lower()], nil
	if slash and slash:lower() == "/w" then
		who, rest = rest:match("^(%S+)%s*(.*)$")
		kind = who and "WHISPER"
	end
	if not kind then return false end
	local place = who and ns.Who(who) or _G[kind == "INSTANCE_CHAT" and "INSTANCE_CHAT" or kind] or kind
	Skin.AskText(L.LINES_WRITE:format(place or who), rest or "", function(words)
		words = strtrim(words or "")
		if words == "" then return end
		local send = C_ChatInfo and C_ChatInfo.SendChatMessage or SendChatMessage
		if send then Safe(send, words, kind, nil, who) end
	end, WORDS_MOST)
	return true
end

-- A line's card -----------------------------------------------------------------------------------------------------

-- The links of a line: { link, text (the whole of it, color and name), name }, a person's apart.
local function Links(text)
	local list, people = {}, {}
	for whole, link, name in text:gmatch("(|H([^|]+)|h(.-)|h)") do
		if link:find("^player:") then
			people[#people + 1] = link
		elseif not link:find("^channel:") and not link:find("^BNplayer") and #list < LINKS_MOST then
			-- (its color with it, when it has one: the game only takes back a link as it was made)
			local from = text:find(whole, 1, true)
			local color = from and text:sub(1, from - 1):match("(|c[^|]+)$")
			list[#list + 1] = { link = link, text = color and (color .. whole .. "|r") or whole, name = name }
		end
	end
	return list, people[1]
end
ns.LineLinks = Links -- (tests)

local function LinkRow(entry, owner)
	local kind = entry.link:match("^([^:]+)")
	return { text = entry.text, glyph = "chevron", onClick = function()
		if (kind ~= "item" and kind ~= "spell" and kind ~= "enchant") or not Skin.PadLinkRows then
			return ns.ClickLink(entry.link, entry.text, "LeftButton", owner)
		end
		local choices = { { text = L.LINES_READ, glyph = "chevron", onClick = function() ns.ClickLink(entry.link, entry.text, "LeftButton", owner) end } }
		for _, row in ipairs(Skin.PadLinkRows(entry.text, owner)) do choices[#choices + 1] = row end
		Skin.ActionCard(owner, { title = U.LinkName(entry.text), rows = choices })
	end }
end

-- What can be done with a line (its words as the chat shows them). False when there is nothing.
function ns.LineCard(owner, text)
	if type(text) ~= "string" or U.IsSecret(text) then return false end
	local links, person = Links(text)
	local who = person and ns.ParsePlayerLink and ns.ParsePlayerLink(person)
	if who and who.name == ns.Me() then who = nil end
	local list = {}
	if who then
		list[#list + 1] = { text = L.REPLY_TO:format(who.name), glyph = "chevron", onClick = function() ns.ReplyPerson(who) end }
		list[#list + 1] = { text = L.LINES_WHISPER:format(who.name), glyph = "chevron", onClick = function() ns.Whisper(who.full) end }
		list[#list + 1] = { text = L.REPLY_GREET:format(who.name), glyph = "star", onClick = function() ns.GreetPerson(who) end }
		if ns.LineByID(who.lineID) then
			list[#list + 1] = { text = L.REPLY_QUOTE, glyph = "chevron", onClick = function() ns.QuotePerson(who) end }
		end
	end
	for _, entry in ipairs(links) do list[#list + 1] = LinkRow(entry, owner) end
	if who and ns.PersonRows then
		for _, row in ipairs(ns.PersonRows(who)) do list[#list + 1] = row end
	end
	if not list[1] then return false end
	Skin.ActionCard(owner, { title = who and who.name or L.LINES_LINE, rows = list, width = 300 })
	return true
end

-- The window --------------------------------------------------------------------------------------------------------

local function Draw()
	if not window then return end
	offset = math.max(0, math.min(offset, math.max(0, #lines - ROWS)))
	local last = #lines - offset
	for index, row in ipairs(rows) do
		-- (the newest at the foot, as in the chat)
		local line = lines[last - ROWS + index]
		row.line = line
		row:SetShown(line ~= nil)
		if line then
			row.words:SetText(line.text)
			row.words:SetTextColor(line.r or 1, line.g or 1, line.b or 1)
		end
	end
	window.empty:SetShown(lines[1] == nil)
end

local function Scroll(delta)
	offset = offset + delta * 3
	Draw()
end

local function Read(frame)
	wipe(lines)
	if not (frame and frame.GetNumMessages and frame.GetMessageInfo) then return end
	local count = Clean(Safe(frame.GetNumMessages, frame)) or 0
	for index = math.max(1, count - MOST + 1), count do
		local text, r, g, b = Safe(frame.GetMessageInfo, frame, index)
		if type(text) == "string" and not U.IsSecret(text) then
			lines[#lines + 1] = { text = ns.Unpainted and ns.Unpainted(text) or text, r = Clean(r), g = Clean(g), b = Clean(b) }
		end
	end
end

local function TabName(frame)
	local id = frame and frame.GetID and frame:GetID()
	local name = id and GetChatWindowInfo and Clean(Safe(GetChatWindowInfo, id))
	return type(name) == "string" and name ~= "" and name or L.LINES_TAB
end

local function Tabs(owner)
	local list = {}
	for index = 1, NUM_CHAT_WINDOWS or 10 do
		local frame = _G["ChatFrame" .. index]
		local tab = _G["ChatFrame" .. index .. "Tab"]
		if frame and (frame:IsShown() or (tab and tab:IsShown())) and not ns.IsCombatLogFrame(frame) then
			list[#list + 1] = { text = TabName(frame), glyph = frame == source and "check" or false, onClick = function() ns.OpenLines(frame) end }
		end
	end
	Skin.ActionCard(owner, { title = L.LINES_TAB, rows = list })
end

local function NewRow(index)
	local row = CreateFrame("Button", nil, area)
	row:SetHeight(ROW_HEIGHT)
	row:SetPoint("TOPLEFT", area, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
	row:SetPoint("RIGHT", area, "RIGHT", 0, 0)
	row.words = row:CreateFontString(nil, "OVERLAY", "ChatFontNormal")
	row.words:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -3)
	row.words:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -6, 3)
	row.words:SetJustifyH("LEFT")
	row.words:SetJustifyV("MIDDLE")
	if row.words.SetWordWrap then row.words:SetWordWrap(true) end
	if row.words.SetMaxLines then row.words:SetMaxLines(2) end
	local hover = row:CreateTexture(nil, "HIGHLIGHT")
	hover:SetAllPoints()
	hover:SetColorTexture(1, 1, 1, Skin.HOVER or 0.05)
	row:SetScript("OnClick", function(self)
		if not self.line then return end
		Skin.Play("click")
		ns.LineCard(self, self.line.text)
	end)
	-- (cut after two lines: the whole of it beside)
	row:SetScript("OnEnter", function(self)
		if self.line and self.words.IsTruncated and self.words:IsTruncated() then Skin.ShowTip(self, self.line.text, "ANCHOR_RIGHT") end
	end)
	row:SetScript("OnLeave", function(self) Skin.HideTip(self) end)
	row.padFirst = index == ROWS or nil -- (the newest line first)
	return row
end

local function Make()
	window = Skin.CreateWindow("WandererChatLines", "MEDIUM")
	Skin.Sounds(window, Skin.SOUNDS.open, Skin.SOUNDS.close)
	Skin.Dress(window, { "CENTER", UIParent, "CENTER", 0, 60 }, "chatLines")
	local _, _, m = Skin.Header(window, "Wanderer", L.LINES_TITLE, { settings = "ext:chat" })
	window:SetSize(WIDTH, m + 46 + ROWS * ROW_HEIGHT + 40 + m)
	area = CreateFrame("Frame", nil, window)
	area:SetPoint("TOPLEFT", window, "TOPLEFT", m, -(m + 46))
	area:SetPoint("RIGHT", window, "RIGHT", -m, 0)
	area:SetHeight(ROWS * ROW_HEIGHT)
	area:EnableMouseWheel(true)
	area:SetScript("OnMouseWheel", function(_, delta) Scroll(delta > 0 and 1 or -1) end)
	for index = 1, ROWS do rows[index] = NewRow(index) end
	window.empty = Skin.Text(window, "GameTooltipText", "muted")
	window.empty:SetPoint("CENTER", area, "CENTER")
	window.empty:SetText(L.SEARCH_EMPTY)
	window.tab = Skin.SmallButton(window, L.LINES_TAB, Tabs)
	window.tab:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", m, m)
	window.say = Skin.SmallButton(window, L.LINES_SAY, function(self)
		local choices = {}
		local function Add(slash, words) choices[#choices + 1] = { text = words, glyph = "chevron", onClick = function() ns.PadWrite(slash) end } end
		if IsInGroup and _G.LE_PARTY_CATEGORY_INSTANCE and Clean(Safe(IsInGroup, _G.LE_PARTY_CATEGORY_INSTANCE)) then Add("/i ", _G.INSTANCE_CHAT)
		elseif IsInRaid and Clean(Safe(IsInRaid)) then Add("/raid ", _G.RAID) elseif IsInGroup and Clean(Safe(IsInGroup)) then Add("/p ", _G.PARTY) end
		if IsInGuild and Clean(Safe(IsInGuild)) then Add("/g ", _G.GUILD) end
		Add("/s ", _G.SAY or "Say")
		Skin.ActionCard(self, { title = L.LINES_SAY, rows = choices })
	end)
	window.say:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -m, m)
	-- (a link read beside the lines goes with them)
	window:HookScript("OnHide", function()
		local tip = _G.ItemRefTooltip
		if tip and tip.wandererLink and tip:IsShown() then tip:Hide() end
	end)
end

-- The lines of a chat window (else the tab in view), or a list given ({ words }: the lines kept out of the channels).
function ns.OpenLines(frame)
	if not window then Make() end
	source = nil
	if type(frame) == "table" and frame.GetNumMessages == nil then
		wipe(lines)
		for _, text in ipairs(frame) do lines[#lines + 1] = { text = text } end
	else
		source = type(frame) == "table" and frame or SELECTED_CHAT_FRAME or DEFAULT_CHAT_FRAME
		Read(source)
	end
	window.tab:SetLabel(source and TabName(source) or L.QUIET_TITLE)
	offset = 0
	window:SetScale(Skin.FitScale(window))
	window:Show()
	Skin.Get(window):Layout()
	Draw()
end
ns.LinesWindow = function() return window, rows end -- (tests)

-- The button of another window of the chat's, shown with a controller only.
function ns.LinesButton(parent, given)
	local button = Skin.SmallButton(parent, L.LINES_CHOOSE, function() ns.OpenLines(given()) end)
	local function Told() button:SetShown(Pad()) end
	parent:HookScript("OnShow", Told)
	Told()
	return button
end
