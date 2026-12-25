-- 多人的窗戶共用血量，伺服器這一半（規則見 client/…/Windows.lua）。原版伺服器那份窗戶血量不會因為殭屍打窗而變
--（只有門和自建物會回報，network/fields/hit/Thumpable.java:50-80），所以由客戶端回報，這裡記下來、告訴附近的人；
-- 之後進來的、離開再回來的人都從伺服器拿到同一個值，存檔也是這個值。
require "MinidoracatAboutToBreak/Core"
if not isServer() then return end
local M = MinidoracatAboutToBreak

local known = {} -- 有人問過的窗 -> { g＝編號, h＝大家知道的值, by＝聽誰的, at＝上次收下, seen＝上次看到旁邊有殭屍 }
local greeted = {} -- 進場問過的人

local function clock() return GameTime.getServerTimeMills() end -- 專用伺服器上不會因為調時鐘倒退（GameTime.java:159-172）

local function whole(v)
    return type(v) == "number" and v == math.floor(v) and v > -100000 and v < 100000
end

-- 旁邊真的有活著的殭屍。每台電腦上的位置會差一點，所以看兩格內
local function besieged(w)
    local x, y, z = w:getX(), w:getY(), w:getZ()
    for i = -2, 2 do
        for j = -2, 2 do
            local sq = getCell():getGridSquare(x + i, y + j, z)
            local moving = sq and sq:getMovingObjects()
            for n = 0, (moving and moving:size() or 0) - 1 do
                local m = moving:get(n)
                if instanceof(m, "IsoZombie") and not m:isDead() then return true end
            end
        end
    end
    return false
end

-- 封包會到，但不保證照順序到（PacketTypes.java:518），所以每句話帶流水號 q，收的人丟掉比較舊的。
-- by＝收下的是誰的（to 的話是現在聽誰的）、k＝在回答第幾問、to＝只回答一個人
local said = 0
local function say(w, s, by, k, to)
    said = said + 1
    return { x = w:getX(), y = w:getY(), z = w:getZ(), n = w:isNorth(), g = s.g, h = w:getHealth(), by = by, k = k, to = to, q = said }
end

local function tellAll(w, s, by, k)
    local h = w:getHealth()
    if h > s.h then s.by = nil end -- 修好了或被原版換回去：先前那隻殭屍不能再替之後才到的舊血量作證
    s.h = h
    local words, ps = say(w, s, by, k, nil), getOnlinePlayers()
    for i = 0, ps:size() - 1 do
        local p = ps:get(i)
        if M.near(p, w:getX(), w:getY()) then sendServerCommand(p, M.MODULE, "window", words) end
    end
end

-- 剛進場的人：附近有人問過的窗，提醒他去問（不說血量：和回答同時在路上的話會蓋掉他剛挨的打）。一個角色只答一次
local function hello(player)
    local id = player:getOnlineID()
    if greeted[id] == player then return end
    greeted[id] = player
    for w in pairs(known) do
        if w:getObjectIndex() >= 0 and not w:isDestroyed() and M.near(player, w:getX(), w:getY()) then
            sendServerCommand(player, M.MODULE, "window", { x = w:getX(), y = w:getY(), z = w:getZ(), n = w:isNorth() })
        end
    end
end

-- 每問必答。h＝回報的血量、c＝他以為原本是多少、g＝他打的是幾號窗（同一格拆掉重裝就不是同一號），不帶就是單純問。只收「變低」、下限 1：回報打不破窗，破窗走原版自己的封包
local function asked(module, command, player, a)
    if module ~= M.MODULE then return end
    if command == "hello" then return hello(player) end
    if command ~= "window" or type(a) ~= "table" then return end
    if not (whole(a.x) and whole(a.y) and whole(a.z) and type(a.k) == "number") or not M.near(player, a.x, a.y) then return end
    if a.h ~= nil and (not whole(a.h) or a.h < 1) then return end
    local w = M.findWindow(a.x, a.y, a.z, a.n)
    if not w or w:isDestroyed() then return end
    local now, s, id, h = clock(), known[w], player:getOnlineID(), w:getHealth()
    if not s then
        -- 第一次有人問就已經有傷：原版可能剛傳過開關窗，那時還沒載入這一格的人沒收到，所以先告訴大家
        s = { g = said, h = w:getThumpCondition() < 1 and -1 or h, at = now }
        known[w] = s
    end
    -- 原版剛把值換掉、還沒告訴大家，就先告訴大家：不然換過去又換回來，只有他一個人聽到中間那個值
    if h ~= s.h then tellAll(w, s, nil, nil) end
    local busy = s.by and s.by ~= id and now - s.at < M.LOCK
    if a.h and a.h < h and a.c == h and a.g == s.g and not busy then
        -- 每秒最多報一次，補報最後幾下時那隻殭屍可能剛被打死，所以剛確認過的不再要求旁邊有殭屍
        local seen = besieged(w) and now or s.by == id and now - s.seen < M.LOCK and s.seen
        if seen then
            w:setHealth(a.h)
            s.by, s.at, s.seen = id, now, seen
            return tellAll(w, s, id, a.k)
        end
    end
    sendServerCommand(player, M.MODULE, "window", say(w, s, busy and s.by or nil, a.k, true))
end

local lookedAt = 0
local function tick()
    local now = clock()
    if now - lookedAt < 250 then return end
    lookedAt = now
    for w, s in pairs(known) do
        if w:getObjectIndex() < 0 or w:isDestroyed() then
            known[w] = nil
        elseif w:getHealth() ~= s.h then
            tellAll(w, s, nil, nil) -- 有人開關或修理，原版把那台的血量一起送上來蓋掉（IsoWindow.java:765-788）。以伺服器現在的值為準
        end
    end
end

Events.OnClientCommand.Add(asked)
Events.OnTick.Add(tick)
