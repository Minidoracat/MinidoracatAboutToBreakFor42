-- 殭屍打不打得壞牆：自己蓋的磚、石、金屬牆打不壞；地圖上房子原本的牆，木造的打得壞。伺服器做，單人就是自己做。
-- 繞著殭屍巡，不繞著玩家巡：只有殭屍腳邊的牆才有事，樓上樓下、多遠都管得到。
require "MinidoracatAboutToBreak/Core"
local M = MinidoracatAboutToBreak

local function spot(x, y, z) return (x * 100000 + y) * 64 + z end -- 一格一個數字

-- 換成和自己蓋的牆同一種東西（血量用預設的 500，和地圖上的門一樣），之後殭屍會自己來敲，血量、同步、裂開、破洞都走現成的
local function swap(w, sq, north)
    local t = IsoThumpable.new(getCell(), sq, w:getSprite():getName(), north)
    t:getModData().AboutToBreak = true
    local dirt, over, tint = w:getAttachedAnimSprite(), w:getOverlaySprite(), w:getCustomColor()
    if dirt then -- 髒污、藤蔓、塗鴉。整串搬過去，舊牆不能留著，它被回收時會清空
        t:setAttachedAnimSprite(dirt)
        w:setAttachedAnimSprite(nil)
    end
    if over then -- 壁紙、油漆畫的記號，記號有顏色
        local c = w:getOverlaySpriteColor()
        if c then t:setOverlaySprite(over:getName(), c:getR(), c:getG(), c:getB(), c:getA(), false) else t:setOverlaySprite(over:getName(), false) end
    end
    if tint then t:setCustomColor(tint) end
    sq:AddSpecialObject(t, w:getObjectIndex())
    sq:RemoveTileObject(w, false)
    if M.watch then M.watch(t) end -- 沒有事件會通知畫裂痕的那邊
    return t
end

-- 每台電腦自己認出那面舊牆、自己換。不用原版的「加一個、拆第幾個」兩個封包：拆是照序號拆的，那台的東西多一件少一件就會拆錯。
-- 新牆就放在舊牆的位置，不照伺服器說的序號放：這格別的東西的增減可能還在路上，先到後到都要對得上。重複聽到沒關係
if isClient() then
    local missed, count = {}, 0 -- 說要換的時候，那塊地還沒載好的格子
    Events.LoadGridsquare.Add(function(sq) -- 載進來的可能是換之前的樣子，再問一次
        if count == 0 then return end
        local x, y, z = sq:getX(), sq:getY(), sq:getZ()
        if not missed[spot(x, y, z)] then return end
        for i = 0, getNumActivePlayers() - 1 do
            local p = getSpecificPlayer(i)
            if p and M.near(p, x, y) then -- 分割畫面時由站得夠近的那位問，伺服器會看距離
                missed[spot(x, y, z)], count = nil, count - 1
                sendClientCommand(p, M.MODULE, "wall", { x = x, y = y, z = z })
                return
            end
        end
    end)
    Events.OnServerCommand.Add(function(module, command, a)
        if module ~= M.MODULE or command ~= "wall" then return end
        local sq = getCell():getGridSquare(a.x, a.y, a.z)
        if not sq then
            local k = spot(a.x, a.y, a.z)
            if not missed[k] then missed[k], count = true, count + 1 end
            return
        end
        local objs = sq:getObjects()
        for i = 0, objs:size() - 1 do
            local o = objs:get(i)
            if instanceof(o, "IsoThumpable") and o:getNorth() == a.n and o:getModData().AboutToBreak then -- 已經換過。只往低改：這封可能比剛才那一下的血量封包還早送出
                if a.h < o:getHealth() then o:setHealth(a.h) end
                return
            end
            local spr = o:getSprite()
            if o:getObjectName() == "IsoObject" and spr and spr:getName() == a.s and spr:getProperties():has(a.n and IsoFlagType.WallN or IsoFlagType.WallW) then
                swap(o, sq, a.n):setHealth(a.h)
                return
            end
        end
    end)
    return
end

local CYCLE = 2 -- 多久看完一輪殭屍（遊戲裡的秒數，快轉、睡覺時跟著變快）。24 隻圍攻，一輪掉不到 20 滴血；磚牆最少 640 滴、掉到八成才會裂
local STUCK = 4 -- 到上一輪為止，連續幾輪沒移動才算卡住（約 10 秒）。撞到牆後會重新找門窗，太早算的話，還沒找就先敲牆了
local CROWD = 3 -- 幾隻卡在一起才算過不來
local LOOK = 10 -- 主動挑牆時，往玩家的方向看幾道格線

local function fence(p) return p:has(IsoFlagType.HoppableN) or p:has(IsoFlagType.HoppableW) or p:has(IsoFlagType.TallHoppableN) or p:has(IsoFlagType.TallHoppableW) end

-- ---------------------------------------------------------------- 自己蓋的磚、石、金屬牆
-- 認牆的名稱（BrickWallLvl1、StoneWall、MetalWindowFrameLvl2…），磚牆抹灰上漆後圖塊就看不出是磚了。別的 MOD 的牆名稱不一定，改看圖塊的材質
local function hard(o)
    local p = o:getProperties()
    if not p or o:isDoor() or fence(p) then return false end
    local e = o:getEntityScript()
    local name = e and e:getName() or ""
    if string.find(name, "WallFrame") then return false end -- 還沒釘板子的空骨架
    if (string.find(name, "^Brick") or string.find(name, "^Stone") or string.find(name, "^Metal")) and (string.find(name, "Wall") or string.find(name, "WindowFrame")) then return true end
    if not (p:has(IsoFlagType.WallN) or p:has(IsoFlagType.WallW)) then return false end
    local m = p:has("MaterialType") and p:get("MaterialType") or ""
    return string.find(m, "^Brick") ~= nil or string.find(m, "^Stone") ~= nil or string.find(m, "^Metal") ~= nil or string.find(m, "^Concrete") ~= nil or string.find(m, "^Cinder") ~= nil
end

local function option(name) return getSandboxOptions():getOptionByName(name):getValue() end
local function thumps() return option("ZombieLore.ThumpOnConstruction") end -- 原版設成殭屍不敲自己蓋的東西：血不會掉，換過的牆也不會有人敲

-- 殭屍在做什麼。伺服器上的殭屍多半歸玩家的電腦管，那時只收得到狀態、目標、位置
local function state(z) return string.lower(isServer() and z:getRealState() or z:getCurrentActionContextStateName()) end

-- 補滿血而不是改牆的屬性：不留東西在存檔裡，關掉選項、移除 MOD 就回到原版。part＝剩幾成以下才補
local function heal(sq, part)
    local objs = sq:getSpecialObjects()
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if instanceof(o, "IsoThumpable") and o:getHealth() < o:getMaxHealth() * part and hard(o) and option("MinidoracatAboutToBreak.HardWalls") and thumps() then o:setHealth(o:getMaxHealth()) end
    end
end
Events.LoadGridsquare.Add(function(sq) heal(sq, 0.1) end) -- 舊存檔裡快倒的，旁邊可能已經有殭屍在敲，等不到輪到牠

-- 掉超過一成才補：每補一次，伺服器要通知所有人一次。這格的牆在北邊和西邊，南邊、東邊的牆記在隔壁格
local function mend(cell, zed)
    local x, y, z = math.floor(zed:getX()), math.floor(zed:getY()), math.floor(zed:getZ())
    for n = 0, 2 do
        local sq = cell:getGridSquare(n == 2 and x + 1 or x, n == 1 and y + 1 or y, z)
        if sq then heal(sq, 0.9) end
    end
    -- 斜著敲的那面在對角那格。伺服器上沒有目標，但敲牆的殭屍就登記在牆那一格（NetworkZombieAI.java:99、NetworkZombiePacker.java:226-233）
    local t = zed:getThumpTarget()
    local sq = t and t:getSquare() or isServer() and state(zed) == "thump" and zed:getCurrentSquare()
    if sq then heal(sq, 0.9) end
end

-- ---------------------------------------------------------------- 地圖上的牆
local SOFT, TIMBER = { Plaster = true, Wood = true, Wood_Solid = true }, { Wood = true, Wood_Solid = true }
local function indoors(sq)
    local r = sq and sq:getRoomDef()
    return r ~= nil and not r:isEmptyOutside()
end

-- 換得了的牆：木頭或石膏、一面牆高、沒開門窗、有裂痕圖。別的 MOD 在上面記了東西的不換，換了那些資料就沒了
local function loose(o, spr, p, north)
    local m, name = p:has("MaterialType") and p:get("MaterialType") or p:has("IsPaintable") and "Plaster", spr:getName() or "" -- 上過漆、貼過壁紙的沒標材質
    return SOFT[m] and name ~= "" and o:getObjectName() == "IsoObject" and not o:hasModData() and o:getContainerCount() == 0
        and p:has(north and IsoFlagType.WallN or IsoFlagType.WallW) and not p:has(north and IsoFlagType.WallW or IsoFlagType.WallN) and not p:has(IsoFlagType.WallNW)
        and not p:has(north and IsoFlagType.DoorWallN or IsoFlagType.DoorWallW) and not p:has(north and IsoFlagType.WindowN or IsoFlagType.WindowW) and not fence(p)
        and not string.find(name, "^fixtures_") and not string.find(name, "_roofs_") -- 廁所隔板、屋頂側牆：沒有裂痕圖，換了會毫無預警就倒
end

-- 這一邊的牆：回傳可以換的牆，或「這裡有東西擋著、但不歸我們管」（門窗、自己蓋的、轉角、硬的牆、柵欄；同一邊疊了兩面的也算）
local function edge(sq, north)
    local objs, found, blocked = sq:getObjects(), nil, false
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        local spr = o:getSprite()
        local p = spr and spr:getProperties()
        if p and (p:has(IsoFlagType.WallNW) or p:has(north and IsoFlagType.WallN or IsoFlagType.WallW) or p:has(north and IsoFlagType.collideN or IsoFlagType.collideW)
            or p:has(north and IsoFlagType.DoorWallN or IsoFlagType.DoorWallW) or p:has(north and IsoFlagType.WindowN or IsoFlagType.WindowW)) then
            blocked = blocked or found ~= nil or not loose(o, spr, p, north)
            found = o
        end
    end
    return not blocked and found or nil, blocked
end

-- 整棟的外牆都是木頭才算木造。一面牆只有一張圖，南邊、東邊的外牆畫的是屋外那面，北邊、西邊畫的是屋裡那面，所以只看南邊和東邊：
-- 北邊、西邊標成水泥、磁磚的有 1279 棟，是車庫和浴室的內牆。只看地圖原本的（和換過的），玩家補蓋的不算
local timbers = {} -- 每輪重算，牆被拆掉、房子整棟重載都不會記著舊答案
local function timber(def)
    if timbers[def] == nil and def:isFullyStreamedIn() then
        local cell, rooms, wood = getCell(), def:getRooms(), nil
        local function look(x, y, z, north)
            local sq = cell:getGridSquare(x, y, z)
            if not sq or indoors(sq) then return end
            local objs = sq:getObjects()
            for i = 0, objs:size() - 1 do
                local o = objs:get(i)
                local spr = o:getSprite()
                local p = spr and (o:getObjectName() == "IsoObject" or instanceof(o, "IsoThumpable") and o:getModData().AboutToBreak) and spr:getProperties()
                if p and p:has("MaterialType") and not fence(p) and (p:has(IsoFlagType.WallNW) or p:has(north and IsoFlagType.WallN or IsoFlagType.WallW)) then
                    if not TIMBER[p:get("MaterialType")] then wood = false elseif wood == nil then wood = true end
                end
            end
        end
        for i = 0, rooms:size() - 1 do
            if wood == false then break end
            local r = rooms:get(i)
            local z = r:getZ()
            local rects = z >= 0 and not r:isEmptyOutside() and r:getRects()
            for k = 0, (rects and rects:size() or 0) - 1 do
                local q = rects:get(k)
                for x = q:getX(), q:getX2() - 1 do look(x, q:getY2(), z, true) end
                for y = q:getY(), q:getY2() - 1 do look(q:getX2(), y, z, false) end
            end
        end
        timbers[def] = wood == true
    end
    return timbers[def]
end

-- 殭屍到那個地方的直線上，第一道擋路的是不是換得了的牆。只看前面 reach 道格線
local function ahead(cell, z, tx, ty, reach)
    local x, y, lv = z:getX(), z:getY(), math.floor(z:getZ())
    local dx, dy = tx - x, ty - y
    local cx, cy = math.floor(x), math.floor(y)
    local ax, ay = math.abs(dx), math.abs(dy)
    local nx = ax > 0 and (dx > 0 and cx + 1 - x or x - cx) / ax or 2 -- 走到全程的幾成會跨過下一道；大於 1 就是已經到那一格
    local ny = ay > 0 and (dy > 0 and cy + 1 - y or y - cy) / ay or 2
    for _ = 1, reach do
        if nx > 1 and ny > 1 then return nil end
        local north, ex, ey = ny < nx, cx, cy
        if north then
            cy, ny = dy > 0 and cy + 1 or cy - 1, ny + 1 / ay
            if dy > 0 then ey = cy end
        else
            cx, nx = dx > 0 and cx + 1 or cx - 1, nx + 1 / ax
            if dx > 0 then ex = cx end
        end
        local sq = cell:getGridSquare(ex, ey, lv)
        if not sq then return nil end
        local w, blocked = edge(sq, north)
        if w or blocked then return w, sq, north end
    end
    return nil
end

-- 牆倒了，掛在兩面的燈、開關、畫也要一起拿掉，不然會浮在半空。大槌拆的原版自己會清（ISDestroyStuffAction.lua:154-204）
local function strip(sq, flag)
    local objs = sq and sq:getObjects()
    for i = (objs and objs:size() or 0) - 1, 0, -1 do
        local o = objs:get(i)
        if o:hasProperty(flag) then
            o:dumpContentsInSquare()
            sq:transmitRemoveItemFromSquare(o)
        end
    end
end
Events.OnDestroyIsoThumpable.Add(function(o)
    if not o:getModData().AboutToBreak then return end
    local sq, north = o:getSquare(), o:getNorth()
    strip(sq, north and IsoFlagType.attachedN or IsoFlagType.attachedW)
    strip(sq:getAdjacentSquare(north and IsoDirections.N or IsoDirections.W), north and IsoFlagType.attachedS or IsoFlagType.attachedE)
end)

-- ---------------------------------------------------------------- 輪流看殭屍
local was, seen = {}, {} -- 上一輪、這一輪：殭屍 -> 站在哪裡、連續幾輪沒移動、連續幾輪在發呆
local packs, packing = {}, {} -- 上一輪、這一輪：哪一格 -> 卡在那裡的。不能問格子上有誰：伺服器把殭屍登記在牠要去的那格（NetworkZombiePacker.java:226-233）
local crew, hiding = nil, {} -- 所有玩家；躲在屋裡的 -> 哪一棟

local ASTIR = { pathfind = true, walktoward = true, lunge = true, turnalerted = true } -- 要去某個地方；發呆、吃東西、倒地的不算

-- 算到現在：連續幾輪沒移動、連續幾輪在發呆、是不是正在敲。敲到東西就重算；在旁邊發呆的，過一會也不算卡住。卡在牆邊的也會偶爾愣一下，所以不能一發呆就歸零
local function stuck(z)
    local p, s = was[z], state(z)
    local hit, idle = z:getThumpTarget() ~= nil or s == "thump", ASTIR[s] and 0 or p and p[4] + 1 or 1
    return p and not hit and idle < STUCK and math.abs(p[1] - z:getX()) <= 0.5 and math.abs(p[2] - z:getY()) <= 0.5 and p[3] + 1 or 0, idle, hit
end

local function far(p, x, y)
    local dx, dy = p:getX() - x, p:getY() - y
    return dx * dx + dy * dy
end

-- 牠想進屋找誰。躲好十幾秒後殭屍就忘了目標、改朝聲音走（IsoZombie.java:3395），而追聲音這件事不會告訴伺服器，所以沒有目標就算 20 格內最近的。
-- 不管樓層：人躲在二樓，牠們要進屋還是得過一樓的牆
local function prey(z, x, y)
    local t, near = z:getTarget(), 400
    if t then return t end
    for p in pairs(hiding) do
        local d = far(p, x, y)
        if d < near then t, near = p, d end
    end
    return t
end

-- 身邊（同一層、前後左右一格、牆的同一邊）卡住又沒東西敲的殭屍夠不夠多
local function crowded(cell, z)
    local x, y, lv, n = math.floor(z:getX()), math.floor(z:getY()), math.floor(z:getZ()), 0
    local here = cell:getGridSquare(x, y, lv):getRoomDef()
    for dx = -1, 1 do
        for dy = -1, 1 do
            for _, o in ipairs(packs[spot(x + dx, y + dy, lv)] or {}) do -- 那是上一輪的格子，再看一次現在站哪
                local ox, oy = math.floor(o:getX()), math.floor(o:getY())
                local sq = math.abs(ox - x) <= 1 and math.abs(oy - y) <= 1 and math.floor(o:getZ()) == lv and cell:getGridSquare(ox, oy, lv)
                if sq and sq:getRoomDef() == here and not o:isDead() and stuck(o) > STUCK then
                    n = n + 1
                    if n == CROWD then return true end
                end
            end
        end
    end
    return false
end

-- 有人正在旁邊做事（上漆、貼壁紙、拆牆），屋裡屋外都算：這時換牆，他做完會改到已經不在的那一面，材料就白費了
local function busy(sq)
    for i = 0, crew:size() - 1 do
        local p = crew:get(i)
        if far(p, sq:getX() + 0.5, sq:getY() + 0.5) < 6 and p:hasTimedActions() then return true end
    end
    return false
end

-- 這次開機換過的牆。換的當下告訴附近的人；剛進場的、那塊地晚載好的，手上可能是換之前的樣子，他們問了再說一次
local done = {}
local function tell(p, e)
    if M.near(p, e.x, e.y) then sendServerCommand(p, M.MODULE, "wall", { x = e.x, y = e.y, z = e.z, n = e.n, s = e.s, h = e.t:getHealth() }) end
end
Events.OnClientCommand.Add(function(module, command, player, a)
    local hello = command == "hello" -- 剛進場（Windows.lua 送的），空的表到伺服器會變 nil
    if module ~= M.MODULE or not hello and (command ~= "wall" or type(a) ~= "table") then return end
    for i = #done, 1, -1 do
        local e = done[i]
        if e.t:getObjectIndex() < 0 then table.remove(done, i) -- 倒了，或那塊地離場了：存檔裡已經是新的
        elseif hello or e.x == a.x and e.y == a.y and e.z == a.z then tell(player, e) end
    end
end)

local function siege(cell, z, which, eager)
    local x, y, p = z:getX(), z:getY(), was[z]
    local still, idle, hit = stuck(z)
    seen[z] = { still > 0 and p[1] or x, still > 0 and p[2] or y, still, idle }
    if still >= STUCK then
        local k = spot(math.floor(x), math.floor(y), math.floor(z:getZ()))
        if packing[k] then table.insert(packing[k], z) else packing[k] = { z } end
    end
    if hit or idle > 0 then return end -- 有門窗可以敲就讓牠敲
    if z:getZ() < 0 then return end -- 地下室的牆外面沒有地，破了會掉進虛空（原版大槌也不給拆，ISDestroyCursor.lua:392）
    local t = prey(z, x, y)
    local def = t and hiding[t]
    if not def then return end
    local tx, ty, coming = t:getX(), t:getY(), eager and z:getTarget() ~= nil and z:CanSee(t) -- 看得到人；看不到以後還會記得一陣子
    if eager and not coming and p and still == 0 and far(t, x, y) < far(t, p[1], p[2]) then -- 或是越走越近：看牠走的方向，沿著牆邊路過的不算
        tx, ty, coming = x + (x - p[1]) * 20, y + (y - p[2]) * 20, true
    end
    if not coming and still < 2 then return end
    local w, sq, north = ahead(cell, z, tx, ty, coming and LOOK or 2)
    if not w then return end
    local other = sq:getAdjacentSquare(north and IsoDirections.N or IsoDirections.W)
    local a, b = indoors(sq) and sq:getBuildingDef() == def, indoors(other) and other:getBuildingDef() == def
    if not a and not b then return end -- 只管玩家躲的那一棟
    if not eager and not crowded(cell, z) or busy(sq) then return end
    if not timber(def) and not (which == 3 and a and b) then return end
    local e = { x = sq:getX(), y = sq:getY(), z = sq:getZ(), n = north, s = w:getSprite():getName() }
    e.t = swap(w, sq, north)
    if not isServer() then return end
    done[#done + 1] = e
    for i = 0, crew:size() - 1 do tell(crew:get(i), e) end
end

local at, due, guarded = 0, 0, false
function M.updateSiege()
    local mended, which = option("MinidoracatAboutToBreak.HardWalls"), option("MinidoracatAboutToBreak.MapWalls")
    if not thumps() then mended, which = false, 1 end
    local cell = getCell()
    local list = cell:getZombieList()
    local size = list:size()
    if mended and not guarded then -- 剛開遊戲、剛打開選項：快倒的等不到輪，先全部看一次
        for i = 0, size - 1 do mend(cell, list:get(i)) end
    end
    guarded = mended
    if not mended and which == 1 then return end
    due = math.min(due + size * getGameTime():getTimeDelta() / CYCLE, size)
    if due < 1 then return end
    local eager, home = option("MinidoracatAboutToBreak.MapWallsWhen") == 2, false
    hiding, crew = {}, which > 1 and (isServer() and getOnlinePlayers() or IsoPlayer.getPlayers())
    for i = 0, (crew and crew:size() or 0) - 1 do
        local p = crew:get(i)
        local def = not p:isDead() and not p:isInvisible() and not p:isGhostMode() and p:getCurrentBuildingDef()
        if def then hiding[p], home = def, true end
    end
    while due >= 1 do
        due = due - 1
        if at >= size then at, was, seen, packs, packing, timbers = 0, seen, {}, packing, {}, {} end
        local z = list:get(at)
        at = at + 1
        if mended then mend(cell, z) end
        if home then siege(cell, z, which, eager) end
    end
end
Events.OnTick.Add(function() M.updateSiege() end)
