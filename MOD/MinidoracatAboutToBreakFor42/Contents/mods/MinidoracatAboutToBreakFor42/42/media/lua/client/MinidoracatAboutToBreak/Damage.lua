-- 牆與門：登記、輪流檢查血量、換外觀，還有洞後面的殭屍。只在客戶端，不存資料、不傳封包：
-- 每次都從 getThumpCondition() 重算（牆與門的血量原版就由伺服器同步，IsoThumpable.java:1810-1899）。
require "MinidoracatAboutToBreak/Art"
require "MinidoracatAboutToBreak/Options"
local M = MinidoracatAboutToBreak
local Art, on = M.Art, M.on

local PER_TICK, SQUARES, RADIUS = 50, 12, 14 -- 每 tick 看幾個物件、巡幾格；巡邏範圍（格）
local known, list, cursor = {}, {}, 0 -- known[物件]＝狀態；list＝同一批物件的陣列，輪流看用
local worn = {} -- 正在顯示破損的門
local open = {} -- 真的有洞的牆和門
M.worst = {} -- 快破的東西（牆、門、窗）-> 位置，小圖示用

-- 分割畫面的每一位本機玩家
local players = {}
M.players = players
local function lookAround()
    local n = 0
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p then
            n = n + 1
            local e = players[n] or { sweep = 0 }
            e.id, e.x, e.y, e.z = i, p:getX(), p:getY(), math.floor(p:getZ())
            players[n] = e
        end
    end
    while #players > n do players[#players] = nil end
end

function M.mark(o, st, north)
    if st == 2 then
        if not M.worst[o] then M.worst[o] = { x = o:getX(), y = o:getY(), z = o:getZ(), n = north } end
    elseif M.worst[o] then
        M.worst[o] = nil
    end
end

-- ---------------------------------------------------------------- 登記
local function add(o)
    if known[o] then return end
    local door = instanceof(o, "IsoDoor")
    if not door and not instanceof(o, "IsoThumpable") then return end
    local spr = o:getSprite()
    local name = spr and spr:getName()
    local b = name and Art.base(name, spr)
    if not b then return end
    door = door or o:isDoor()
    known[o] = { door = door, kind = door and "doors" or "walls", group = b.group }
    list[#list + 1] = o
end
M.watch = add

local function addSquare(sq)
    local objs = sq:getSpecialObjects()
    for i = 0, objs:size() - 1 do add(objs:get(i)) end
end

-- 單機放好東西不會有事件（OnObjectAdded 只有多人才發），所以慢慢巡邏玩家附近的格子補登記
local function patrol(e)
    local side, cell = 2 * RADIUS + 1, getCell()
    local x, y = math.floor(e.x) - RADIUS, math.floor(e.y) - RADIUS
    for _ = 1, SQUARES do
        e.sweep = e.sweep + 1
        if e.sweep >= side * side then e.sweep = 0 end
        local sq = cell:getGridSquare(x + e.sweep % side, y + math.floor(e.sweep / side), e.z)
        if sq then addSquare(sq) end
    end
end

-- ---------------------------------------------------------------- 血量
-- 扣血一律只扣被打的那一格，破的時候不是：雙扇大門左、右扇各兩格，任何一格破了這一扇一起消失（IsoObjectUtils.java:91-107）；
-- 車庫門任何一格破了整扇都消失（IsoDoor.java:3288-3320）。所以看的是一起破的那幾格裡最差的
local MATE = { 2, 1, 4, 3 }
local SIDES = { IsoDoor.getGarageDoorPrev, IsoDoor.getGarageDoorNext }
local function condition(o, k)
    local c = o:getThumpCondition()
    if k.group == "gate" then
        local mate = MATE[IsoDoor.getDoubleDoorIndex(o)]
        local m = mate and IsoDoor.getDoubleDoorObject(o, mate)
        if m then
            c = math.min(c, m:getThumpCondition())
            add(m) -- 開關時引擎把中間兩格拆掉重做（IsoDoor.java:2712-2750），沒有事件
        end
    elseif k.group == "garage" then
        for _, step in ipairs(SIDES) do
            local g = step(o)
            while g do
                c = math.min(c, g:getThumpCondition())
                g = step(g)
            end
        end
    end
    return c
end

-- 破洞後看得過去、打得過去的那些：牆，和玩家自己蓋的門。別的 MOD 可能把同一個東西換成另一種圖塊，所以每次照現在的看
local function passable(o)
    local spr = o:getSprite()
    local name = spr and spr:getName()
    local b = name and Art.base(name, spr)
    return b and (b.hole or b.door and b.door.tex ~= "fences" and not instanceof(o, "IsoDoor"))
end

local in3D = false -- 現在是 Viewpoint（第一、第三人稱 MOD）的視角：沒有挖空圖的牆，洞改成塗黑（Art.punched）
local function check(o, k)
    local st = M.stage(condition(o, k))
    if not on[k.kind] and not (st == 2 and Art.shoot and passable(o)) then st = 0 end -- 關掉外觀的人，打得過去的洞還是要看得到
    if st == 0 and not k.st then return end -- 絕大多數到這裡就結束
    local sq = o:getSquare()
    if not sq:getChunk() then return end -- 整塊地正在離場：引擎先斷開 chunk，格子裡的東西晚一點才由背景執行緒清掉（IsoChunk.java:3289-3291），中間不能再換圖塊、重算
    -- 著火時換回原本的牆：燒毀後變成哪張焦圖記在圖塊上，向別的 MOD 的牆借不到，沒有的話牆會直接消失（IsoGridSquare.java:6280）
    local flat = st == 2 and not k.door and (sq:haveFire() and "fire" or in3D and not Art.punched(o:getSprite()) and "dark") or false
    -- 還是上次那個樣子就不重算。疊圖也要看：伺服器傳來更新時，引擎會把整串清掉、照伺服器的重掛（GameClient.java:983-1025），張數可能剛好一樣，所以也看我們那張還在不在
    if st == k.st and flat == k.flat and on.feet == k.feet and o:getSprite() == k.spr and o:getAttachedAnimSpriteCount() == k.count and (not k.mark or o:isAttachedAnimSprite(k.mark)) then return end
    Art.wear(o, k, st, flat)
    k.st, k.flat, k.feet = st > 0 and st or nil, flat, on.feet
    k.spr, k.count = o:getSprite(), o:getAttachedAnimSpriteCount()
    M.mark(o, st, o:getNorth())
    if k.door and k.st and not k.listed then
        k.listed = true
        worn[#worn + 1] = o
    end
    if k.hole and not k.peeked then
        k.peeked = true
        open[#open + 1] = { o = o, k = k, x = o:getX(), y = o:getY(), z = o:getZ(), n = o:getNorth(), left = 90 }
    end
end

-- 打破、拆掉、區塊卸載
local function forget(o)
    known[o].gone = true
    known[o], M.worst[o] = nil, nil
end

-- ---------------------------------------------------------------- 洞後面的殭屍
-- 玩家的視線被牆擋住，引擎每一格都把貼著牆的殭屍往透明拉（IsoPlayer.java:5764），洞裡就只看得到空地。
-- 讓那幾隻保持不透明；有深度比對，牆沒破的地方照樣擋住，只有洞裡露得出來
-- 門不能透視的時候：開著（沒東西擋，會整隻露出來）；門簾拉上（原版這時就看不到門後，IsoDoor.java:928。只有地圖上的門掛得了）
local function shut(o)
    return o:IsOpen() or instanceof(o, "IsoDoor") and o:HasCurtains() ~= nil and not o:isCurtainOpen()
end
local function peek(e, cell)
    if e.k.door and not e.k.gone and shut(e.o) then return false end
    local seen = false
    for _, p in ipairs(players) do
        if math.abs(e.x - p.x) < 15 and math.abs(e.y - p.y) < 15 then
            for d = -1, 0 do
                local sq = cell:getGridSquare(e.n and e.x + d or e.x - 1, e.n and e.y - 1 or e.y + d, e.z)
                local moving = sq and sq:getMovingObjects()
                for i = 0, (moving and moving:size() or 0) - 1 do
                    local z = moving:get(i)
                    if instanceof(z, "IsoZombie") then
                        z:setAlphaAndTarget(p.id, 1)
                        seen = true
                    end
                end
            end
        end
    end
    return seen
end

-- ---------------------------------------------------------------- 沙盒：洞打不打得過去
-- 直接問引擎：單人中途用沙盒視窗改設定時，SandboxVars 停在舊值（ISServerSandboxOptionsUI.lua:738-740）
local function rule()
    local v = getSandboxOptions():getOptionByName("MinidoracatAboutToBreak.ShootThrough"):getValue()
    if v == Art.shoot then return end
    Art.setShoot(v)
    for _, o in ipairs(list) do known[o].spr, known[o].stale = nil, true end
    for _, o in ipairs(list) do -- 當場全部換完，不等輪到：圖塊的旗標已經改了，格子的紀錄還沒，這段時間棍棒打得過去。前面的會帶著旁邊的格子重算，所以全部標好才開始
        if o:getObjectIndex() >= 0 then check(o, known[o]) end
    end
end

-- 棍棒、推、抓不能穿過洞：算打到誰之前先把洞收起來，下一次攻擊或下一個 tick 放回去。
-- 牆多半已經有 SpearOnlyAttackThrough 擋著，但引擎只看雙方腳下那兩格（IsoGridSquare.java:642），拿長武器退一步、隔著中間那格就漏掉，所以附近的破牆也一起收
-- shortcut: 玩家自己打開引擎的 Threading.Animation（預設關）時，事件會晚一步才到，棍棒打得過門、退一步也打得過牆；原版預設打開時要改
local dulled = false -- 收起來的牆 { 格子, 朝北 }
local function sharpen()
    if not dulled then return end
    Art.doorHoles(Art.shoot)
    for _, w in ipairs(dulled) do Art.wallHole(w[1], w[2], true) end
    dulled = false
end
local function dull(chr)
    if not Art.shoot then return end
    Art.doorHoles(false)
    dulled = dulled or {}
    local cell, x, y, z = getCell(), math.floor(chr:getX()) - 2, math.floor(chr:getY()) - 2, math.floor(chr:getZ())
    for i = 0, 35 do -- 往北、往西兩格，往南、往東三格：牆在格子的北邊和西邊，站在格子邊緣時第三格的牆只差兩格多；原版最長打 1.96 格，撲過來的再加 0.2（IsoGameCharacter.java:6322）
        local sq = cell:getGridSquare(x + i % 6, y + math.floor(i / 6), z)
        local objs = sq and sq:getSpecialObjects()
        for n = 0, (objs and objs:size() or 0) - 1 do
            local o = objs:get(n)
            local k = known[o]
            if k and k.pass and not k.door then
                dulled[#dulled + 1] = { sq, o:getNorth() }
                Art.wallHole(sq, o:getNorth(), false)
            end
        end
    end
end
local function mine(chr) return instanceof(chr, "IsoPlayer") and chr:isLocalPlayer() end
Events.OnWeaponSwingHitPoint.Add(function(chr, weapon)
    if not mine(chr) then return end
    if chr:isDoShove() or not weapon:canAttackPierceTransparentWall(chr, weapon) then dull(chr) else sharpen() end -- 分割畫面：同一個 tick 裡，前一位揮棍棒、後一位開槍
end)
LuaEventManager.AddEvent("GrappleGrabCollisionCheck") -- 引擎會發這個事件，但沒有登記名字（SwipeStatePlayer.java:483）
Events.GrappleGrabCollisionCheck.Add(function(chr) if mine(chr) then dull(chr) end end)

local phase = 0
local function lookThrough()
    phase = (phase + 1) % 8 -- 後面有殭屍的破牆每 tick 看；沒有的分 8 次輪流（60 fps 時殭屍靠上來最多晚 0.13 秒）
    local cell = getCell()
    for i = #open, 1, -1 do
        local e = open[i]
        if e.hot or i % 8 == phase then
            -- 牆剛倒的時候，斜後方那隻還站在玩家看不到的格子，馬上放手牠會在缺口裡淡掉。再看 90 個 tick，多半已經走進來了
            if e.k.gone then e.left = e.left - 1 elseif not e.k.hole then e.left = 0 end
            if e.left <= 0 then
                e.k.peeked = false
                open[i] = open[#open]
                open[#open] = nil
            else
                e.hot = peek(e, cell) or e.k.gone
            end
        end
    end
end

-- ---------------------------------------------------------------- 每 tick
function M.updateWalls()
    if not M.running then return end
    sharpen()
    rule()
    lookAround()
    in3D = Viewpoint ~= nil and Viewpoint.Loot ~= nil and Viewpoint.Loot.viewOn()
    for _, e in ipairs(players) do patrol(e) end
    for _ = 1, math.min(#list, PER_TICK) do
        cursor = cursor + 1
        if cursor > #list then cursor = 1 end
        local o = list[cursor]
        if not o then break end
        if o:getObjectIndex() < 0 then
            forget(o)
            list[cursor] = list[#list]
            list[#list] = nil
            cursor = cursor - 1
        else
            check(o, known[o])
        end
    end
    -- 開關門時引擎會換圖塊，外觀要馬上跟上，不能等輪到它
    for i = #worn, 1, -1 do
        local o = worn[i]
        local k = known[o]
        if k and o:getSprite() ~= k.spr and o:getObjectIndex() >= 0 then check(o, k) end
        if not k or not k.st then
            if k then k.listed = false end
            worn[i] = worn[#worn]
            worn[#worn] = nil
        end
    end
    lookThrough()
    Art.tick()
end

-- ---------------------------------------------------------------- 選項
-- Visible Door Damage 也畫地圖上的門。門由我們畫的時候請它停手，關掉時照它原本的設定還回去（順序：先還原再交棒，它不碰不認得的門）
local theirs = nil
function M.optionsChanged()
    M.readOptions()
    local V = DDV01 and DDV01.Visual
    if V and on.doors and theirs == nil then
        theirs = V.enabled == true
        V.setEnabled(false)
    end
    rule()
    for _, o in ipairs(list) do
        if o:getObjectIndex() >= 0 then check(o, known[o]) end
    end
    if V and not on.doors and theirs ~= nil then
        V.setEnabled(theirs)
        theirs = nil
    end
end

-- 存過的選項在 OnGameStart 才讀進來（MainScreen.lua:1773-1782），所以等第一個 tick 再開始；更早載入的地圖只登記、不畫
local function start()
    Events.OnTick.Remove(start)
    M.running = true
    M.optionsChanged()
end

Events.LoadGridsquare.Add(addSquare)
Events.OnObjectAdded.Add(function(o) if o then add(o) end end)
Events.OnGameStart.Add(function() Events.OnTick.Add(start) end)
Events.OnTick.Add(M.updateWalls)
