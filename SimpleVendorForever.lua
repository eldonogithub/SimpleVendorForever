local vendor = CreateFrame("Frame")

-- What we planned to sell at this merchant and what happened so far, or nil
local session

-- Is Advance already running? Its own actions raise events that call it again.
local advancing = false

local merchantAvailable = false
local hookedMerchant

-- Say whether the merchant window is on screen.
local function MerchantIsOpen()
    return MerchantFrame and MerchantFrame:IsShown()
end

-- Say whether a bag item is junk that a merchant will buy.
local function IsJunk(item)
    return item.quality == 0 and not item.hasNoValue
end

-- Return how many of an item are in the bags.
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

-- Return an amount of copper as text, such as "1g 20s 5c".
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

-- Print a chat message with the addon's name in front.
local function Say(text)
    print("|cff33ff99Simple Vendor Forever:|r " .. text)
end

-- Tell the player what was sold and repaired. Says nothing when nothing happened.
local function Report(sold, proceeds, repairs, repairAvailable)
    local didSomething = sold ~= 0 or repairs ~= 0
    -- Did nothing happen?
    if not didSomething then
        return
    end

    local saleText = "Sold " .. sold .. " items for " .. FormatMoney(proceeds)
    -- Was there no repair option?
    if not repairAvailable then
        Say(saleText .. ".")
        return
    end

    local profit = proceeds - repairs
    local sign = "+"
    -- Did the repair cost more than the sale brought in?
    if profit < 0 then
        sign = "-"
    end
    Say(saleText
        .. ", repaired gear cost " .. FormatMoney(repairs)
        .. ", profit " .. sign .. FormatMoney(math.abs(profit)) .. ".")
end

-- End the session and report it. The reason says why it was cut short, if it was.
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
        Say(reason)
    end
end

-- Say whether the last action has gone through, and count it when it has.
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
        -- Are the items still in the bags?
        if removed < pending.count then
            return false
        end
        -- Has the money not arrived yet?
        if received < pending.value then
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
        -- Is there still something to repair?
        if remaining ~= 0 then
            return false
        end
        -- Has the repair not been paid yet?
        if pending.moneyBefore - GetMoney() < pending.value then
            return false
        end
        current.repairs = pending.value
    end
    current.pending = nil
    return true
end

-- Return the next junk stack to sell, or nil when there is none ready.
-- The second value says whether some junk can't be sold until the game catches up.
local function FindNextSale(current)
    local nextSale
    local waiting = false

    -- Choose the stack in this slot, if it can be sold now.
    local function Consider(bag, slot)
        local item = C_Container.GetContainerItemInfo(bag, slot)
        -- Is the slot empty?
        if not item then
            return
        end
        -- Is it something worth keeping?
        if not IsJunk(item) then
            return
        end
        local planned = current.remaining[item.itemID] or 0
        -- Did we not plan to sell this many?
        if planned < item.stackCount then
            return
        end
        -- Is the item locked?
        if item.isLocked then
            waiting = true
            return
        end
        -- Have we already chosen a stack?
        if nextSale then
            return
        end

        local price = select(11, C_Item.GetItemInfo(item.itemID))
        -- Has the price not loaded yet?
        if not price then
            waiting = true
            return
        end
        -- Is it worth nothing?
        if price <= 0 then
            return
        end
        nextSale = {
            kind = "sale",
            bag = bag,
            slot = slot,
            itemID = item.itemID,
            count = item.stackCount,
            value = price * item.stackCount,
        }
    end

    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            Consider(bag, slot)
        end
    end
    return nextSale, waiting
end

-- Sell the chosen stack. ConfirmPending counts it once it has gone through.
local function StartSale(current, sale)
    sale.beforeCount = BagCount(sale.itemID)
    sale.moneyBefore = GetMoney()
    current.pending = sale
    C_Container.UseContainerItem(sale.bag, sale.slot)
end

-- Repair everything if we can afford it, and end the session if not.
local function StartRepair(current)
    current.repairAttempted = true
    local cost, canRepair = GetRepairAllCost()
    -- Can we repair and afford it?
    if canRepair and cost > 0 and GetMoney() >= cost then
        current.pending = {
            kind = "repair",
            value = cost,
            moneyBefore = GetMoney(),
        }
        RepairAllItems()
    else
        Finish()
    end
end

-- Take the session as far as it can go: sell each stack, repair, then finish.
-- Stops while the game is still working on something; the next event resumes it.
local function Advance()
    -- Are we already busy?
    if advancing then
        return
    end
    -- Is there no session?
    if not session then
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

        local nextSale, waiting = FindNextSale(current)
        -- Is there an item to sell?
        if nextSale then
            StartSale(current, nextSale)
        -- Are we waiting for the game?
        elseif waiting then
            -- Inventory locks and uncached prices resume on their game events.
            break
        -- Is a repair still to be tried?
        elseif not current.repairAttempted and current.repairAvailable then
            StartRepair(current)
        else
            Finish()
        end
    end
    advancing = false
end

-- Return how many of each junk item are in the bags, by item ID.
local function CountJunk()
    local counts = {}
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local item = C_Container.GetContainerItemInfo(bag, slot)
            -- Is this junk we can sell?
            if item and IsJunk(item) then
                counts[item.itemID] = (counts[item.itemID] or 0) + item.stackCount
            end
        end
    end
    return counts
end

-- Start selling and repairing, once the merchant is ready.
local function Begin()
    -- Is a session already running?
    if session then
        return
    end
    -- Is there no merchant?
    if not merchantAvailable then
        return
    end
    -- Is the merchant window not on screen yet?
    if not MerchantIsOpen() then
        return
    end

    session = {
        remaining = CountJunk(),
        repairAvailable = CanMerchantRepair(),
        sold = 0,
        proceeds = 0,
        repairs = 0,
    }
    Advance()
end

-- Start whenever the merchant window appears. Does nothing when already hooked.
local function HookMerchant()
    -- Is this merchant window not watched yet?
    if MerchantFrame and hookedMerchant ~= MerchantFrame then
        hookedMerchant = MerchantFrame
        MerchantFrame:HookScript("OnShow", Begin)
    end
end

local events = {
    "MERCHANT_SHOW",
    "MERCHANT_CLOSED",
    "BAG_UPDATE_DELAYED",
    "PLAYER_MONEY",
    "ITEM_LOCK_CHANGED",
    "UPDATE_INVENTORY_DURABILITY",
    "UI_ERROR_MESSAGE",
    "GET_ITEM_INFO_RECEIVED",
    "ADDON_LOADED",
}
for _, event in ipairs(events) do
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
            local reason
            -- Did the last action never go through?
            if session.pending then
                reason = "Merchant closed before the last action was confirmed."
            end
            Finish(reason)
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
