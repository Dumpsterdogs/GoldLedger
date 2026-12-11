-- GoldLedger: Pocket Blackjack. A little table for flight paths (it opens when you take off, closes when
-- you land unless a hand is going). Play chips only - they're not gold and can't be used for anything.
-- Everyone starts with 1,000 chips; go broke and you can buy back in (it's counted).
-- Rules (the (?) button shows them): 6-deck shoe, dealer stands on all 17s, blackjack pays 3 to 2,
-- double on any first two cards (also after a split), split any pair (two 10-value cards count) up to
-- 4 hands per spot, split Aces get one card each, dealer checks for blackjack first, no insurance.
-- Play 1-3 hands (spots) at once, each with the same bet.
-- Your day's winnings and blackjacks go on the Guild leaderboard.
-- /gl jack - open it.  /gl jack taxi - stop (or start) opening it on flight paths.
local GL = GoldLedgerAPI
local BETS = { 10, 25, 50, 100, 250, 500, 1000 }
local START = 1000
local DECKS = 6
local MAX_SPLIT = 4

local function S() return GL.DB.settings end
local function bank()
  GL.DB.jack = GL.DB.jack or {}
  local b = GL.DB.jack[GL.charKey]
  if not b then
    b = { chips = START, best = START, hands = 0, won = 0, lost = 0, pushes = 0, bj = 0, rebuys = 0, bet = 25, spots = 1 }
    GL.DB.jack[GL.charKey] = b
  end
  b.spots = b.spots or 1
  return b
end

------------------------------------------------------------------------
-- cards
------------------------------------------------------------------------
local RANKS = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K" }
local SUITS = { "\226\153\160", "\226\153\165", "\226\153\166", "\226\153\163" }  -- spade heart diamond club
local SUIT_LETTER = { "S", "H", "D", "C" }
local SUIT_NAME = { "Spades", "Hearts", "Diamonds", "Clubs" }
-- face cards and aces wear the game's own art
local FACE_ART = {
  [1] = "Interface\\Icons\\INV_Misc_Coin_01",
  [11] = "Interface\\Icons\\Achievement_Character_Orc_Male",
  [12] = "Interface\\Icons\\Achievement_Leader_Sylvanas",
  [13] = "Interface\\Icons\\Achievement_Leader_Thrall",
}
local BACK_ART = "Interface\\AddOns\\GoldLedger\\Media\\GoldLedgerIcon"
local shoe, shoeSize = {}, 0
local function shuffle()
  wipe(shoe)
  for _ = 1, DECKS do
    for s = 1, 4 do for r = 1, 13 do shoe[#shoe + 1] = { r = r, s = s } end end
  end
  for i = #shoe, 2, -1 do
    local j = math.random(i)
    shoe[i], shoe[j] = shoe[j], shoe[i]
  end
  shoeSize = #shoe
end
local function draw()
  if #shoe < shoeSize * 0.25 or #shoe == 0 then shuffle() end   -- reshuffle with a quarter left
  return table.remove(shoe)
end
local function value(cards)
  local total, aces = 0, 0
  for _, c in ipairs(cards) do
    local v = c.r == 1 and 11 or math.min(c.r, 10)
    if c.r == 1 then aces = aces + 1 end
    total = total + v
  end
  while total > 21 and aces > 0 do total = total - 10; aces = aces - 1 end
  return total, aces > 0
end
local function isBJ(cards, split) return not split and #cards == 2 and value(cards) == 21 end

------------------------------------------------------------------------
-- game state
------------------------------------------------------------------------
local G = { phase = "idle" }   -- idle | play | done
local frame
local refresh

local function settle()
  local b = bank()
  local d = G.dealer
  local dv = value(d)
  local dBJ = isBJ(d)
  local net = 0
  for _, h in ipairs(G.hands) do
    local pv = value(h.cards)
    local res, pay
    if h.bust then res, pay = "Bust", 0
    elseif isBJ(h.cards, h.split) and not dBJ then res, pay = "Blackjack!", h.bet * 2.5; b.bj = b.bj + 1; if GL.guildAdd then GL.guildAdd("jackbj", 1) end
    elseif dBJ and not isBJ(h.cards, h.split) then res, pay = "Dealer BJ", 0
    elseif dv > 21 or pv > dv then res, pay = "Win", h.bet * 2
    elseif pv == dv then res, pay = "Push", h.bet
    else res, pay = "Lose", 0 end
    pay = math.floor(pay)
    b.chips = b.chips + pay
    local n = pay - h.bet
    net = net + n
    if n > 0 then b.won = b.won + 1 elseif n < 0 then b.lost = b.lost + 1 else b.pushes = b.pushes + 1 end
    h.result, h.net = res, n
  end
  b.hands = b.hands + 1
  G.fresh = true
  G.net = net
  if b.chips > b.best then b.best = b.chips end
  if GL.guildDelta then GL.guildDelta("jack", net) end
  G.phase = "done"
  G.status = net > 0 and ("|cff66ff66You won %d chips|r"):format(net) or net < 0 and ("|cffff6666You lost %d chips|r"):format(-net) or "Push - your bet's back"
  if dv > 21 then G.status = "Dealer busts!  " .. G.status end
  if net > 0 and PlaySound and SOUNDKIT and SOUNDKIT.LOOT_WINDOW_COIN_SOUND then pcall(PlaySound, SOUNDKIT.LOOT_WINDOW_COIN_SOUND) end
end

local function dealerPlay()
  G.reveal = true
  -- the dealer only draws if one of your hands is still alive
  local alive = false
  for _, h in ipairs(G.hands) do if not h.bust and not isBJ(h.cards, h.split) then alive = true end end
  if alive then
    while value(G.dealer) < 17 do G.dealer[#G.dealer + 1] = draw() end
  end
  settle()
end

local function nextHand()
  G.cur = G.cur + 1
  while G.hands[G.cur] and G.hands[G.cur].done do G.cur = G.cur + 1 end
  if not G.hands[G.cur] then dealerPlay() end
end
local function finishHand(h) h.done = true; nextHand() end

local function deal()
  local b = bank()
  if G.phase == "play" then return end
  local bet = b.bet or 25
  local spots = math.max(1, math.min(3, b.spots or 1))
  if b.chips < bet then bet = b.chips; spots = 1 end
  while spots > 1 and bet * spots > b.chips do spots = spots - 1 end
  if bet <= 0 then return end
  b.chips = b.chips - bet * spots
  G.hands = {}
  for s = 1, spots do G.hands[s] = { cards = {}, bet = bet, spot = s, splits = 0 } end
  G.dealer = {}
  for _ = 1, 2 do
    for _, h in ipairs(G.hands) do h.cards[#h.cards + 1] = draw() end
    G.dealer[#G.dealer + 1] = draw()
  end
  G.reveal, G.status, G.phase = false, nil, "play"
  -- dealer checks for blackjack: if the dealer has it, the round's over
  if isBJ(G.dealer) then
    for _, h in ipairs(G.hands) do h.done = true end
    G.reveal = true
    settle()
    refresh()
    return
  end
  for _, h in ipairs(G.hands) do if isBJ(h.cards) then h.done = true end end
  G.cur = 0
  nextHand()
  refresh()
end

local function current() return G.phase == "play" and G.hands[G.cur] end

local function hit()
  local h = current(); if not h then return end
  h.cards[#h.cards + 1] = draw()
  local v = value(h.cards)
  if v > 21 then h.bust = true; finishHand(h)
  elseif v == 21 then finishHand(h) end
  refresh()
end
local function stand()
  local h = current(); if not h then return end
  finishHand(h)
  refresh()
end
-- why you can't double / split right now (shown on the button)
local function whyNotDouble()
  local h = current()
  if not h then return "Deal first." end
  if #h.cards ~= 2 then return "Only on your first two cards." end
  if bank().chips < h.bet then return ("You need %d more chips to double."):format(h.bet - bank().chips) end
end
local function whyNotSplit()
  local h = current()
  if not h then return "Deal first." end
  if #h.cards ~= 2 then return "Only on your first two cards." end
  if math.min(h.cards[1].r, 10) ~= math.min(h.cards[2].r, 10) then return "Your two cards aren't a pair (10, J, Q and K all count as a pair with each other)." end
  local spotHands = 0
  for _, o in ipairs(G.hands) do if o.spot == h.spot then spotHands = spotHands + 1 end end
  if spotHands >= MAX_SPLIT then return ("That spot is already split into %d hands (the most)."):format(MAX_SPLIT) end
  if bank().chips < h.bet then return ("You need %d more chips to split."):format(h.bet - bank().chips) end
end
local function canDouble() return whyNotDouble() == nil end
local function canSplit() return whyNotSplit() == nil end
local function double()
  if not canDouble() then return end
  local h = current()
  bank().chips = bank().chips - h.bet
  h.bet = h.bet * 2
  h.doubled = true
  h.cards[#h.cards + 1] = draw()
  if value(h.cards) > 21 then h.bust = true end
  finishHand(h)
  refresh()
end
local function split()
  if not canSplit() then return end
  local h = current()
  bank().chips = bank().chips - h.bet
  local aces = h.cards[1].r == 1
  local h2 = { cards = { h.cards[2], draw() }, bet = h.bet, split = true, spot = h.spot }
  h.cards = { h.cards[1], draw() }
  h.split = true
  table.insert(G.hands, G.cur + 1, h2)
  if aces then
    -- split Aces: one card each, then done
    h.done, h2.done = true, true
    G.cur = 0
    nextHand()
  elseif value(h.cards) == 21 then
    finishHand(h)
  end
  refresh()
end

------------------------------------------------------------------------
-- the table
------------------------------------------------------------------------
local FW, FH = 560, 372
local CARD_W, CARD_H, OVERLAP = 44, 62, 18
local cardPool = {}
local suitOK   -- does the font have the suit symbols? (checked once)

local function cardFrame(i)
  local c = cardPool[i]
  if c then return c end
  c = CreateFrame("Frame", nil, frame.felt, "BackdropTemplate")
  c:SetSize(CARD_W, CARD_H)
  if c.SetBackdrop then
    c:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  end
  c.art = c:CreateTexture(nil, "ARTWORK")
  c.art:SetPoint("CENTER", 0, -3); c.art:SetSize(26, 26)
  c.art:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  c.rank = c:CreateFontString(nil, "OVERLAY")
  c.rank:SetFont("Fonts\\FRIZQT__.TTF", 15, "")
  c.rank:SetPoint("TOPLEFT", 4, -3)
  c.suitS = c:CreateFontString(nil, "OVERLAY")
  c.suitS:SetFont("Fonts\\ARIALN.TTF", 14, "")
  c.suitS:SetPoint("TOPLEFT", c.rank, "BOTTOMLEFT", 0, 1)
  c.suit = c:CreateFontString(nil, "OVERLAY")
  c.suit:SetFont("Fonts\\ARIALN.TTF", 26, "")
  c.suit:SetPoint("CENTER", 2, -4)
  c.rank2 = c:CreateFontString(nil, "OVERLAY")
  c.rank2:SetFont("Fonts\\FRIZQT__.TTF", 11, "")
  c.rank2:SetPoint("BOTTOMRIGHT", -3, 3)
  if suitOK == nil then
    c.suit:SetText(SUITS[1])
    suitOK = (c.suit:GetStringWidth() or 0) > 3
    c.suit:SetText("")
  end
  cardPool[i] = c
  return c
end
local function paint(c, card, hidden)
  if hidden then
    c:SetBackdropColor(0.45, 0.08, 0.08, 1)
    c:SetBackdropBorderColor(0.85, 0.65, 0.2, 1)
    c.art:SetTexture(BACK_ART); c.art:SetTexCoord(0, 1, 0, 1); c.art:SetSize(32, 32)
    c.art:ClearAllPoints(); c.art:SetPoint("CENTER", c, "CENTER", 0, 0); c.art:Show()
    c.rank:SetText(""); c.suit:SetText(""); c.suitS:SetText(""); c.rank2:SetText("")
    return
  end
  c:SetBackdropColor(0.97, 0.95, 0.88, 1)
  c:SetBackdropBorderColor(0.35, 0.3, 0.2, 1)
  local red = card.s == 2 or card.s == 3
  local r, g, b = red and 0.78 or 0.08, 0.08, red and 0.1 or 0.08
  local suit = suitOK and SUITS[card.s] or SUIT_LETTER[card.s]
  c.rank:SetText(RANKS[card.r]); c.rank:SetTextColor(r, g, b)
  c.suitS:SetText(suit); c.suitS:SetTextColor(r, g, b)
  c.rank2:SetText(RANKS[card.r]); c.rank2:SetTextColor(r, g, b)
  local art = FACE_ART[card.r]
  if art then
    c.art:SetTexture(art); c.art:SetTexCoord(0.08, 0.92, 0.08, 0.92); c.art:SetSize(16, 16)
    c.art:ClearAllPoints(); c.art:SetPoint("TOPLEFT", c, "TOPLEFT", 2, -36); c.art:Show()
    c.suit:SetText("")
  else
    c.art:Hide()
    c.suit:SetText(suit); c.suit:SetTextColor(r, g, b)
  end
end

local labels = {}
-- big text that pops in (grows, settles) and stays until the next deal
local pops, anims = {}, {}
local function pop(key, parent, size)
  local p = pops[key]
  if p then return p end
  p = CreateFrame("Frame", nil, parent)
  p:SetSize(160, 40)
  p:SetFrameLevel(parent:GetFrameLevel() + 30)
  p.t = p:CreateFontString(nil, "OVERLAY")
  p.t:SetFont("Fonts\\FRIZQT__.TTF", size or 18, "THICKOUTLINE")
  p.t:SetPoint("CENTER")
  local ag = p.CreateAnimationGroup and p:CreateAnimationGroup()
  if ag then
    local a1 = ag:CreateAnimation("Scale")
    if a1.SetScaleFrom then a1:SetScaleFrom(0.2, 0.2); a1:SetScaleTo(1.25, 1.25) else a1:SetScale(1.25, 1.25) end
    a1:SetDuration(0.18); a1:SetOrder(1)
    local a2 = ag:CreateAnimation("Scale")
    if a2.SetScaleFrom then a2:SetScaleFrom(1.25, 1.25); a2:SetScaleTo(1, 1) else a2:SetScale(0.8, 0.8) end
    a2:SetDuration(0.12); a2:SetOrder(2)
    anims[p] = ag
  end
  pops[key] = p
  return p
end
local function showPop(p, text, r, g, b, delay)
  p.t:SetText(text); p.t:SetTextColor(r, g, b)
  p:Hide()
  C_Timer.After(delay or 0, function()
    p:Show()
    local ag = anims[p]; if ag then ag:Stop(); ag:Play() end
  end)
end
local RESULT_LOOK = {
  ["Win"] = { "WIN", 0.35, 1, 0.35 }, ["Blackjack!"] = { "BLACKJACK!", 1, 0.84, 0.1 }, ["Push"] = { "PUSH", 0.85, 0.85, 0.85 },
  ["Lose"] = { "LOSE", 1, 0.35, 0.3 }, ["Bust"] = { "BUST", 1, 0.3, 0.25 }, ["Dealer BJ"] = { "DEALER BJ", 1, 0.35, 0.3 },
}
local function label(key, parent, template)
  local fs = labels[key]
  if not fs then fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall"); labels[key] = fs end
  return fs
end

local buttons = {}
local function button(key, text, w, fn, tip, primary)
  local b = GL.flatButton and GL.flatButton(frame, text, w, 22, primary) or CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  if not GL.flatButton then b:SetSize(w, 22); b:SetText(text) end
  b:SetScript("OnClick", fn)
  if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
  b:SetScript("OnEnter", function(self)
    local t = type(tip) == "function" and tip() or tip
    if not t then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(text, 1, 0.82, 0)
    GameTooltip:AddLine(t, 1, 1, 1, true)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  buttons[key] = b
  return b
end

function refresh()
  if not frame or not frame:IsShown() then return end
  local b = bank()
  local used = 0
  local felt = frame.felt
  local function row(cards, x0, y, hideSecond, alpha)
    for i, card in ipairs(cards) do
      used = used + 1
      local c = cardFrame(used)
      c:ClearAllPoints()
      c:SetPoint("TOPLEFT", felt, "TOPLEFT", x0 + (i - 1) * OVERLAP, y)
      c:SetFrameLevel(felt:GetFrameLevel() + 2 + i)
      paint(c, card, hideSecond and i == 2)
      c:SetAlpha(alpha or 1)
      c:Show()
    end
    return (#cards - 1) * OVERLAP + CARD_W
  end
  -- dealer, centered at the top
  local dl = labels.dv
  if not dl then dl = felt:CreateFontString(nil, "OVERLAY"); dl:SetFont("Fonts\\FRIZQT__.TTF", 14, "OUTLINE"); dl:SetTextColor(1, 0.82, 0); labels.dv = dl end
  dl:ClearAllPoints(); dl:SetPoint("TOP", felt, "TOP", 0, -6)
  if G.dealer then
    local w = (#G.dealer - 1) * OVERLAP + CARD_W
    row(G.dealer, (FW - 24 - w) / 2, -24, not G.reveal)
    local dv = G.reveal and value(G.dealer) or value({ G.dealer[1] })
    dl:SetText("Dealer  |cffffffff" .. dv .. (G.reveal and (dv > 21 and "  BUST" or "") or "") .. "|r")
  else
    dl:SetText("Dealer")
  end
  -- your hands across the bottom, spread evenly
  local hands = G.hands or {}
  local n = #hands
  local slotW = n > 0 and math.floor((FW - 24) / n) or 0
  for i, h in ipairs(hands) do
    local w = (#h.cards - 1) * OVERLAP + CARD_W
    local x0 = (i - 1) * slotW + math.max(4, (slotW - w) / 2)
    local active = G.phase == "play" and i == G.cur
    local waiting = G.phase == "play" and not active
    row(h.cards, x0, -138, false, waiting and (h.done and 0.55 or 0.75) or 1)
    local v, soft = value(h.cards)
    local fs = labels["h" .. i]
    if not fs then
      fs = felt:CreateFontString(nil, "OVERLAY")
      fs:SetFont("Fonts\\FRIZQT__.TTF", 13, "OUTLINE")
      fs.bg = felt:CreateTexture(nil, "ARTWORK")
      fs.bg:SetColorTexture(0, 0, 0, 0.55)
      labels["h" .. i] = fs
    end
    fs:ClearAllPoints(); fs:SetPoint("TOP", felt, "TOPLEFT", (i - 1) * slotW + slotW / 2, -138 - CARD_H - 12)
    local res = h.result and ("  |cff" .. ((h.net or 0) > 0 and "66ff66" or (h.net or 0) < 0 and "ff6666" or "cccccc") .. h.result .. "|r")
      or (h.bust and "  |cffff6666BUST|r" or "")
    fs:SetText(("%s%d%s|r  |cffbbbbbbbet|r |cffffd100%d|r%s%s"):format(active and "|cffffd100" or "|cffffffff", v,
      soft and v < 21 and " soft" or "", h.bet, h.doubled and " x2" or "", res))
    fs.bg:ClearAllPoints(); fs.bg:SetPoint("TOPLEFT", fs, "TOPLEFT", -6, 3); fs.bg:SetPoint("BOTTOMRIGHT", fs, "BOTTOMRIGHT", 6, -3)
    fs:Show(); fs.bg:Show()
    -- the hand you're playing: a glowing gold frame and "YOUR TURN" over it
    local hl = labels["hl" .. i]
    if not hl then
      hl = CreateFrame("Frame", nil, felt, "BackdropTemplate")
      if hl.SetBackdrop then
        hl:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 3 })
        hl:SetBackdropColor(1, 0.82, 0, 0.18); hl:SetBackdropBorderColor(1, 0.82, 0, 1)
      end
      hl.turn = hl:CreateFontString(nil, "OVERLAY")
      hl.turn:SetFont("Fonts\\FRIZQT__.TTF", 12, "OUTLINE"); hl.turn:SetPoint("BOTTOM", hl, "TOP", 0, 2)
      hl.turn:SetText("|cffffd100YOUR TURN|r")
      local ag = hl.CreateAnimationGroup and hl:CreateAnimationGroup()
      if ag then
        ag:SetLooping("BOUNCE")
        local a = ag:CreateAnimation("Alpha"); a:SetFromAlpha(1); a:SetToAlpha(0.45); a:SetDuration(0.6)
        anims[hl] = ag
      end
      labels["hl" .. i] = hl
    end
    hl:ClearAllPoints(); hl:SetPoint("TOPLEFT", felt, "TOPLEFT", x0 - 6, -132); hl:SetSize(w + 12, CARD_H + 12)
    hl:SetFrameLevel(felt:GetFrameLevel() + 1)
    hl:SetShown(active)
    local hag = anims[hl]
    if hag then if active then if not hag:IsPlaying() then hag:Play() end else hag:Stop() end end
    -- result pop over each hand when the round ends
    local rp = pop("r" .. i, felt, 18)
    rp:ClearAllPoints(); rp:SetPoint("CENTER", felt, "TOPLEFT", x0 + w / 2, -138 - CARD_H / 2)
    if h.result and G.fresh then
      local look = RESULT_LOOK[h.result] or { h.result, 1, 1, 1 }
      local amt = (h.net or 0) ~= 0 and (("\n%+d"):format(h.net)) or ""
      showPop(rp, look[1] .. amt, look[2], look[3], look[4], (i - 1) * 0.15)
    elseif not h.result then rp:Hide() end
  end
  for i = n + 1, 12 do
    if labels["h" .. i] then labels["h" .. i]:Hide(); labels["h" .. i].bg:Hide() end
    if labels["hl" .. i] then labels["hl" .. i]:Hide() end
    if pops["r" .. i] then pops["r" .. i]:Hide() end
  end
  -- the round's result, big in the middle of the table (and the dealer's bust)
  local banner = pop("banner", felt, 24)
  banner:ClearAllPoints(); banner:SetPoint("CENTER", felt, "CENTER", 0, 8)
  local dbust = pop("dbust", felt, 16)
  dbust:ClearAllPoints(); dbust:SetPoint("LEFT", felt, "TOP", 70, -56)
  if G.phase == "done" and G.fresh then
    local net = G.net or 0
    local d = (#hands - 1) * 0.15 + 0.25
    if net > 0 then
      showPop(banner, ("YOU WIN  +%d"):format(net), 0.35, 1, 0.35, d)
      if net >= 3 * (bank().bet or 25) and PlaySound and SOUNDKIT and SOUNDKIT.UI_QUEST_ROLLING_FORWARD_01 then
        C_Timer.After(d, function() pcall(PlaySound, SOUNDKIT.UI_QUEST_ROLLING_FORWARD_01) end)
      end
    elseif net < 0 then showPop(banner, ("YOU LOSE  %d"):format(net), 1, 0.35, 0.3, d)
    else showPop(banner, "PUSH", 0.85, 0.85, 0.85, d) end
    if value(G.dealer) > 21 then showPop(dbust, "DEALER BUSTS!", 0.35, 1, 0.35, 0) else dbust:Hide() end
    G.fresh = false
  elseif G.phase ~= "done" then
    banner:Hide(); dbust:Hide()
  end
  for i = used + 1, #cardPool do cardPool[i]:Hide() end
  if frame.mark then frame.mark:SetShown(n == 0) end
  local you = label("you", felt)
  you:ClearAllPoints(); you:SetPoint("TOP", felt, "TOP", 0, -150)
  you:SetText(n == 0 and "|cffccccccPick your bet and how many hands, then Deal|r" or "")

  local st = label("status", frame, "GameFontNormal")
  st:ClearAllPoints(); st:SetPoint("BOTTOM", frame, "BOTTOM", 0, 62)
  st:SetText(G.status or (G.phase == "play" and "Hit, stand, double or split?" or ""))
  local ch = label("chips", frame, "GameFontNormal")
  ch:ClearAllPoints(); ch:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -34, -10)
  ch:SetText(("|cffffd100%d|r chips"):format(b.chips))
  local sts = label("stats", frame, "GameFontHighlightSmall")
  sts:ClearAllPoints(); sts:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -26)
  sts:SetText(("|cffc8c8c8best %d  ·  %d rounds  ·  %d blackjacks  ·  shoe: %d of %d cards left|r"):format(b.best, b.hands, b.bj, #shoe, shoeSize))
  local bt = label("bet", frame, "GameFontHighlight")
  bt:ClearAllPoints(); bt:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 72, 42)
  bt:SetText(("Bet |cffffd100%d|r x %d hand%s"):format(b.bet or 25, b.spots, b.spots == 1 and "" or "s"))
  local playing = G.phase == "play"
  buttons.deal:SetEnabled(not playing and b.chips > 0)
  buttons.hit:SetEnabled(playing)
  buttons.stand:SetEnabled(playing)
  buttons.double:SetEnabled(canDouble())
  buttons.split:SetEnabled(canSplit())
  buttons.less:SetEnabled(not playing)
  buttons.more:SetEnabled(not playing)
  for s = 1, 3 do
    local sb = buttons["spot" .. s]
    sb:SetEnabled(not playing)
    if b.spots == s then sb:LockHighlight() else sb:UnlockHighlight() end
  end
  buttons.rebuy:SetShown(not playing and b.chips < BETS[1])
end

local function stepBet(dir)
  local b = bank()
  local cur = b.bet or 25
  local idx = 1
  for i, v in ipairs(BETS) do if v == cur then idx = i end end
  idx = math.max(1, math.min(#BETS, idx + dir))
  b.bet = BETS[idx]
  refresh()
end

local RULES = "6 decks, reshuffled when a quarter is left.\n" ..
  "Dealer stands on all 17s (soft 17 too).\n" ..
  "Blackjack pays 3 to 2. Wins pay 1 to 1. Ties push (you get your bet back).\n" ..
  "Double: on any first two cards (also after a split) - one more card, bet doubled.\n" ..
  "Split: any pair - 10, J, Q and K all pair with each other - up to 4 hands per spot. Split Aces get one card each, and 21 after a split isn't a blackjack.\n" ..
  "The dealer checks for blackjack before you play, so you never lose a double to a dealer blackjack.\n" ..
  "No insurance or surrender.\nPlay 1 to 3 hands at once, each with the same bet.\nChips are play money only."

local function makeFrame()
  frame = CreateFrame("Frame", "GoldLedgerJackFrame", UIParent, "BackdropTemplate")
  frame:SetSize(FW, FH)
  frame:SetPoint("RIGHT", UIParent, "RIGHT", -60, 40)
  frame:SetFrameStrata("MEDIUM")
  frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:SetClampedToScreen(true)
  if GL.skin then GL.skin(frame) elseif frame.SetBackdrop then
    frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
      insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    frame:SetBackdropColor(0.07, 0.055, 0.04, 0.96)
  end
  local title = frame:CreateFontString(nil, "OVERLAY", "GoldLedgerTitleFont")
  title:SetPoint("TOPLEFT", 12, -7)
  title:SetText("Pocket Blackjack")
  local q = CreateFrame("Button", nil, frame)
  q:SetSize(20, 20); q:SetPoint("LEFT", title, "RIGHT", 8, 0)
  local qt = q:CreateFontString(nil, "OVERLAY", "GameFontNormal"); qt:SetAllPoints(); qt:SetText("|cffff8c26(?)|r")
  q:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:AddLine("House rules", 1, 0.82, 0)
    for l in RULES:gmatch("[^\n]+") do GameTooltip:AddLine(l, 1, 1, 1, true) end
    GameTooltip:Show()
  end)
  q:SetScript("OnLeave", function() GameTooltip:Hide() end)
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)
  close:SetScript("OnClick", function() frame:Hide() end)
  tinsert(UISpecialFrames, "GoldLedgerJackFrame")

  -- the felt: green table with a gold rim
  local felt = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  felt:SetPoint("TOPLEFT", 12, -44); felt:SetPoint("TOPRIGHT", -12, -44); felt:SetHeight(248)
  if felt.SetBackdrop then
    felt:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
    felt:SetBackdropColor(0.04, 0.27, 0.13, 1); felt:SetBackdropBorderColor(0.72, 0.56, 0.2, 1)
  end
  local shade = felt:CreateTexture(nil, "BACKGROUND", nil, 1)
  shade:SetPoint("TOPLEFT", 2, -2); shade:SetPoint("BOTTOMRIGHT", -2, 2)
  if shade.SetGradient and CreateColor then
    shade:SetColorTexture(1, 1, 1, 1)
    pcall(shade.SetGradient, shade, "VERTICAL", CreateColor(0, 0, 0, 0.35), CreateColor(0, 0, 0, 0))
  else shade:Hide() end
  local mark = felt:CreateFontString(nil, "BACKGROUND", "GameFontDisable")
  mark:SetPoint("CENTER", 0, -10)
  frame.mark = mark
  mark:SetText("|cff1c5a33BLACKJACK PAYS 3 TO 2  ·  DEALER STANDS ON 17|r")
  frame.felt = felt

  local y = 12
  button("deal", "Deal", 70, deal, "Deal a new round.", true):SetPoint("BOTTOMLEFT", 12, y)
  button("hit", "Hit", 60, hit, "Take another card."):SetPoint("BOTTOMLEFT", 86, y)
  button("stand", "Stand", 64, stand, "Keep this hand."):SetPoint("BOTTOMLEFT", 150, y)
  button("double", "Double", 70, double, function() return whyNotDouble() or "Double your bet and take exactly one more card." end):SetPoint("BOTTOMLEFT", 218, y)
  button("split", "Split", 60, split, function() return whyNotSplit() or "Split your pair into two hands (same bet on each)." end):SetPoint("BOTTOMLEFT", 292, y)
  button("less", "-", 24, function() stepBet(-1) end, "Smaller bet."):SetPoint("BOTTOMLEFT", 12, 38)
  button("more", "+", 24, function() stepBet(1) end, "Bigger bet."):SetPoint("BOTTOMLEFT", 40, 38)
  local hl = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  hl:SetPoint("BOTTOMRIGHT", -150, 43); hl:SetText("Hands:")
  for s = 1, 3 do
    button("spot" .. s, tostring(s), 26, function() bank().spots = s; refresh() end,
      ("Play %d hand%s each round, each with your bet."):format(s, s == 1 and "" or "s")):SetPoint("BOTTOMRIGHT", -12 - (3 - s) * 30 - 40, 38)
  end
  button("rebuy", "Buy back in", 100, function()
    local b = bank()
    b.chips = b.chips + START
    b.rebuys = b.rebuys + 1
    G.status = ("Bought back in (%d time%s)."):format(b.rebuys, b.rebuys == 1 and "" or "s")
    refresh()
  end, "Another 1,000 chips (it's counted)."):SetPoint("BOTTOMRIGHT", -12, y)
  frame:SetScript("OnShow", function() refresh() end)
  frame:Hide()
  if #shoe == 0 then shuffle() end
end

function GL.showJack(show)
  if not frame then makeFrame() end
  if show == false then frame:Hide() return end
  frame:Show()
  refresh()
end

------------------------------------------------------------------------
-- flight paths: open on take-off, close on landing (unless you're mid-hand)
------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
local onTaxi = false
ev:SetScript("OnEvent", function()
  C_Timer.NewTicker(1, function()
    local t = UnitOnTaxi and UnitOnTaxi("player") or false
    if t == onTaxi then return end
    onTaxi = t
    if S().jackTaxi == false then return end
    if t then
      GL.showJack()
    elseif frame and frame:IsShown() and G.phase ~= "play" then
      frame:Hide()
    end
  end)
end)

table.insert(GL.onInit, function()
  if S().jackTaxi == nil then S().jackTaxi = true end
  GL.slash.jack = function(rest)
    rest = (rest or ""):lower()
    if rest == "taxi" then
      S().jackTaxi = not S().jackTaxi
      GL.msg("Blackjack on flight paths " .. (S().jackTaxi and "on" or "off"))
      return
    end
    if frame and frame:IsShown() then frame:Hide() else GL.showJack() end
  end
  GL.slash.blackjack = GL.slash.jack
end)
GL.jackState = G   -- for testing
GL.jackActions = { deal = deal, hit = hit, stand = stand, double = double, split = split, canSplit = canSplit, canDouble = canDouble, value = value }
