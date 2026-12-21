local vendor = CreateFrame("Frame")
local visit = 0

local function VisitIsOpen(opened)
    return visit == opened and MerchantFrame and MerchantFrame:IsShown()
end

local function FormatMoney(amount)
    local gold = math.floor(amount / 10000)
    local silver = math.floor(amount / 100) % 100
    local copper = amount % 100
    if gold > 0 then
        return string.format("%dg %ds %dc", gold, silver, copper)
    elseif silver > 0 then
        return string.format("%ds %dc", silver, copper)
    end
    return string.format("%dc", copper)
end

local function Report(sold, proceeds, repairs, repairAvailable)
    if sold == 0 and repairs == 0 then return end
    if not repairAvailable then
        print("|cff33ff99Simple Vendor Forever:|r Sold " .. sold .. " items for " ..
            FormatMoney(proceeds) .. ".")
        return
    end
    local profit = proceeds - repairs
    print("|cff33ff99Simple Vendor Forever:|r Sold " .. sold .. " items for " ..
        FormatMoney(proceeds) .. ", repaired gear cost " ..
        FormatMoney(repairs) .. ", profit " .. (profit < 0 and "-" or "+") ..
        FormatMoney(math.abs(profit)) .. ".")
end

local function SellJunk(opened)
    local repairAvailable = CanMerchantRepair()
    local items = {}
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local item = C_Container.GetContainerItemInfo(bag, slot)
            if item and item.quality == 0 and not item.hasNoValue and not item.isLocked then
                items[#items + 1] = {bag = bag, slot = slot}
            end
        end
    end

    local index, sold, proceeds = 0, 0, 0
    local function Repair()
        if VisitIsOpen(opened) and CanMerchantRepair() then
            local cost, canRepair = GetRepairAllCost()
            if canRepair and cost > 0 and GetMoney() >= cost then
                local moneyBefore = GetMoney()
                RepairAllItems()
                C_Timer.After(0.2, function()
                    local remaining = GetRepairAllCost()
                    local paid = moneyBefore - GetMoney() >= cost and remaining == 0
                    Report(sold, proceeds, paid and cost or 0, repairAvailable)
                end)
                return
            end
        end
        Report(sold, proceeds, 0, repairAvailable)
    end

    local SellNext
    SellNext = function()
        index = index + 1
        local entry = items[index]
        if not entry or not VisitIsOpen(opened) then Repair(); return end
        local item = C_Container.GetContainerItemInfo(entry.bag, entry.slot)
        if not item or item.quality ~= 0 or item.hasNoValue or item.isLocked then
            SellNext()
            return
        end
        local moneyBefore = GetMoney()
        C_Container.UseContainerItem(entry.bag, entry.slot)
        C_Timer.After(0.2, function()
            local after = C_Container.GetContainerItemInfo(entry.bag, entry.slot)
            local remaining = after and after.itemID == item.itemID and after.stackCount or 0
            local count = math.max(0, item.stackCount - remaining)
            local received = GetMoney() - moneyBefore
            if count > 0 and received > 0 then
                sold = sold + count
                proceeds = proceeds + received
            end
            SellNext()
        end)
    end
    SellNext()
end

vendor:RegisterEvent("MERCHANT_SHOW")
vendor:RegisterEvent("MERCHANT_CLOSED")
vendor:SetScript("OnEvent", function(_, event)
    visit = visit + 1
    if event ~= "MERCHANT_SHOW" then
        return
    end

    local opened = visit
    C_Timer.After(0.05, function()
        if not VisitIsOpen(opened) then
            return
        end

        SellJunk(opened)
    end)
end)
