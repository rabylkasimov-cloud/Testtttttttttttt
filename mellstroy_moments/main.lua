local mod = RegisterMod("Mellstroy Moments", 1)
local json = require("json")
local game = Game()
local sfx = SFXManager()

---------------------------------------------------------------
-- Настройки (можно менять)
---------------------------------------------------------------
local SIZE = 48         -- сторона квадрата в игровых пикселях (Айзек примерно 32x40)
local FLY_SCALE = 1.25  -- летающие персонажи шире из-за крыльев
local VOLUME = 1.0      -- громкость клипов (умножается на громкость звуков игры)

---------------------------------------------------------------
-- Клипы
---------------------------------------------------------------
local FPS = 15
local FRAME_PX = 96
local FOOT_OFFSET = 6

local function newClip(file, soundName, seconds, frames)
	local sprite = Sprite()
	sprite:Load("gfx/mellstroy/" .. file .. ".anm2", true)
	return {
		name = file,
		sprite = sprite,
		sound = Isaac.GetSoundIdByName(soundName),
		ms = seconds * 1000,
		frames = frames,
	}
end

local OMG = newClip("omg", "MellMoments OMG", 1.60, 24)
local BAM = newClip("bam", "MellMoments BAM", 8.36, 125)
local BRAVO = newClip("bravo", "MellMoments BRAVO", 5.70, 85)
local AM = newClip("am", "MellMoments AM", 0.45, 6)

-- playing = { clip, start, player }; player == nil: на всех игроках
local playing = nil
local queued = nil

local function stop()
	if playing then
		if playing.clip.sound > 0 then sfx:Stop(playing.clip.sound) end
		playing = nil
	end
end

local function start(clip, playerIndex)
	stop()
	playing = { clip = clip, start = Isaac.GetTime(), player = playerIndex }
	if clip.sound > 0 then sfx:Play(clip.sound, VOLUME, 0, false, 1) end
end

-- Кто кого перебивает:
--   БЭМ перебивает всё; ОМГ и БРАВО ждут друг друга;
--   АМ перебивает БЭМ и прошлый АМ, но не портит ОМГ и БРАВО.
local function request(clip, playerIndex)
	local now = playing and playing.clip
	if clip == BAM then
		queued = nil
	elseif now == OMG or now == BRAVO then
		if clip ~= AM and clip ~= now then queued = clip end
		return
	end
	start(clip, playerIndex)
end

mod:AddCallback(ModCallbacks.MC_POST_RENDER, function()
	if playing and Isaac.GetTime() - playing.start >= playing.clip.ms then
		stop()
		if queued then
			local clip = queued
			queued = nil
			start(clip)
		end
	end
end)

local function playerIndexOf(player)
	local hash = GetPtrHash(player)
	for i = 0, game:GetNumPlayers() - 1 do
		if GetPtrHash(Isaac.GetPlayer(i)) == hash then return i end
	end
	return nil
end

-- Рисуем поверх персонажа. Костюмы и спрайты игрока не трогаем,
-- поэтому моды на внешность не конфликтуют.
local RENDER_WATER_REFLECT = 5
mod:AddCallback(ModCallbacks.MC_POST_PLAYER_RENDER, function(_, player, offset)
	if not playing then return end
	if game:GetRoom():GetRenderMode() == RENDER_WATER_REFLECT then return end
	if playing.player and playerIndexOf(player) ~= playing.player then return end

	local clip = playing.clip
	local frame = math.floor((Isaac.GetTime() - playing.start) * FPS / 1000)
	frame = math.max(0, math.min(frame, clip.frames - 1))

	local size = math.max(1, math.abs(player.SpriteScale.X), math.abs(player.SpriteScale.Y))
	if player.CanFly then size = size * FLY_SCALE end
	local k = SIZE / FRAME_PX * size

	local pos = Isaac.WorldToRenderPosition(player.Position + player.PositionOffset) + offset
	clip.sprite.Scale = Vector(k, k)
	clip.sprite:SetFrame("Play", frame)
	clip.sprite:Render(pos + Vector(0, FOOT_OFFSET * size), Vector(0, 0), Vector(0, 0))
end)

---------------------------------------------------------------
-- ОУ МАЙ ГАД: предмет 4 качества, замеченный впервые за забег
---------------------------------------------------------------
local seen = {}

local questionMark = Sprite()
questionMark:Load("gfx/005.100_collectible.anm2", true)
questionMark:ReplaceSpritesheet(1, "gfx/items/collectibles/questionmark.png")
questionMark:LoadGraphics()

-- Предмет под знаком вопроса не выдаём (способ проверки как в POG for Good Items)
local function isHidden(pickup)
	if game:GetLevel():GetCurses() & LevelCurse.CURSE_OF_BLIND ~= 0 then return true end
	local sprite = pickup:GetSprite()
	local anim = sprite:GetAnimation()
	if anim ~= "Idle" and anim ~= "ShopIdle" then return false end
	questionMark:SetFrame(anim, sprite:GetFrame())
	local zero = Vector(0, 0)
	for x = -3, 3, 3 do
		for y = -70, 0, 2 do
			local p = Vector(x, y)
			local a = questionMark:GetTexel(p, zero, 1, 1)
			local b = sprite:GetTexel(p, zero, 1, 1)
			if a.Red ~= b.Red or a.Green ~= b.Green or a.Blue ~= b.Blue then return false end
		end
	end
	return true
end

local function scanItems()
	local config = Isaac.GetItemConfig()
	local found = false
	for _, pickup in ipairs(Isaac.FindByType(EntityType.ENTITY_PICKUP, PickupVariant.PICKUP_COLLECTIBLE)) do
		local id = pickup.SubType
		if id ~= 0 and not seen[id] then
			local item = config:GetCollectible(id)
			if item and (item.Quality or 0) >= 4 and not isHidden(pickup) then
				seen[id] = true
				found = true
			end
		end
	end
	if found then request(OMG) end
end

---------------------------------------------------------------
-- БЭМ БЭМ БЭМ: подобран любой предмет
---------------------------------------------------------------
local held = {}

local function checkPickups()
	for i = 0, game:GetNumPlayers() - 1 do
		local item = Isaac.GetPlayer(i).QueuedItem.Item
		local id = nil
		if item and item.Type ~= ItemType.ITEM_TRINKET and item.Type ~= ItemType.ITEM_NULL then id = item.ID end
		if id and held[i] ~= id then
			seen[id] = true
			request(BAM, i)
		end
		held[i] = id
	end
end

---------------------------------------------------------------
-- БРАВО: зачищена комната босса. Призванные боссы сами по себе
-- комнату не зачищают, поэтому не считаются.
---------------------------------------------------------------
local bossFight = false
local lastBravo = -9999

local function bravo()
	local now = game:GetFrameCount()
	if now >= lastBravo and now - lastBravo < 300 then return end
	lastBravo = now
	request(BRAVO)
end

local function checkBoss()
	local room = game:GetRoom()
	if room:GetType() ~= RoomType.ROOM_BOSS then return end
	local clear = room:IsClear()
	if bossFight and clear then bravo() end
	bossFight = not clear
end

---------------------------------------------------------------
-- АМ: персонаж съел врага (Power Pill / Gamekid)
---------------------------------------------------------------
local POWER_PILL_FRAMES = 200
local HORSE_PILL = 2048
local powerUntil = {}
local lastHit = {}

local function isEating(i)
	local player = Isaac.GetPlayer(i)
	return (powerUntil[i] or -1) >= game:GetFrameCount()
		or player:GetEffects():HasCollectibleEffect(CollectibleType.COLLECTIBLE_GAMEKID)
end

mod:AddCallback(ModCallbacks.MC_USE_PILL, function(_, _, player, _, pillColor)
	player = player or Isaac.GetPlayer(0)
	local i = playerIndexOf(player)
	if not i then return end
	local frames = POWER_PILL_FRAMES
	if pillColor and pillColor & HORSE_PILL ~= 0 then frames = frames * 2 end
	powerUntil[i] = game:GetFrameCount() + frames
end, PillEffect.PILLEFFECT_POWER)

local NOT_EATEN = DamageFlag.DAMAGE_LASER | DamageFlag.DAMAGE_EXPLOSION
	| DamageFlag.DAMAGE_FIRE | DamageFlag.DAMAGE_POISON_BURN

local function anyoneEating()
	for i = 0, game:GetNumPlayers() - 1 do
		if isEating(i) then return true end
	end
	return false
end

-- Запоминаем, чем враг был ранен последним: телом игрока или, например, слезой
mod:AddCallback(ModCallbacks.MC_ENTITY_TAKE_DMG, function(_, entity, _, flags, source)
	if entity.Type == EntityType.ENTITY_PLAYER or not anyoneEating() then return end
	local sourceType = source and source.Type or 0
	lastHit[GetPtrHash(entity)] = {
		frame = game:GetFrameCount(),
		body = flags & NOT_EATEN == 0 and (sourceType == 0 or sourceType == EntityType.ENTITY_PLAYER),
	}
end)

mod:AddCallback(ModCallbacks.MC_POST_ENTITY_KILL, function(_, entity)
	local npc = entity:ToNPC()
	if not npc or npc.Type == EntityType.ENTITY_FIREPLACE then return end

	-- После Мега Сатаны игра может закончиться раньше, чем комната станет зачищенной
	if npc.Type == EntityType.ENTITY_MEGA_SATAN_2 and npc.Variant == 0
		and game:GetRoom():GetType() == RoomType.ROOM_BOSS then
		bravo()
		return
	end

	if not npc:IsEnemy() or npc:HasEntityFlags(EntityFlag.FLAG_FRIENDLY) then return end
	local hash = GetPtrHash(entity)
	local hit = lastHit[hash]
	lastHit[hash] = nil
	if not hit or not hit.body or game:GetFrameCount() - hit.frame > 1 then return end

	for i = 0, game:GetNumPlayers() - 1 do
		if isEating(i) then
			local player = Isaac.GetPlayer(i)
			if player.Position:Distance(npc.Position) <= player.Size + npc.Size + 25 then
				request(AM, i)
				return
			end
		end
	end
end)

---------------------------------------------------------------
-- Общие события
---------------------------------------------------------------
mod:AddCallback(ModCallbacks.MC_POST_UPDATE, function()
	checkPickups()
	checkBoss()
	if game:GetFrameCount() % 5 == 0 then scanItems() end
end)

-- Текущий клип здесь не останавливаем: БЭМ должен играть и в следующей комнате
mod:AddCallback(ModCallbacks.MC_POST_NEW_ROOM, function()
	queued = nil
	lastHit = {}
	local room = game:GetRoom()
	bossFight = room:GetType() == RoomType.ROOM_BOSS and not room:IsClear()
end)

mod:AddCallback(ModCallbacks.MC_POST_GAME_STARTED, function(_, isContinued)
	stop()
	queued = nil
	seen, held, powerUntil, lastHit = {}, {}, {}, {}
	lastBravo = -9999
	if isContinued and mod:HasData() then
		local ok, data = pcall(json.decode, mod:LoadData())
		if ok and type(data) == "table" and type(data.seen) == "table" then
			for _, id in ipairs(data.seen) do seen[id] = true end
		end
	end
end)

mod:AddCallback(ModCallbacks.MC_PRE_GAME_EXIT, function(_, shouldSave)
	stop()
	queued = nil
	if shouldSave then
		local list = {}
		for id in pairs(seen) do list[#list + 1] = id end
		mod:SaveData(json.encode({ seen = list }))
	end
end)
