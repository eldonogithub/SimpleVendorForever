local vendor = CreateFrame("Frame")
local session
local advancing = false
local merchantAvailable = false
local hookedMerchant

local function MerchantIsOpen()
    return MerchantFrame and MerchantFrame:IsShown()
end

local function BagCount(itemID)
    local count = 0
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local item = C_Container.GetContainerItemInfo(bag, slot)
            if item and item.itemID == itemID then count = count + item.stackCount end
        end
    end
    return count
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

local function Finish(reason)
    local current = session
    session = nil
    if not current then return end
    Report(current.sold, current.proceeds, current.repairs, current.repairAvailable)
    if reason then
        print("|cff33ff99Simple Vendor Forever:|r " .. reason)
    end
end

-- Only acknowledge an operation after its inventory/durability AND payment
-- changes are visible. Either update may arrive first; events recheck status.
local function ConfirmPending(current)
    local pending = current.pending
    if not pending then return true end
    if pending.kind == "sale" then
        local removed = pending.beforeCount - BagCount(pending.itemID)
        local received = GetMoney() - pending.moneyBefore
        if removed < pending.count or received < pending.value then return false end
        current.sold = current.sold + pending.count
        current.proceeds = current.proceeds + pending.value
        current.remaining[pending.itemID] = current.remaining[pending.itemID] - pending.count
    else
        if not MerchantIsOpen() then return false end
        local remaining = GetRepairAllCost()
        if remaining ~= 0 or pending.moneyBefore - GetMoney() < pending.value then return false end
        current.repairs = pending.value
    end
    current.pending = nil
    return true
end

local function Advance()
    if advancing or not session then return end
    advancing = true
    local current = session
    while session == current do
        if not ConfirmPending(current) then break end
        if not MerchantIsOpen() then Finish(); break end

        local nextItem
        local locked = false
        local awaitingItemInfo = false
        for bag = 0, NUM_BAG_SLOTS or 4 do
            for slot = 1, C_Container.GetContainerNumSlots(bag) do
                local item = C_Container.GetContainerItemInfo(bag, slot)
                if item and item.quality == 0 and not item.hasNoValue and
                    (current.remaining[item.itemID] or 0) >= item.stackCount then
                    if item.isLocked then
                        locked = true
                    elseif not nextItem then
                        local price = select(11, C_Item.GetItemInfo(item.itemID))
                        if price and price > 0 then
                            nextItem = {kind = "sale", bag = bag, slot = slot,
                                itemID = item.itemID, count = item.stackCount,
                                value = price * item.stackCount}
                        elseif not price then
                            awaitingItemInfo = true
                        end
                    end
                end
            end
        end
        if nextItem then
            nextItem.beforeCount = BagCount(nextItem.itemID)
            nextItem.moneyBefore = GetMoney()
            current.pending = nextItem
            C_Container.UseContainerItem(nextItem.bag, nextItem.slot)
        elseif locked or awaitingItemInfo then
            -- Inventory locks and uncached prices resume on their game events.
            break
        elseif not current.repairAttempted and current.repairAvailable then
            current.repairAttempted = true
            local cost, canRepair = GetRepairAllCost()
            if canRepair and cost > 0 and GetMoney() >= cost then
                current.pending = {kind = "repair", value = cost, moneyBefore = GetMoney()}
                RepairAllItems()
            else
                Finish()
            end
        else
            Finish()
        end
    end
    advancing = false
end

local function Begin()
    if session or not merchantAvailable or not MerchantIsOpen() then return end
    local remaining = {}
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local item = C_Container.GetContainerItemInfo(bag, slot)
            if item and item.quality == 0 and not item.hasNoValue then
                remaining[item.itemID] = (remaining[item.itemID] or 0) + item.stackCount
            end
        end
    end
    session = {remaining = remaining, repairAvailable = CanMerchantRepair(),
        sold = 0, proceeds = 0, repairs = 0}
    Advance()
end

local function HookMerchant()
    if MerchantFrame and hookedMerchant ~= MerchantFrame then
        hookedMerchant = MerchantFrame
        MerchantFrame:HookScript("OnShow", Begin)
    end
end

for _, event in ipairs({"MERCHANT_SHOW", "MERCHANT_CLOSED", "BAG_UPDATE_DELAYED",
    "PLAYER_MONEY", "ITEM_LOCK_CHANGED", "UPDATE_INVENTORY_DURABILITY", "UI_ERROR_MESSAGE",
    "GET_ITEM_INFO_RECEIVED", "ADDON_LOADED"}) do
    vendor:RegisterEvent(event)
end
vendor:SetScript("OnEvent", function(_, event, _, message)
    if event == "MERCHANT_SHOW" then
        merchantAvailable = true
        -- MERCHANT_SHOW may reach us before Blizzard's handler shows its frame.
        -- OnShow starts the transaction once the merchant UI is actually ready.
        HookMerchant()
        Begin()
    elseif event == "MERCHANT_CLOSED" then
        merchantAvailable = false
        if session then
            ConfirmPending(session)
            Finish(session.pending and "Merchant closed before the last action was confirmed." or nil)
        end
    elseif event == "ADDON_LOADED" then
        HookMerchant()
    elseif event == "UI_ERROR_MESSAGE" then
        if session and session.pending then
            ConfirmPending(session)
            Finish("Stopped after a game error: " .. (message or "action failed") .. ".")
        end
    else
        Advance()
    end
end)
HookMerchant()
