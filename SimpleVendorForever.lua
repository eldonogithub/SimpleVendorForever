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
            -- Is this the item we are counting?
            if item and item.itemID == itemID then
                count = count + item.stackCount
            end
        end
    end
    return count
end

local function FormatMoney(amount)
    local gold = math.floor(amount / 10000)
    local silver = math.floor(amount / 100) % 100
    local copper = amount % 100
    -- Is there any gold?
    if gold > 0 then
        return string.format("%dg %ds %dc", gold, silver, copper)
    -- Is there any silver?
    elseif silver > 0 then
        return string.format("%ds %dc", silver, copper)
    end
    return string.format("%dc", copper)
end

local function Report(sold, proceeds, repairs, repairAvailable)
    -- Did nothing happen?
    if sold == 0 and repairs == 0 then
        return
    end
    -- Was there no repair option?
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
    -- Is no session running?
    if not current then
        return
    end
    Report(current.sold, current.proceeds, current.repairs, current.repairAvailable)
    -- Was the session cut short?
    if reason then
        print("|cff33ff99Simple Vendor Forever:|r " .. reason)
    end
end

-- Only acknowledge an operation after its inventory/durability AND payment
-- changes are visible. Either update may arrive first; events recheck status.
local function ConfirmPending(current)
    local pending = current.pending
    -- Is nothing waiting to be confirmed?
    if not pending then
        return true
    end
    -- Is it a sale?
    if pending.kind == "sale" then
        local removed = pending.beforeCount - BagCount(pending.itemID)
        local received = GetMoney() - pending.moneyBefore
        -- Has the sale not gone through yet?
        if removed < pending.count or received < pending.value then
            return false
        end
        current.sold = current.sold + pending.count
        current.proceeds = current.proceeds + pending.value
        current.remaining[pending.itemID] = current.remaining[pending.itemID] - pending.count
    else
        -- Has the merchant closed?
        if not MerchantIsOpen() then
            return false
        end
        local remaining = GetRepairAllCost()
        -- Has the repair not gone through yet?
        if remaining ~= 0 or pending.moneyBefore - GetMoney() < pending.value then
            return false
        end
        current.repairs = pending.value
    end
    current.pending = nil
    return true
end

local function Advance()
    -- Are we already busy, or is there no session?
    if advancing or not session then
        return
    end
    advancing = true
    local current = session
    while session == current do
        -- Is the last transaction still unconfirmed?
        if not ConfirmPending(current) then
            break
        end
        -- Has the merchant closed?
        if not MerchantIsOpen() then
            Finish()
            break
        end

        local nextItem
        local locked = false
        local awaitingItemInfo = false
        for bag = 0, NUM_BAG_SLOTS or 4 do
            for slot = 1, C_Container.GetContainerNumSlots(bag) do
                local item = C_Container.GetContainerItemInfo(bag, slot)
                -- Is this junk we planned to sell?
                if item and item.quality == 0 and not item.hasNoValue and
                    (current.remaining[item.itemID] or 0) >= item.stackCount then
                    -- Is the item locked?
                    if item.isLocked then
                        locked = true
                    -- Is there nothing chosen to sell yet?
                    elseif not nextItem then
                        local price = select(11, C_Item.GetItemInfo(item.itemID))
                        -- Does the item have a sell price?
                        if price and price > 0 then
                            nextItem = {kind = "sale", bag = bag, slot = slot,
                                itemID = item.itemID, count = item.stackCount,
                                value = price * item.stackCount}
                        -- Has the price not loaded yet?
                        elseif not price then
                            awaitingItemInfo = true
                        end
                    end
                end
            end
        end
        -- Is there an item to sell?
        if nextItem then
            nextItem.beforeCount = BagCount(nextItem.itemID)
            nextItem.moneyBefore = GetMoney()
            current.pending = nextItem
            C_Container.UseContainerItem(nextItem.bag, nextItem.slot)
        -- Are we waiting for the game?
        elseif locked or awaitingItemInfo then
            -- Inventory locks and uncached prices resume on their game events.
            break
        -- Is a repair still to be tried?
        elseif not current.repairAttempted and current.repairAvailable then
            current.repairAttempted = true
            local cost, canRepair = GetRepairAllCost()
            -- Can we repair and afford it?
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
    -- Is a session running, or no merchant open?
    if session or not merchantAvailable or not MerchantIsOpen() then
        return
    end
    local remaining = {}
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local item = C_Container.GetContainerItemInfo(bag, slot)
            -- Is this junk we can sell?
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
    -- Is this merchant window not watched yet?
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
    -- Did a merchant open?
    if event == "MERCHANT_SHOW" then
        merchantAvailable = true
        -- MERCHANT_SHOW may reach us before Blizzard's handler shows its frame.
        -- OnShow starts the transaction once the merchant UI is actually ready.
        HookMerchant()
        Begin()
    -- Did the merchant close?
    elseif event == "MERCHANT_CLOSED" then
        merchantAvailable = false
        -- Is a session running?
        if session then
            ConfirmPending(session)
            Finish(session.pending and "Merchant closed before the last action was confirmed." or nil)
        end
    -- Did an addon load?
    elseif event == "ADDON_LOADED" then
        HookMerchant()
    -- Did the game show an error?
    elseif event == "UI_ERROR_MESSAGE" then
        -- Is a transaction waiting to be confirmed?
        if session and session.pending then
            ConfirmPending(session)
            Finish("Stopped after a game error: " .. (message or "action failed") .. ".")
        end
    else
        Advance()
    end
end)
HookMerchant()
