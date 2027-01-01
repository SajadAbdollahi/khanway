#!/usr/bin/lua
local json = require("luci.jsonc")

local PROFILES_FILE = "/etc/v2ray-free/profiles.json"
local DIRECT_FB_FILE = "/tmp/free_direct_fallback"
local LAST_SWITCH_FILE = "/tmp/free_last_switch_ts"
local min_mbps = tonumber(arg[1] or "1.00") or 1.00
local max_ttfb = 2500 -- ms
local SWITCH_COOLDOWN_SEC = 300 -- 5 min cooldown after switching to prevent Xray restart flaps

local f = io.open(PROFILES_FILE, "r")
if not f then os.exit(0) end
local store = json.parse(f:read("*a") or "{}")
f:close()

if not store or not store.auto_switch or type(store.profiles) ~= "table" or #store.profiles < 1 then
    os.exit(0)
end
if store.emergency_mode and store.emergency_mode ~= "off" then
    os.exit(0)
end

local disabled_subs = {}
for _, sb in ipairs(store.subscriptions or {}) do
    if sb.enabled == false then disabled_subs[sb.id] = true end
end

local function is_eligible(pr)
    if not pr or not pr.enabled or pr.special then return false end
    if pr.sub_id and disabled_subs[pr.sub_id] then return false end
    return true
end

local function read_num(p)
    local fh = io.open(p, "r")
    if not fh then return nil end
    local v = tonumber((fh:read("*a") or ""):match("(%d+)"))
    fh:close()
    return v
end

local function file_exists(p)
    local fh = io.open(p, "r")
    if fh then fh:close(); return true end
    return false
end

-- Check live throughput on br-free: if users are already streaming/downloading fast (>= 1.2 Mbps),
-- do NOT run a competing speedtest or restart Xray mid-stream!
local function live_free_mbps()
    local b1 = read_num("/sys/class/net/br-free/statistics/tx_bytes")
    if not b1 then return 0 end
    os.execute("sleep 2")
    local b2 = read_num("/sys/class/net/br-free/statistics/tx_bytes") or b1
    if b2 <= b1 then return 0 end
    return ((b2 - b1) * 8) / (2 * 1000000)
end

local function quality_score(mbps, ttfb)
    if mbps <= 0 then return 0 end
    local lat_sec = math.max((ttfb or 2000) / 1000, 0.35)
    return mbps / math.sqrt(lat_sec)
end

local function test_profile(id)
    local body = json.stringify({ id = id, quick = true })
    local cmd = string.format(
        "curl -fsS --max-time 12 -H 'Content-Type: application/json' -d '%s' 'http://127.0.0.1:8888/cgi-bin/api?action=test' 2>/dev/null",
        body:gsub("'", "'\\''")
    )
    local p = io.popen(cmd)
    local raw = p:read("*a") or ""
    p:close()
    local res = json.parse(raw)
    if res and res.ok then
        return tonumber(res.speed_mbps) or 0, tonumber(res.ttfb_ms) or 9999
    end
    return 0, 9999
end

local in_direct_fb = file_exists(DIRECT_FB_FILE)
local allow_direct_fb = (store.direct_fallback ~= false)
local active_id = store.active_id
local active_prof = nil
for _, pr in ipairs(store.profiles) do
    if pr.id == active_id then active_prof = pr break end
end

local cur_eligible = (active_prof ~= nil) and is_eligible(active_prof)

-- Tiny 0-bandwidth liveness probe through the live Xray SOCKS5 port (catches dead VPN even when br-free has direct traffic)
local function live_vpn_alive()
    local p = io.popen("curl -sS --connect-timeout 3 --max-time 4 -x socks5h://127.0.0.1:10808 -o /dev/null -w '%{http_code}' 'https://www.gstatic.com/generate_204' 2>/dev/null")
    local code = p and (p:read("*a") or ""):gsub("%s+", "") or ""
    if p then p:close() end
    return (code == "204" or code == "200")
end

-- If already healthy and actively delivering >= 1.2 Mbps to Wi-Fi clients AND live VPN actually responds, skip check!
if not in_direct_fb and cur_eligible and live_free_mbps() >= 1.2 and live_vpn_alive() then
    os.exit(0)
end

local cur_mbps, cur_ttfb = 0, 9999
if not in_direct_fb and cur_eligible then
    cur_mbps, cur_ttfb = test_profile(active_id)
    local degraded = (cur_mbps < min_mbps) or (cur_ttfb > max_ttfb)
    if degraded then
        os.execute("sleep 4")
        local c2_mbps, c2_ttfb = test_profile(active_id)
        if quality_score(c2_mbps, c2_ttfb) > quality_score(cur_mbps, cur_ttfb) then
            cur_mbps, cur_ttfb = c2_mbps, c2_ttfb
        end
    end
    if cur_mbps >= min_mbps and cur_ttfb <= max_ttfb then
        os.exit(0)
    end
    -- Respect 5-minute cooldown if current node is still alive (>= 0.25 Mbps)
    local last_sw = read_num(LAST_SWITCH_FILE) or 0
    if cur_mbps >= 0.25 and (os.time() - last_sw) < SWITCH_COOLDOWN_SEC then
        os.exit(0)
    end
end

local cur_score = quality_score(cur_mbps, cur_ttfb)
if in_direct_fb then
    print("Currently in Direct Fallback mode -> checking if any Public VPN node is back online...")
elseif not cur_eligible then
    print("No valid active Public node -> selecting fastest low-ping node...")
else
    print(string.format("Active %s sluggish (%.2f Mbps, %dms), checking eligible Public nodes...",
        tostring(active_prof and active_prof.name or active_id), cur_mbps, cur_ttfb))
end

local cands = {}
for _, pr in ipairs(store.profiles) do
    if is_eligible(pr) and (in_direct_fb or not cur_eligible or pr.id ~= active_id) then
        local rank = 10
        if pr.last_test and pr.last_test.ok then
            rank = 100 + quality_score(tonumber(pr.last_test.speed_mbps) or 0, tonumber(pr.last_test.ttfb_ms) or 2000)
        elseif not pr.last_test then
            rank = 50
        else
            rank = 1
        end
        table.insert(cands, { id = pr.id, name = pr.name, rank = rank })
    end
end
table.sort(cands, function(a, b) return a.rank > b.rank end)

local best_id, best_name, best_mbps, best_ttfb, best_score = nil, nil, cur_mbps, cur_ttfb, cur_score
local max_checks = math.min(#cands, 10)
local USABLE_MIN_MBPS = 0.25
for i = 1, max_checks do
    local c = cands[i]
    local spd, ttfb = test_profile(c.id)
    local sc = quality_score(spd, ttfb)
    if spd >= USABLE_MIN_MBPS and sc > best_score then
        best_score = sc
        best_mbps = spd
        best_ttfb = ttfb
        best_id = c.id
        best_name = c.name
    end
    if spd >= 4.0 and ttfb <= 1500 then
        break
    end
end

local need_gain = (cur_mbps < USABLE_MIN_MBPS) and 1.0 or 1.4
if best_id and best_mbps >= USABLE_MIN_MBPS and best_score >= (cur_score * need_gain) then
    local body = json.stringify({ id = best_id })
    os.execute(string.format(
        "curl -fsS --max-time 15 -H 'Content-Type: application/json' -d '%s' 'http://127.0.0.1:8888/cgi-bin/api?action=activate' >/dev/null 2>&1",
        body:gsub("'", "'\\''")
    ))
    local wf = io.open(LAST_SWITCH_FILE, "w"); if wf then wf:write(tostring(os.time())); wf:close() end
    print(string.format("Silently switched to %s (%.2f Mbps, %dms)%s",
        tostring(best_name), best_mbps, best_ttfb, in_direct_fb and " (exited Direct Fallback)" or ""))
elseif cur_mbps < USABLE_MIN_MBPS and best_mbps < USABLE_MIN_MBPS and allow_direct_fb then
    if not in_direct_fb then
        os.execute("curl -fsS --max-time 15 -H 'Content-Type: application/json' -d '{\"cmd\":\"direct_fallback_enter\"}' 'http://127.0.0.1:8888/cgi-bin/api?action=service' >/dev/null 2>&1")
        local wf = io.open(LAST_SWITCH_FILE, "w"); if wf then wf:write(tostring(os.time())); wf:close() end
        print(string.format("No usable VPN node (>= %.2f Mbps) -> switched to Direct Fallback (all traffic direct + local DNS)", USABLE_MIN_MBPS))
    else
        print("All VPN nodes still unreachable/frozen -> staying in Direct Fallback mode")
    end
else
    print("Keeping current node (no significantly better Public node available).")
end
