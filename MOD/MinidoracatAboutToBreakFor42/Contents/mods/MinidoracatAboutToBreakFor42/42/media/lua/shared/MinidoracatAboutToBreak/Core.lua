-- 兩端共用：命名空間、分段門檻、窗戶血量封包的名字與間隔
MinidoracatAboutToBreak = MinidoracatAboutToBreak or {}
local M = MinidoracatAboutToBreak

M.MODULE = "MinidoracatAboutToBreakFor42"
M.LOCK = 3000 -- 一扇窗聽同一台的，這麼久沒回報才換人（毫秒）
M.GAP = 1000 -- 一扇窗多久送一次（毫秒）

-- 0 完好、1 裂開（剩八成以下）、2 快破（剩四成以下）。
-- 血量比例是 Java 的 float，剛好八成讀到的是 0.80000001、四成是 0.40000001，門檻不留一點就會漏掉
function M.stage(cond)
    if cond > 0.80001 then return 0 end
    if cond > 0.40001 then return 1 end
    return 2
end

-- 過了多久；電腦時間往回調過就當作很久，不然會一直等
function M.since(at, now)
    if now < at then return math.huge end
    return now - at
end

function M.near(p, x, y)
    return math.abs(p:getX() - x) < 100 and math.abs(p:getY() - y) < 100
end

function M.findWindow(x, y, z, north)
    local sq = getCell():getGridSquare(x, y, z)
    local objs = sq and sq:getObjects()
    for i = 0, (objs and objs:size() or 0) - 1 do
        local o = objs:get(i)
        if instanceof(o, "IsoWindow") and o:isNorth() == north then return o end
    end
    return nil
end
