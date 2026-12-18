-- Shando's Better Identities: PAYDAY 3's roles, regrouped so each is about one thing.
--
-- 1.0 (Dec 17, 2026) starts over for the 3.12 roles; the skill trees of 0.27 and before are in git (a043abe).
-- Professional = the stealth thief: Smooth Operator (the first guard you kill won't trigger a radio call), Hall Pass,
-- Blend In, Beast Of Burden.
-- Grifter = the hostage role: Joker, Scare Tactics, Fast Negotiator, Stockholm Syndrome.
-- Stockholm Syndrome can also be bought like any other skill, for 3 points: see sellSkill.
-- Human Shield: SWAT and guards you face also back away from it (backOff). Scare Tactics: up to 3 SWAT hostages, with the
-- game's own second half of that skill, which 3.12 no longer gives anyone but still ships and still counts.
--
-- The game's two role assets are changed in place, so the game equips and saves them as always. Their free skills are
-- the game's own assets. Our perks are not: the perk slot holds our made-up skill only while the roles screen is open
-- (to show its name and text) and is empty otherwise, like Novice's, so a loadout sent to others never holds one.
-- The perks themselves are done here, host or solo only. Joker: hold C on a SWAT who has surrendered, tied up or not:
-- joker.dll (native/joker.c) ends the surrender, gives them a gun and converts them with the game's own conversion.
-- backOff reads the characters too, but only while you hold a human shield.
-- Smooth Operator: a dead guard's radio starts after about 2.5 s; before that, yours is marked as taken.
--
-- Rules from the other mods: only paths and plain values are kept between ticks; nothing reads every NPC; no soft
-- references are read; Multicast_ConvertToPlayerSide is never called on its own (Dec 17: half a convert, then a crash);
-- no RegisterKeyBind (see watchKey); OnRep_IsSurrendered is never called (it IS the surrender: test 1's Jokers cowered again).
local VERSION = "1.0"

local BASE = (function()
    local src = debug and debug.getinfo and debug.getinfo(1, "S").source or ""
    local dir = src:match("^@(.*)[/\\]Scripts[/\\]main%.lua$")
    return dir and (dir .. "/") or "ue4ss/Mods/ShandosBetterIdentities/"
end)()
local DLL, ART = BASE .. "joker.dll", BASE .. "art/"

local KEY, HOLD = "C", 0.5                           -- seconds
local MAX_JOKERS, RANGE = 2, 400                    -- cm
local DAMAGE_TAKEN, DAMAGE_DEALT = 0.8, 1.0         -- Alpha Wolf's numbers
local SK = "/Game/DLCs/00130-Skills2/Gameplay/Skill/"
-- free: the game's skills, by asset name; text: nil keeps the game's own role description
local ROLES = {
    DA_SkillRole_Professional = {
        perk = "Smooth Operator", perkText = "The first guard you kill won't trigger a radio call.", picture = "smooth.png",
        text = "This heister gets in, gets out and leaves nothing behind. Ideal for players who want the loot gone before anyone knows something is wrong.",
        free = { "DA_Casing_ClipboardBase", "DA_Casing_WalkingTallAced", "DA_Juggernaut_BeastOfBurdenAced" },
    },
    DA_SkillRole_Grifter = {
        perk = "Joker", perkText = "You can now convert any SWAT who has surrendered to make them fight for you. You can have up to 2 active Jokers at a time.", picture = "joker.png",
        free = { "DA_Manipulation_IntimidatorBase", "DA_Manipulation_TradingExpertAced", "DA_Manipulator_StockholmSyndrome" },
    },
}
-- No longer anyone's perk, so it's sold: next to Scare Tactics, Fast Negotiator and Trade Broker.
local SOLD = { skill = "DA_Manipulator_StockholmSyndrome", cost = 3, group = "UI.SkillPerk.Logistics", like = "DA_Manipulation_IntimidatorBase" }
local SCARE, SCARE_MORE, SHIELD = "DA_Manipulation_IntimidatorBase", "DA_Manipulation_IntimidatorAced", "Da_PistolSpec_PistolExploiterBase"
-- What these two do now, added to the game's own text (from: the sentence it replaces).
local TEXTS = {
    [SHIELD] = { to = "SWAT and guards in front of you keep their distance and back away while you face them with a human shield. Special-type enemies will still close in on you." },
    [SCARE] = { from = "You cannot have more than <Skill>1</> SWAT hostage at a time.", to = "You can have up to <Skill>3</> SWAT hostages at a time." },
}
local ROLE_PATH = "/Game/DLCs/00267-Roles/Gameplay/SkillRole/"
local JOKER_ROLE, SMOOTH_ROLE = "DA_SkillRole_Grifter", "DA_SkillRole_Professional"
local SWAT = "^CH_SWAT_"
-- You point and tell him to follow. By what you hold (its class name); anything else is held like a rifle.
local FP = "/Game/Gameplay/Animations/Animation/Player/FP/"
local POINT = {
    none = FP .. "Unarmed/Animations/AM_PLR_Cbt_Unrmd_Std_PointGesture_FP_01.AM_PLR_Cbt_Unrmd_Std_PointGesture_FP_01",
    pistol = FP .. "_Generics/HandGun2H/Animations/AM_PLR_Cbt_Hg2H_Std_PointGesture_FP_01.AM_PLR_Cbt_Hg2H_Std_PointGesture_FP_01",
    rifle = FP .. "_Generics/RiflePistolGrip/Animations/AM_PLR_Cbt_RiPG_Std_PointGesture_FP_01.AM_PLR_Cbt_RiPG_Std_PointGesture_FP_01",
    dual = "/Game/DLCs/00252-Western/Gameplay/Animations/Animation/Player/FP/_Generics/DualWield/AM_PLR_Cbt_CC_Std_PointGesture_FP_01.AM_PLR_Cbt_CC_Std_PointGesture_FP_01",
}
local FOLLOW_LINE = "/Game/Gameplay/Player/Comments/Wheel_comments/DA_Voice_Wheel_Follow.DA_Voice_Wheel_Follow"
local COMBAT, PANIC, SHIELD_VICTIM = 4, 5, 8        -- ESBZCharacterStance; 5: captives
local KEEP_AWAY, BACK_TO, IN_FRONT = 800, 1000, 0.5 -- cm, cm, cosine: within 60 degrees of where you face
local COLLAPSED, HIDDEN, HIT_INVISIBLE, SELF_HIT_INVISIBLE = 1, 2, 3, 4

-- ---------------------------------------------------------------- helpers

local function log(m) print("[BetterIdentities] " .. m .. "\n") end
local function valid(o)
    local ok, v = pcall(function() return o ~= nil and o:IsValid() end)
    return ok and v
end
local function later(ms, fn)
    if ExecuteInGameThreadWithDelay and pcall(ExecuteInGameThreadWithDelay, ms, fn) then return end
    ExecuteWithDelay(ms, function() ExecuteInGameThread(fn) end)
end
local function name(o)
    local s = "-"
    if valid(o) then pcall(function() s = o:GetFName():ToString() end) end
    return s
end
local function clsName(o)
    local s = "-"
    if valid(o) then pcall(function() s = o:GetClass():GetFName():ToString() end) end
    return s
end
local function pathOf(o)
    local p
    if valid(o) then pcall(function() p = o:GetFullName():match("^%S+%s+(.+)$") end) end
    return p
end
local function find(path)
    local o
    if path then pcall(function() o = StaticFindObject(path) end) end
    if valid(o) then return o end
end
local function load(path)                -- only for paths known to be in the game's files
    local k = find("/Script/Engine.Default__KismetSystemLibrary")
    if k and not find(path) then pcall(function() k:LoadAsset_Blocking(k:Conv_SoftObjPathToSoftObjRef(k:MakeSoftObjectPath(path))) end) end
    return find(path)
end
local function obj(o, field)
    local v
    if o then pcall(function() v = o[field] end) end
    if valid(v) then return v end
end
local function text(w)
    local s = ""
    if w then pcall(function() s = w:GetText():ToString() end) end
    return s
end

local warned = {}
local function guard(what, fn, ...)      -- an error is logged once, the loop goes on
    local ok, r = pcall(fn, ...)
    if not ok and not warned[what] then warned[what] = true log(what .. " error: " .. tostring(r)) end
    if ok then return r end
end

-- ---------------------------------------------------------------- the roles

local skillPath = {      -- asset name -> path; the two roles' own skills are added when they're first seen
    DA_Manipulation_IntimidatorBase = SK .. "TheProfessional/Manipulation/DA_Manipulation_IntimidatorBase.DA_Manipulation_IntimidatorBase",
    DA_Manipulation_TradingExpertAced = SK .. "TheProfessional/Manipulation/DA_Manipulation_TradingExpertAced.DA_Manipulation_TradingExpertAced",
    DA_Manipulation_IntimidatorAced = SK .. "TheProfessional/Manipulation/DA_Manipulation_IntimidatorAced.DA_Manipulation_IntimidatorAced",
    Da_PistolSpec_PistolExploiterBase = SK .. "TheHacker/PistolSpec/Da_PistolSpec_PistolExploiterBase.Da_PistolSpec_PistolExploiterBase",
    DA_Manipulator_StockholmSyndrome = "/Game/Gameplay/Skill/Manipulator/DA_Manipulator_StockholmSyndrome.DA_Manipulator_StockholmSyndrome",
}
local function skillAt(n) return find(skillPath[n]) end
local function roleAt(n) return find(ROLE_PATH .. n .. "." .. n) end
local function skillsOf(arr)
    local out = {}
    arr:ForEach(function(i, e) out[i] = e:get() end)
    return out
end
local function setPerk(role, perk)       -- nil = an empty slot, like Novice's
    if perk then role.SkillData = perk return name(role.SkillData) == name(perk) end
    if not obj(role, "SkillData") then return true end
    local novice = roleAt("DA_SkillRole_Rookie")
    if not novice or obj(novice, "SkillData") then return false end     -- only as long as the game has such a role itself
    pcall(function() role.SkillData = nil end)
    if obj(role, "SkillData") then pcall(function() role.SkillData = novice.SkillData end) end
    return obj(role, "SkillData") == nil
end

-- Changes both roles, if they aren't already (the game can load fresh copies). True when both are ours.
local function applyRoles()
    local roles = {}
    for n in pairs(ROLES) do
        roles[n] = roleAt(n)
        if not roles[n] then return false end
        for _, s in pairs(skillsOf(roles[n].FreeSkillArray)) do if valid(s) then skillPath[name(s)] = pathOf(s) end end
    end
    local new = {}
    for n, r in pairs(ROLES) do          -- everything is looked up before anything is changed
        new[n] = {}
        for i, a in ipairs(r.free) do
            new[n][i] = skillAt(a)
            if not new[n][i] then
                if not warned[a] then warned[a] = true log("not changed: " .. a .. " isn't loaded yet") end
                return false
            end
        end
    end
    for n, r in pairs(ROLES) do
        local role, have, changed = roles[n], skillsOf(roles[n].FreeSkillArray), false
        for i, s in ipairs(new[n]) do
            if name(have[i]) ~= name(s) then role.FreeSkillArray[i] = s changed = true end
        end
        if r.text and role.DescriptionText:ToString() ~= r.text then role.DescriptionText = FText(r.text) changed = true end
        local p = obj(role, "SkillData")
        if p and not pathOf(p):find("^/Engine/Transient") then
            changed = true
            if not setPerk(role, nil) then log(n .. ": couldn't empty the perk slot, the game's own perk stays") end
        end
        if changed then
            local l = {}
            for i, s in pairs(skillsOf(role.FreeSkillArray)) do l[i] = s.DisplayName:ToString() end
            log(role.DisplayName:ToString() .. " changed: " .. r.perk .. " + " .. table.concat(l, ", "))
        end
    end
    return true
end

-- Gives the skill its price and its group's tag. The game does the buying itself: it
-- charges PerkCost, saves the skill with the loadout by its asset path, and takes one without a store id
-- (AccelByteSkuNo None) as owned. Only its card has to be made (saleCard): the screen shows what's in the online store.
local function grouped(s)
    local yes = false
    s.AdditionalContextTagContainer.GameplayTags:ForEach(function(_, e) if e:get().TagName:ToString() == SOLD.group then yes = true end end)
    return yes
end
local function sellSkill()
    local s = skillAt(SOLD.skill)
    if not s or warned.group then return end
    if not grouped(s) then       -- as text, so the game builds the container itself
        local c = s:GetClass()
        while valid(c) and not grouped(s) do
            c:ForEachProperty(function(q)
                if q:GetFName():ToString() ~= "AdditionalContextTagContainer" then return end
                q:ImportText('(GameplayTags=((TagName="' .. SOLD.group .. '")))', q:ContainerPtrToValuePtr(s, 0), 0, s)
                return true
            end)
            c = c:GetSuperStruct()
        end
        if not grouped(s) then warned.group = true log("couldn't put " .. SOLD.skill .. " in a group: not for sale") return end
    end
    if s.PerkCost ~= SOLD.cost then
        s.PerkCost = SOLD.cost
        log(s.DisplayName:ToString() .. " is for sale: " .. s.PerkCost .. " points")
    end
end
local function skillTexts()
    for n, t in pairs(TEXTS) do
        local s = skillAt(n)
        local have = s and s.DescriptionText:ToString()
        if have and not have:find(t.to, 1, true) then
            local a, b = nil, nil
            if t.from then a, b = have:find(t.from, 1, true) end
            s.DescriptionText = FText(a and have:sub(1, a - 1) .. t.to .. have:sub(b + 1) or have .. "\n\n" .. t.to)
            log(s.DisplayName:ToString() .. ": text changed")
        end
    end
end

-- The skill's card on the skills screen: a list item like the game's, put where the screen's sorting would have it.
-- The screen makes new items whenever it fills its list (another group, sorting, after a purchase), so do we.
local sale = {}          -- path (the screen), list (its ListView's path), sig, picked (our card was the selected one)
local function listSig(lv)
    local n = lv:GetNumItems()
    return n < 1 and "0" or n .. "|" .. tostring(pathOf(lv:GetItemAt(0))) .. "|" .. tostring(pathOf(lv:GetItemAt(n - 1)))
end
local function selected(lv)
    local it
    pcall(function() it = lv:BP_GetSelectedItem() end)
    return valid(it) and it or nil
end
-- The game's own ways to sort (read in its code): by Equip, by Cost, by Name, each also the other way round. Which one is
-- on is told by the list itself: the screen's SortingTag named another one (Dec 17). When a short list fits several,
-- it's the last one that was certain.
local FREE, ON, OWNED, COST, NAME = 1, 2, 3, 4, 5
local SORTS = { { FREE, ON, OWNED, COST, NAME }, { FREE, COST, ON, OWNED, NAME }, { NAME } }
local function sortRow(it)
    local s = it.ItemData
    return { it.bIsDefault and 0 or 1, it.bIsEquipped and 0 or 1, it.bIsOwned and 0 or 1, s.PerkCost, s.DisplayName:ToString():lower() }
end
local function before(a, b, sort, down)
    for _, k in ipairs(sort) do
        if a[k] ~= b[k] then return (a[k] < b[k]) ~= down end
    end
    return false
end
local lastSort = { SORTS[1], false }
local function salePlace(items, it)               -- the index it goes before
    local rows, best, fits = {}, math.huge, {}
    for i, x in ipairs(items) do rows[i] = sortRow(x) end
    for _, s in ipairs(SORTS) do
        for _, d in ipairs({ false, true }) do
            local wrong = 0
            for i = 2, #rows do if before(rows[i], rows[i - 1], s, d) then wrong = wrong + 1 end end
            if wrong < best then best, fits = wrong, {} end
            if wrong == best then fits[#fits + 1] = { s, d } end
        end
    end
    local use = fits[1]
    for _, f in ipairs(fits) do if f[1] == lastSort[1] and f[2] == lastSort[2] then use = f end end
    if #fits == 1 then lastSort = use end
    local sort, down = use[1], use[2]
    local mine = sortRow(it)
    for i, r in ipairs(rows) do if before(mine, r, sort, down) then return i end end
    return #rows + 1
end
local function saleCard(scr)
    local lv, s = obj(scr, "ListView"), skillAt(SOLD.skill)
    if not (lv and s) or warned.group then return end
    local sig = listSig(lv)
    if sig == sale.sig then
        local it = selected(lv)
        sale.picked = it ~= nil and name(obj(it, "ItemData")) == SOLD.skill
        return
    end
    sale.sig, sale.list = sig, pathOf(lv)
    local items, like = {}, nil
    for i = 1, lv:GetNumItems() do
        local it = lv:GetItemAt(i - 1)
        local n = name(it.ItemData)
        if n == SOLD.skill then return end
        if n == SOLD.like then like = it end
        items[i] = it
    end
    if not like then return end                   -- another group
    local m = find("/Script/Starbreeze.Default__SBZSkillManager"):GetSkillManager(scr)
    local free = m:IsSkillInEquippedSkillRole(s)
    local on = free or m:IsSkillPerkEquipped(s)
    local it = StaticConstructObject(find("/Script/Starbreeze.SBZInventoryItemDecorator"), scr)
    if not valid(it) then return end
    it.ItemData, it.bIsOwned, it.bIsEquipped, it.bIsDefault = s, true, on, free
    it.ItemCategory, it.Cost, it.bShouldShowPrice = like.ItemCategory, like.Cost, false     -- Cost is a store price, not points
    local at, was = salePlace(items, it), selected(lv)
    lv:AddItem(it)
    for i = at, #items do lv:RemoveItem(items[i]) lv:AddItem(items[i]) end
    if sale.picked then was = it end
    if was and pathOf(selected(lv)) ~= pathOf(was) then lv:BP_SetSelectedItem(was) end
    sale.sig = listSig(lv)
    if not sale.told then
        sale.told = true
        log(string.format("%s: card %d of %d%s", s.DisplayName:ToString(), at, #items + 1, free and " (free with the role)" or on and " (bought)" or ""))
    end
end
local function saleLoop(p)
    if sale.path ~= p then return end
    local scr = find(p)
    if not scr then sale = {} return end
    local v = scr:GetVisibility()
    if v ~= COLLAPSED and v ~= HIDDEN then guard("skill card", saleCard, scr) end
    later(100, function() saleLoop(p) end)
end
-- Right after the screen filled its list, so the card doesn't come in late (the loop would see it too).
pcall(RegisterHook, "/Script/UMG.ListView:BP_SetListItems", function(self)
    if not sale.list or sale.due then return end
    local o = self:get()
    if name(o) ~= "ListView" or pathOf(o) ~= sale.list then return end
    sale.due = true
    later(1, function()
        sale.due = nil
        local scr = sale.path and find(sale.path)
        if scr then guard("skill card", saleCard, scr) end
    end)
end)

-- Our perks in the perk slots, only while the roles screen shows them.
local shown = false
local function showPerks(scr)
    shown = true
    for n, r in pairs(ROLES) do
        local role = roleAt(n)
        if role and not obj(role, "SkillData") then
            local perk = StaticConstructObject(find("/Script/Starbreeze.SBZSkillData"), scr)
            if not valid(perk) then error("the perk wasn't made") end
            perk.DisplayName, perk.DescriptionText = FText(r.perk), FText(r.perkText)
            setPerk(role, perk)
        end
    end
end
local function hidePerks()
    if not shown then return end
    shown = false
    for n in pairs(ROLES) do
        local role = roleAt(n)
        local p = role and obj(role, "SkillData")
        if p and pathOf(p):find("^/Engine/Transient") and not setPerk(role, nil) then log(n .. ": OUR PERK IS STILL IN THE ROLE, don't join others") end
    end
end

-- ---------------------------------------------------------------- the roles screen

local function show(w, v) if w and w:GetVisibility() ~= v then w:SetVisibility(v) end end
local pictures = {}                     -- file name -> path of the loaded texture
local function setPicture(im, file, ctx)
    if not im then return end
    if pictures[file] and pathOf(im.Brush.ResourceObject) == pictures[file] then return end
    local t = find(pictures[file])      -- the game drops it once nothing shows it
    if not t then
        if pictures[file] == false then return end
        t = find("/Script/Engine.Default__KismetRenderingLibrary"):ImportFileAsTexture2D(ctx, ART .. file)
        if not valid(t) then pictures[file] = false log(file .. " didn't load") return end
        pictures[file] = pathOf(t)
    end
    im:SetBrushFromTexture(t, false)
end


local function entries(box)
    local out, list = {}, nil
    pcall(function() list = box:GetAllEntries() end)
    for _, e in pairs(type(list) == "table" and list or {}) do
        local w = e
        pcall(function() if e.get then w = e:get() end end)
        if valid(w) then out[#out + 1] = w end
    end
    return out
end
local function each(w, depth, f)        -- walks the widgets under w; f returns true to go no deeper there
    if not valid(w) or depth > 16 or f(w) then return end
    local n = 0
    pcall(function() n = w:GetChildrenCount() end)
    for i = 0, n - 1 do each(w:GetChildAt(i), depth + 1, f) end
    each(obj(obj(w, "WidgetTree"), "RootWidget"), depth + 1, f)
    if clsName(w) == "DynamicEntryBox" then for _, e in ipairs(entries(w)) do each(e, depth + 1, f) end end
end
local screen = {}        -- path, dressed (our perks are in, the panel was redrawn)
local function rolesPass(scr)
    if not applyRoles() then return end
    local ip = obj(scr, "WBP_Infopanel")
    if not screen.dressed then
        showPerks(scr)
        screen.dressed = true
        if ip and ROLES[name(obj(obj(ip, "ItemDeco"), "ItemData"))] then ip:Refresh() end
    end
    local r = ip and ROLES[name(obj(obj(ip, "ItemDeco"), "ItemData"))]
    if not r then return end
    each(obj(ip, "VBox_Body"), 0, function(w)
        if clsName(w) ~= "WBP_InfoPanelSection_Skill_C" then return false end
        if text(obj(w, "Text_Title")) == r.perk then setPicture(obj(obj(obj(w, "SkillIcon"), "Img_Icon"), "Image_Inventory"), r.picture, scr) end
        return true
    end)
end
local function isUp(scr)
    local v
    pcall(function() v = scr:GetVisibility() end)
    return v ~= nil and v ~= COLLAPSED and v ~= HIDDEN
end
local function screenLoop(p)
    if screen.path ~= p then return end
    local scr = find(p)
    if not scr then screen = {} guard("perks", hidePerks) return end
    local up = isUp(scr)
    if up then guard("roles screen", rolesPass, scr) else screen.dressed = nil guard("perks", hidePerks) end
    later(up and 100 or 200, function() screenLoop(p) end)
end
pcall(NotifyOnNewObject, "/Script/Starbreeze.SBZMenuStackScreenWidget", function(o)
    pcall(function()
        local c, p = clsName(o), pathOf(o)
        if not p or not p:find("^/Engine/Transient") then return end
        if c == "WBP_RoleCardScreen_C" then
            screen = { path = p }
            later(50, function() screenLoop(p) end)
        else
            if c == "WBP_SkillPerkScreen_C" then
                sale = { path = p }
                later(50, function() saleLoop(p) end)
            end
            later(300, function() guard("roles", applyRoles) guard("skill price", sellSkill) guard("skill texts", skillTexts) end)     -- any menu screen: before a role is used
        end
    end)
end)

-- ---------------------------------------------------------------- joker.dll

local dll = {}
do
    local check, err = package.loadlib(DLL, "joker_check")
    local convert = check and package.loadlib(DLL, "joker_convert")
    local calm = convert and package.loadlib(DLL, "joker_calm")
    if not calm then
        log("joker.dll didn't load (" .. tostring(err) .. "): no Jokers")
    else
        local ok, r = pcall(check, 0x4A4F4B45, 1.5)
        if ok and r == 1 then dll.convert, dll.calm = convert, calm log("joker.dll: the game's conversion was found")
        else log("joker.dll: the game's conversion wasn't found (" .. tostring(r) .. "), after a game update it has to be looked up again: no Jokers") end
    end
end

-- ---------------------------------------------------------------- in a heist

local heist = {}     -- pawn (path), world, role (asset name), jokers (paths), steps (loop count)
local prompt = {}    -- cont (the game's prompt box), row (our line in it), text, shown

local function listed(ps)
    local have, names, n = {}, {}, 0
    ps.Loadout.SkillArray:ForEach(function(_, e)
        local s = e:get()
        n = n + 1
        have[name(s)], names[n] = true, name(s)
    end)
    return have, n, names
end
-- Which of our roles this is. The game puts a role's skills in the list itself; what's missing is added.
local function role(pawn, ps)
    local have, n, names = listed(ps)
    if n < 1 then return end             -- the game hasn't filled the list yet
    local id = "-"
    pcall(function() id = name(find("/Script/Starbreeze.Default__SBZSkillManager"):GetSkillManager(pawn):GetEquippedSkillRole()) end)
    if not heist.role then
        log("in a heist, role " .. id .. ", skills: " .. table.concat(names, ", "))
        heist.role = id
    end
    heist.backOff = have[SHIELD]
    local r, added = ROLES[heist.role], {}
    for _, a in ipairs(r and r.free or {}) do
        local s = not have[a] and skillAt(a)
        if s then
            n = n + 1
            ps.Loadout.SkillArray[n], have[a] = s, true
            added[#added + 1] = s.DisplayName:ToString()
        elseif not have[a] and not warned[a .. "h"] then warned[a .. "h"] = true log("not loaded in this heist: " .. a) end
    end
    if have[SCARE] and not have[SCARE_MORE] and pawn:HasAuthority() and not warned.more then
        local s = load(skillPath[SCARE_MORE])
        if s then
            n = n + 1
            ps.Loadout.SkillArray[n] = s
            if not heist.more then
                heist.more = true
                s.IntArray:ForEach(function(_, e) log("Scare Tactics: " .. e:get().Name:ToString() .. " " .. tostring(e:get().Value)) end)
            end
        else warned.more = true log("Scare Tactics: " .. SCARE_MORE .. " wasn't loaded, 1 SWAT hostage") end
    end
    if #added > 0 then log("free skills added: " .. table.concat(added, ", ")) end
    if r and not heist.active then heist.active = true log(r.perk .. " is active") end
end
local function isJoker() return heist.role == JOKER_ROLE end

local function health(a)
    local h
    pcall(function() h = a.AttributeSet.Health if type(h) == "userdata" then h = h.CurrentValue end end)
    return type(h) == "number" and h or 0
end
local function alive(a) return valid(a) and obj(a, "Controller") ~= nil and health(a) > 0 end
local function jokers()
    local n = 0
    for p in pairs(heist.jokers) do
        if alive(find(p)) then n = n + 1 else heist.jokers[p] = nil end
    end
    return n
end

local function lookedAt(pawn)            -- whoever the game's own prompts are showing for
    local a
    pcall(function()
        local c = pawn.Interactor.Selected.FrontData.Component
        if valid(c) then a = c:GetOwner() end
    end)
    return valid(a) and a or nil
end
local SPECIALS = { "SHIELD", "TASER", "CLOAKER", "SNIPER", "DOZER", "NADER", "TOWER", "TECHIE", "ZAPPER", "MEDIC" }
local function ordinary(a)               -- SWAT, guards, cops: no specials, no civilians
    local c = clsName(a)
    if not (c:find(SWAT) or c:find("^CH_.*Guard") or c:find("^CH_.*Cop")) or obj(a, "SpecialType") then return false end
    for _, w in ipairs(SPECIALS) do if c:upper():find(w, 1, true) then return false end end
    return true
end
-- The one looked at, if he can be made a Joker. SWAT only (the user, Dec 18): guards give up again by themselves when the
-- heist enters a new phase, and neither they nor patrol cops have the game's outline and brain for it.
local function target(pawn)
    local ai = lookedAt(pawn)
    if not ai or not clsName(ai):find(SWAT) or not ordinary(ai) then return nil end
    if ai.bIsSurrendered ~= true or ai.HostageState & ~6 ~= 0 then return nil end       -- 2 = on the ground, 4 = tied; not in a trade or following
    if ai.bIsBeingHogTied == true or ai.Stance == SHIELD_VICTIM then return nil end
    if ai.ConvertedByPlayerNetID ~= 0 or not alive(ai) then return nil end
    local a, b = ai:K2_GetActorLocation(), pawn:K2_GetActorLocation()
    if (a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2 > RANGE ^ 2 then return nil end
    return ai
end

local function status(a, when, from)
    if not valid(a) then log("  " .. when .. ": gone") return end
    local c, w = obj(a, "Controller"), obj(a, "CurrentEquippable")
    local faction, brain = "-", "-"
    if c then
        pcall(function() faction = tostring(c.FactionId.FactionId) end)
        pcall(function() brain = name(c.UtilityComponent.CurrentUtilityData) end)
    end
    local at, moved = a:K2_GetActorLocation(), "-"
    if from then moved = string.format("%.0f cm", math.sqrt((at.X - from.X) ^ 2 + (at.Y - from.Y) ^ 2)) end
    log(string.format("  %s: health %.0f, faction %s, brain %s, surrendered %s, hostage %s, stance %s, owner %s, moved %s, height %.0f, outline %s", when, health(a), faction,
        brain, tostring(a.bIsSurrendered), tostring(a.HostageState), tostring(a.Stance), name(obj(a, "ConvertedByPlayerState")), moved,
        a.CapsuleComponent.CapsuleHalfHeight, name(obj(a, "AppliedConvertedOutline"))))
    log(string.format("    weapon %s, slot %s of %d (first %s, going for %s), equip state %s", w and name(w) or "none", tostring(a.CurrentEquippableIndex),
        #a.EquippableArray, tostring(a.InitialEquippableIndex), tostring(a.TargetEquippableIndex), tostring(a.EquipState)))
    return { X = at.X, Y = at.Y }
end

-- Up, untied and on our side: the dll's answer, 1 = done. The state is changed the way the game does it (it unties him
-- too); the dll does the rest and sets the new brain last.
local function turn(ai, ps)
    local was = ai.HostageState
    ai.HostageState = 0
    ai:OnRep_HostageState(was)
    ai.bIsInDownOnGroundPose = false
    ai:StopAnimMontage(nil)
    local r = dll.convert(ai:GetAddress(), ps:GetAddress(), DAMAGE_TAKEN, DAMAGE_DEALT)
    if r ~= 1 and ai.bIsSurrendered then ai.HostageState = was ai:OnRep_HostageState(0) end
    return r
end
local function point(pawn)
    local w = obj(pawn, "CurrentEquippable")
    local c = w and clsName(w) or ""
    local m = load(POINT[not w and "none" or (c:find("Pistol") or c:find("Revolver")) and "pistol" or c:find("_Dual_") and "dual" or "rifle"])
    if m then pawn.Mesh1P:GetAnimInstance():Montage_Play(m, 1.0, 0, 0, true) end
    local line = load(FOLLOW_LINE)
    if line then pawn.VoiceComponent:SaySystemComment(line, 3, true, false) end
end
local function convert()
    local pawn = find(heist.pawn)
    if not (isJoker() and dll.convert and pawn and pawn:HasAuthority()) then return end
    local ps, ai = obj(pawn, "PlayerState"), target(pawn)
    if not (ps and ai) then return end
    if jokers() >= MAX_JOKERS then log("already " .. MAX_JOKERS .. " Jokers") return end
    local p = pathOf(ai)
    log("converting " .. name(ai))
    local from = guard("status", status, ai, "before")
    local r = turn(ai, ps)
    if r ~= 1 then
        log("not converted: " .. tostring(r) .. (r == -5 and " (the game's surrender code isn't the one known)" or ""))
        return
    end
    heist.jokers[p] = { low = 0, high = 0 }
    pcall(function() ai:SetHumanShieldAllowed(false) end)     -- taken as one and let go, a Joker stayed stuck (0.13.3)
    guard("point", point, pawn)
    guard("status", status, ai, "after", from)
    for _, t in ipairs({ 1, 3, 6, 12, 25 }) do later(t * 1000, function() guard("status", function()
        status(find(p), t .. " s", from)
    end) end) end
end
-- Captives kneel: their body is 40 high (half of it) instead of 88. A Joker often kept that, and walked crouched. The engine
-- stands him up itself when he counts as crouched and doesn't want to be, but for AI it doesn't always look. Then he's lifted
-- and OnRep_IsCrouched does all of it: height, where the model sits in it (else he floats, test 7), and the events.
-- Over once he has stood for a second: later he may crouch as he likes.
local function standUp(a, j)
    local full, now = a:GetClass():GetCDO().CapsuleComponent.CapsuleHalfHeight, a.CapsuleComponent.CapsuleHalfHeight
    if now >= full - 1 and not a.bIsCrouched then
        j.high = j.high + 1
        if j.high == 4 then j.up = true log(name(a) .. " stands, " .. (j.byHand and "with help" or "by himself")) end
        return
    end
    j.high = 0
    if a.CharacterMovement.bWantsToCrouch then return end
    j.low = j.low + 1
    if j.low == 2 then a.bIsCrouched = true
    elseif j.low >= 4 and j.low % (j.low <= 40 and 4 or 40) == 0 then
        j.byHand = true
        local l = a:K2_GetActorLocation()
        if a:K2_TeleportTo({ X = l.X, Y = l.Y, Z = l.Z + math.max(0, full - now) }, a:K2_GetActorRotation()) then
            a.bIsCrouched = false
            a:OnRep_IsCrouched()
        end
    end
end
local function keep()                    -- every 0.3 s, the Jokers only
    for p, j in pairs(heist.jokers) do
        local a = find(p)
        if alive(a) and not a.bIsSurrendered then
            if a.Stance == PANIC then                       -- the game's second surrender tag came after the conversion
                local r = dll.calm(a:GetAddress())
                if not j.calmed then j.calmed = true log(name(a) .. " was still a captive to the game: " .. tostring(r)) end
            end
            if not j.up then standUp(a, j) end
        end
    end
end
-- The key is read here, on the game's thread, while the prompt shows. Not RegisterKeyBind: its callback runs on another
-- thread in this same Lua state, and when that meets a timed step the game crashes (Dec 17, seen in the crash dump).
local watching = false
local function watchKey(since, aim)      -- since: when C went down; false = it's up; true = this press is used up, or older than the prompt
    local pawn = prompt.shown and find(heist.pawn)
    local pc, row = pawn and obj(pawn, "Controller"), find(prompt.row)
    watching = pc and row and true or false
    if not watching then return end
    local part, now = 0, os.clock()
    if not pc:IsInputKeyDown({ KeyName = FName(KEY) }) or prompt.failed then since = false
    elseif since ~= true then
        local at = pathOf(lookedAt(pawn))
        if not since or at ~= aim then since, aim = now, at end           -- somebody else: from the start
        part = math.min(1, (now - since) / HOLD)
    end
    if part ~= prompt.part then prompt.part = part pcall(function() row:UpdateProgress(part) end) end
    if part == 1 then since = true guard("convert", convert) end
    later(16, function() watching = false guard("key", watchKey, since, aim) end)
end

-- "C  Make a Joker" under the game's own prompts: one more of its prompt rows, in its own box.
pcall(NotifyOnNewObject, "/Script/Starbreeze.SBZInteractionWidget", function(o)
    pcall(function()
        if clsName(o) ~= "WBP_UI_InteractionModeContainer_C" then return end
        local p = pathOf(o)
        if p and p:find("^/Engine/Transient") then prompt = { cont = p } end
    end)
end)
local function promptRow(pawn)
    local r = find(prompt.row)
    if r then return r end
    local c = find(prompt.cont)
    if not c then return nil end
    local pc = pawn.Controller
    r = find("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(pc, c.Widget_Front_InteractionMode0:GetClass(), pc)
    if not valid(r) then return nil end
    local slot = c.Widget_Front_InteractionMode1:GetParent():AddChildToVerticalBox(r)
    pcall(function() slot:SetPadding({ Left = 5, Top = 5, Right = 5, Bottom = 5 }) end)
    r:SetVisibility(COLLAPSED)
    prompt.row, prompt.text, prompt.shown = pathOf(r), nil, false
    return r
end
local function showPrompt(pawn, label, failed)
    if not label then
        local r = prompt.shown and find(prompt.row)
        if r then r:SetVisibility(COLLAPSED) end
        prompt.shown = false
        return
    end
    local r = promptRow(pawn)
    if not r then return end
    if prompt.text ~= label then
        prompt.text, prompt.failed, prompt.part = label, failed, nil
        r:SetNewInteractionModeData({ bIsInstant = false, bIsFailed = failed, bIsAllowed = not failed, bIsIllegal = false, Text = FText(label) }, false)
        r.Text_Interaction:SetText(FText(label))
        r.Widget_InteractionMode.KeyWidget:SetKey({ KeyName = FName(KEY) })
    end
    if not prompt.shown then prompt.shown = true r:SetVisibility(SELF_HIT_INVISIBLE) end
end

-- Smooth Operator. The game puts a marker where somebody dies while nobody has raised the alarm: only then are the
-- characters looked through, once, for a guard you just killed. A radio that was taken never starts by itself, and the
-- countdown that has already begun gives up if the body was killed while carried: both are the game's own flags.
local died, smoothUsed = false, nil      -- somebody died since the last look; the heist (its game state) it was used in
pcall(NotifyOnNewObject, "/Script/Starbreeze.SBZAIPointOfInterest", function() died = true end)
local function smooth(pawn)
    if not died or smoothUsed == heist.gs then return end
    local gs, pc = find(heist.gs), pathOf(obj(pawn, "Controller"))
    if not gs or not pc or (heist.looked or -10) > heist.steps - 5 then return end      -- at most every 0.75 s
    died, heist.looked = false, heist.steps
    if gs.CurrentHeistState > 1 then return end                                         -- the alarm is up: no more radios
    for _, a in pairs(FindAllOf("SBZAICharacter") or {}) do
        if valid(a) and a.bIsAlive == false and obj(a, "PagerData") and a.bIsPagerSnatched == false and a.PagerTriggeredCount == 0
            and pathOf(obj(a, "KillInstigatorController")) == pc then
            local p = pathOf(a)
            a.bIsPagerSnatched, a.bIsCarriedKillInteraction = true, true
            smoothUsed = heist.gs
            log("Smooth Operator: no radio call from " .. name(a))
            later(10000, function()
                local g = find(p)
                if g then
                    g.bIsCarriedKillInteraction = false
                    log("Smooth Operator: after 10 s radio on " .. tostring(g.bIsPagerEnabled) .. ", calls " .. tostring(g.PagerTriggeredCount))
                end
            end)
            return
        end
    end
end

-- Human Shield: while you hold one, SWAT and guards who are fighting, in front of you and too close get the game's own move
-- order to a spot further off, on their side of you. Behind you they act as usual; specials don't care.
local function backsOff(a)
    return ordinary(a) and a.Stance == COMBAT and a.bIsSurrendered ~= true and a.HostageState == 0 and a.ConvertedByPlayerNetID == 0 and alive(a)
end
local function moveTo(a, spot)
    local c, tree = a.Controller, find("/Game/Gameplay/AI/Behavior/BT_MoveAndAttack.BT_MoveAndAttack")
    local o = tree and StaticConstructObject(find("/Script/Starbreeze.SBZAIOrder_MoveTo"), c)
    if not valid(o) then return false end
    o.Behavior = tree
    o.DefaultUtilityScore, o.DefaultSelectionScore, o.Category = 1.0, 1.0, 3
    o:SetMoveToLocation(spot)
    return c:PushOrder(o, 3) == true              -- 3 = Forced
end
local function backOff(pawn)
    local st = pawn.HumanShieldInstigatorState
    if st < 2 or st > 4 then                      -- 2-4: grabbing, holding, choking
        if heist.backed then log("human shield let go, " .. heist.backed.n .. " orders to back off") heist.backed = nil end
        return
    end
    if not heist.backed then heist.backed = { n = 0 } log("human shield: SWAT and guards in front of you back off") end
    local me, to, done, out = pawn:K2_GetActorLocation(), pawn:GetActorForwardVector(), heist.backed, {}
    find("/Script/Engine.Default__GameplayStatics"):GetAllActorsOfClass(pawn, find("/Script/Starbreeze.SBZAICharacter"), out)
    for _, e in ipairs(out) do
        local a = e:get()
        local l = a:K2_GetActorLocation()
        local x, y = l.X - me.X, l.Y - me.Y
        local d = math.sqrt(x * x + y * y)
        if d > 1 and d < KEEP_AWAY and math.abs(l.Z - me.Z) < 300 and (x * to.X + y * to.Y) / d >= IN_FRONT then
            local p = pathOf(a)
            if heist.steps - (done[p] or -99) >= 13 and not heist.jokers[p] and backsOff(a) then      -- each one every 2 s
                local ok = moveTo(a, { X = me.X + x / d * BACK_TO, Y = me.Y + y / d * BACK_TO, Z = l.Z })
                done[p], done.n = heist.steps, done.n + 1
                if done.n <= 6 then log(string.format("  %s at %.1f m: %s", name(a), d / 100, ok and "backs off" or "the order wasn't taken")) end
            end
        end
    end
end

-- Reading only: the crew's radio count when it changes, and the radio of the guard being looked at.
local function radios(pawn)
    if heist.gs == nil then
        local gs = FindFirstOf("PD3HeistGameState")
        heist.gs = valid(gs) and pathOf(gs) or false
    end
    local gs = heist.gs and find(heist.gs)
    if gs then
        local line = "radios answered " .. tostring(gs.AnswerPagerCount)
        pcall(function() line = line .. " of " .. tostring(gs.PagerHeistDataArray.MaxAnswerCount) end)
        if line ~= heist.radios then heist.radios = line log(line) end
    end
    local a = lookedAt(pawn)
    if not a or not clsName(a):find("^CH_") or not obj(a, "PagerData") then return end
    local line = string.format("%s: radio on %s, was on %s, taken %s, calls %s, health %.0f", name(a), tostring(a.bIsPagerEnabled), tostring(a.bIsPagerEnabledOnce),
        tostring(a.bIsPagerSnatched), tostring(a.PagerTriggeredCount), health(a))
    if line ~= heist.guard then heist.guard = line log(line) end
end

local function heistPass(pawn)
    local ps = obj(pawn, "PlayerState")
    if not ps then return end
    if heist.steps % 20 == 1 then guard("role", role, pawn, ps) end          -- every 3 s: the game can send the loadout again
    if heist.steps % 4 == 1 then guard("radios", radios, pawn) end
    if heist.role == SMOOTH_ROLE and heist.gs and pawn:HasAuthority() then guard("smooth operator", smooth, pawn) end
    if heist.backOff and heist.steps % 4 == 2 and pawn:HasAuthority() then guard("back off", backOff, pawn) end
    if not (isJoker() and dll.convert and pawn:HasAuthority()) then return end
    if heist.steps % 2 == 0 then guard("jokers", keep) end
    if not target(pawn) then showPrompt(pawn, nil)
    elseif jokers() >= MAX_JOKERS then showPrompt(pawn, "You have " .. MAX_JOKERS .. " Jokers", true)
    else showPrompt(pawn, "Make a Joker", false) end
    if prompt.shown and not watching then watchKey(true) end                 -- true: a key already held doesn't count
end
local function heistLoop(p)
    if heist.pawn ~= p then return end
    local pawn = find(p)
    if not pawn then heist = {} return end
    heist.steps = heist.steps + 1
    guard("heist", heistPass, pawn)
    later(150, function() heistLoop(p) end)
end

-- Player characters are noted as they spawn (the heist's start, back from custody); the one this PC controls is used.
pcall(NotifyOnNewObject, "/Script/Starbreeze.SBZPlayerCharacter", function(o)
    local p = pathOf(o)
    if not p or not p:find(":PersistentLevel.", 1, true) then return end
    local function try(left)
        local pawn = find(p)
        if not pawn then return end
        local mine = false
        pcall(function() mine = pawn:IsLocallyControlled() and valid(pawn.Controller) and valid(pawn.PlayerState) end)
        if mine then
            local world = p:match("^(.-):PersistentLevel")
            heist = { pawn = p, steps = 0, world = world, jokers = heist.world == world and heist.jokers or {} }
            heistLoop(p)
        elseif left > 0 then later(1000, function() try(left - 1) end) end
    end
    later(2000, function() try(90) end)
end)

log(VERSION .. " loaded")
