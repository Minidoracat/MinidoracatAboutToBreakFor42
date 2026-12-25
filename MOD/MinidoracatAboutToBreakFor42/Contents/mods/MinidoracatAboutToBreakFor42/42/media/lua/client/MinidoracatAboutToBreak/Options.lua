-- 每位玩家自己的選項（ESC 選項 → 模組頁）。只管畫不畫：窗戶關掉後，多人的共用血量照常運作
require "MinidoracatAboutToBreak/Core"
local M = MinidoracatAboutToBreak

M.on = { windows = true, doors = true, walls = true, feet = true, icons = true }

local boxes = {}
function M.readOptions()
    for _, box in ipairs(boxes) do M.on[box.id] = box:getValue() == true end
end

-- 在檔案載入時登記，原版才讀得到存過的值（MainOptions.lua:409-410）；遊戲裡的值要等 OnGameStart 之後才有，見 Damage.lua 的 start
local opts = PZAPI.ModOptions:create(M.MODULE, "UI_MinidoracatAboutToBreak_Title")
for _, id in ipairs({ "windows", "doors", "walls", "feet", "icons" }) do
    boxes[#boxes + 1] = opts:addTickBox(id, "UI_MinidoracatAboutToBreak_" .. id, true, "UI_MinidoracatAboutToBreak_" .. id .. "_tooltip")
end
opts.apply = function()
    if M.running then M.optionsChanged() end -- 主選單也會按到「套用」，那時沒有世界可以重畫
end
