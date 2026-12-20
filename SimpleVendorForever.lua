local vendor = CreateFrame("Frame")
local visit = 0

local function SellJunk()
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local item = C_Container.GetContainerItemInfo(bag, slot)
            if item and item.quality == 0 and not item.hasNoValue and not item.isLocked then
                C_Container.UseContainerItem(bag, slot)
            end
        end
    end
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
        if visit ~= opened or not (MerchantFrame and MerchantFrame:IsShown()) then
            return
        end

        SellJunk()
        if CanMerchantRepair() then
            local cost, canRepair = GetRepairAllCost()
            if canRepair and cost > 0 and GetMoney() >= cost then
                local moneyBeforeRepair = GetMoney()
                RepairAllItems()
                C_Timer.After(0.2, function()
                    if moneyBeforeRepair - GetMoney() >= cost then
                        print("|cff33ff99Simple Vendor Forever:|r Repaired for " .. GetCoinTextureString(cost) .. ".")
                    end
                end)
            end
        end
    end)
end)
