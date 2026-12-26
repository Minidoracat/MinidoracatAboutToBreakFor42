-- 窗戶：裂痕跟著血量走，還有多人的共用血量（客戶端這一半；另一半在 server/…/WindowServer.lua）
require "MinidoracatAboutToBreak/Damage"
local M = MinidoracatAboutToBreak
local Art, on = M.Art, M.on

local PER_TICK = 60
local cursor = 0
local cracked = {} -- 正在顯示裂痕的窗 -> 上次畫的樣子

local function draw(w, cond)
    local k = cracked[w]
    local st = on.windows and M.stage(cond) or 0
    if st > 0 and w:isDestroyed() then st = 0 end
    if st == 0 and not k then return end -- 絕大多數到這裡就結束。附近常有幾百扇完好的窗，多問引擎一件事都會累積
    local spr = w:getSprite()
    if k and st == k.st and spr == k.spr and w:getAttachedAnimSpriteCount() == k.count and (not k.mark or w:isAttachedAnimSprite(k.mark)) then return end
    local name, north = spr and spr:getName(), w:isNorth()
    local mark = Art.overlays(w, st > 0 and name and M.Index.glass[name] and "glass_" .. name .. "_" .. st or nil, nil, north)
    M.mark(w, st, north)
    cracked[w] = st > 0 and { st = st, spr = spr, count = w:getAttachedAnimSpriteCount(), mark = mark } or nil
end

-- ---------------------------------------------------------------- 多人共用血量
-- 原版每台客戶端各自替同一隻殭屍扣窗戶的血，伺服器不扣，也不互通。這裡以伺服器的值為唯一答案：
-- 每扇窗記住最後聽到的答案，自己這份和它不一樣就送去問，伺服器每問必答（收下，或照舊），所以最後一定會回到同一個值。
-- 不管封包誰先誰後都要對，靠這幾條：
--   回報附上「原本是多少」和窗的編號，和伺服器的不符就不收：修好、換新窗之後才到的舊傷害不算數。
--   一扇窗同時只等一個回答，等回答時又挨的打留著下次報；伺服器說話帶流水號，舊的丟掉。
--   還沒問過的窗聽到消息只去問、不照寫：可能是同一格拆掉的舊窗。
--   同一隻殭屍在兩台各扣一次，伺服器 LOCK 毫秒內只收同一台的；聽到收的是別台的，自己扣的當場還原。
local WAIT = 5000 -- 等回答等多久（毫秒）；沒人理就越問越慢，最慢一分鐘一次

-- 窗 -> { c＝伺服器的答案, g＝伺服器給的編號, q＝那句話的流水號, k＝正在等第幾問的回答, sent＝那次報的血量, at＝上次問, tries＝連問幾次沒人理,
--         other＝上次聽到收的是別台的, missed＝還不能用就先聽到的流水號, was＝上次看到的血量, hot＝上次有事 }
local track = {}
local hot = {} -- 其中最近有事的，每 tick 都看，不等輪到它
local later = {} -- 有消息、但那一格還沒載入或舊窗還沒換掉：等有新的窗出現再問。left＝再等幾秒
local asks, firstAt = 0, 0

local function expect(x, y, z, n)
    later[x .. "," .. y .. "," .. z .. "," .. tostring(n)] = { x = x, y = y, z = z, n = n, left = 60 }
end

local function follow(w, now)
    local t = { hot = now, x = w:getX(), y = w:getY(), z = w:getZ(), n = w:isNorth() } -- 離場後那一格會被拿去當別的格子用，不能再問窗在哪
    track[w], hot[w] = t, t
    return t
end

-- 分割畫面時由站得夠近的那位送，伺服器會看距離
local function ask(w, t, h, now)
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p and M.near(p, t.x, t.y) then
            asks = asks + 1
            t.k, t.at, t.tries, t.sent = asks, now, (t.tries or 0) + 1, nil
            t.hot, hot[w] = now, t
            if t.c and h < t.c then t.sent = h end
            sendClientCommand(p, M.MODULE, "window", { x = t.x, y = t.y, z = t.z, n = t.n, k = asks, h = t.sent, c = t.sent and t.c, g = t.g })
            return true
        end
    end
end

local function waiting(t, now)
    return t.k and M.since(t.at, now) < WAIT * math.min(t.tries, 12)
end

local function watch(w, now)
    local h, t = w:getHealth(), track[w]
    if t and h == t.was and (h == t.c or not t.other and waiting(t, now)) then return end -- 絕大多數到這裡就結束：沒有新的事
    if h <= 0 or w:isDestroyed() or w:getObjectIndex() < 0 then return end -- 要破了、破了：原版自己會同步（IsoWindow.java:259-261）
    if not t then t = follow(w, now) end
    if h ~= t.was then t.was, t.hot, hot[w] = h, now, t end
    if h == t.c then return end
    if t.other and h < t.c and M.since(t.other, now) < M.LOCK then
        w:setHealth(t.c)
        return
    end
    if t.k then
        if waiting(t, now) then return end
    elseif not t.c then
        if firstAt == now then return end -- 剛進場可能有幾百扇本來就有傷的，每 tick 只問一扇
        if ask(w, t, h, now) then firstAt = now end
        return
    elseif t.at and M.since(t.at, now) < M.GAP then
        return
    end
    ask(w, t, h, now)
end

local function mine(id)
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p and p:getOnlineID() == id then return true end
    end
    return false
end

local function heard(module, command, a)
    if module ~= M.MODULE or command ~= "window" then return end
    if not a.h then return expect(a.x, a.y, a.z, a.n) end -- 進場時伺服器說「這扇有人問過」：還沒問過的就去問
    local w = M.findWindow(a.x, a.y, a.z, a.n)
    local t = w and track[w]
    if not w or w:isDestroyed() or w:getHealth() <= 0 then return expect(a.x, a.y, a.z, a.n) end
    if not t then return follow(w, getTimestampMs()) end
    local own = a.by and mine(a.by)
    local reply = t.k and a.k == t.k and (a.to or own)
    local sent = reply and t.sent
    if reply then t.k, t.tries, t.sent = nil, 0, nil elseif t.k then t.tries = 1 end -- 聽得到伺服器了，不必再等那麼久
    if not t.c and not reply or a.q < (t.missed or 0) then -- 第一個回答還沒到；或是比它新的先到過，再問一次
        if a.q > (t.missed or 0) then t.missed, t.g = a.q, a.g end
        return
    end
    if t.q and a.q <= t.q then return end
    local now, h = getTimestampMs(), w:getHealth()
    if t.c ~= a.h then t.hot, hot[w] = now, t end
    if not t.c then t.at = nil end -- 第一下只是問，問到了馬上報，不必再等一秒
    local same = not t.g or t.g == a.g -- 編號變了＝伺服器那邊已經換成新窗，手上這扇的舊傷不能報上去
    t.c, t.g, t.q, t.other = a.h, a.g, a.q, a.by and not own and now or nil
    -- 自己這份比較低：等回答時又挨的打，留著下次報。別台的、沒被收下的、原版換掉的、換過窗的才照寫
    if h < a.h and not t.other and (reply or own) and same and (not sent or sent == a.h) then return end
    if h ~= a.h then w:setHealth(a.h) end
    if M.running then draw(w, w:getThumpCondition()) end
end

-- 每秒一次：離開、拆掉、破掉的窗；等著的那一格有沒有出現新的窗
local function sweep(now)
    for w, t in pairs(track) do
        if w:getObjectIndex() < 0 or w:isDestroyed() then
            expect(t.x, t.y, t.z, t.n)
            track[w], hot[w] = nil, nil
        end
    end
    for k, e in pairs(later) do
        local w = M.findWindow(e.x, e.y, e.z, e.n)
        e.left = e.left - 1
        if w and not w:isDestroyed() then
            if not track[w] then follow(w, now) end
            later[k] = nil
        elseif e.left <= 0 then
            later[k] = nil
        end
    end
    for _, seen in ipairs({ M.worst, cracked }) do
        for o in pairs(seen) do
            if o:getObjectIndex() < 0 then seen[o] = nil end
        end
    end
end

local sweptAt, helloAt, turn = 0, nil, 0
function M.updateWindows()
    if not M.running then return end
    local windows, now, mp = getCell():getWindowList(), getTimestampMs(), isClient()
    turn = turn + 1
    local n = windows:size()
    for _ = 1, math.min(n, PER_TICK) do
        cursor = cursor + 1
        if cursor > n then cursor = 1 end
        local w = windows:get(cursor - 1)
        local cond = w:getThumpCondition()
        if mp and (cond < 1 or track[w]) then
            watch(w, now)
            if track[w] then track[w].turn = turn end
            cond = w:getThumpCondition() -- 自己多扣的可能剛還原
        end
        draw(w, cond)
    end
    -- 這次還沒看過的。一定排在後面：每 tick 只問一扇新的，先跑這裡的話，舊傷窗會插到剛挨打的前面，等問到它殭屍可能已經死了、那一下就不算
    for w, t in pairs(hot) do
        if M.since(t.hot, now) >= 10000 then hot[w] = nil elseif t.turn ~= turn then watch(w, now) end
    end
    if M.since(sweptAt, now) >= 1000 then
        sweptAt = now
        sweep(now)
    end
    -- 地圖下載完到真的進場之間，那幾秒挨打的窗沒人通知我們，進場後問一次。等 5 秒是因為進場的封包和這封不保證誰先到
    if mp and helloAt ~= true then
        helloAt = helloAt or now
        if M.since(helloAt, now) >= 5000 then
            helloAt = true
            sendClientCommand(getSpecificPlayer(0), M.MODULE, "hello", {})
        end
    end
end

if isClient() then Events.OnServerCommand.Add(heard) end
Events.OnTick.Add(M.updateWindows)
