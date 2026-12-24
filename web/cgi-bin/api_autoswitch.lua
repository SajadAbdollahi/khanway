#!/usr/bin/lua
local json = require("luci.jsonc")

local PROFILES_FILE = "/etc/v2ray-free/profiles.json"
local DIRECT_FB_FILE = "/tmp/free_direct_fallback"
local min_mbps = tonumber(arg[1] or "0.60") or 0.60

local f = io.open(PROFILES_FILE, "r")
if not f then os.exit(0) end
local store = json.parse(f:read("*a") or "{}")
f:close()

if not store or not store.auto_switch or type(store.profiles) ~= "table" or #store.profiles < 1 then
    os.exit(0)
end

-- Build set of disabled subscription IDs so disabled subs are NEVER tested or switched to
local disabled_subs = {}
for _, sb in ipairs(store.subscriptions or {}) do
    if sb.enabled == false then disabled_subs[sb.id] = true end
end

local function is_eligible(pr)
    if not pr or not pr.enabled or pr.special then return false end
    if pr.sub_id and disabled_subs[pr.sub_id] then return false end
    return true
end

local function file_exists(p)
    local fh = io.open(p, "r")
    if fh then fh:close(); return true end
    return false
end

local function test_profile(id)
    -- Use quick=true (400KB) to avoid burning user VPN quota on periodic health checks
    local body = json.stringify({ id = id, quick = true })
    local cmd = string.format(
        "curl -fsS --max-time 14 -H 'Content-Type: application/json' -d '%s' 'http://127.0.0.1:8888/cgi-bin/api?action=test' 2>/dev/null",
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

local cur_mbps = 0
if not in_direct_fb and active_prof and not (active_prof.sub_id and disabled_subs[active_prof.sub_id]) then
    cur_mbps = test_profile(active_id)
    if cur_mbps < min_mbps then
        os.execute("sleep 5")
        local confirm_mbps = test_profile(active_id)
        if confirm_mbps > cur_mbps then cur_mbps = confirm_mbps end
    end
    if cur_mbps >= min_mbps then
        os.exit(0)
    end
end

if in_direct_fb then
    print("Currently in Direct Fallback mode -> checking if any Public VPN node is back online...")
else
    print(string.format("Active %s degraded or dead (%.2f Mbps < %.2f Mbps), checking top eligible Public nodes...",
        tostring(active_id), cur_mbps, min_mbps))
end

local cands = {}
for _, pr in ipairs(store.profiles) do
    if is_eligible(pr) and (in_direct_fb or pr.id ~= active_id) then
        local rank = 2
        if pr.last_test and pr.last_test.ok then
            rank = 3 + (tonumber(pr.last_test.speed_mbps) or 0)
        elseif not pr.last_test then
            rank = 2
        else
            rank = 1
        end
        table.insert(cands, { id = pr.id, name = pr.name, rank = rank })
    end
end
table.sort(cands, function(a, b) return a.rank > b.rank end)

local best_id, best_name, best_mbps = nil, nil, cur_mbps
local max_checks = math.min(#cands, 5)
for i = 1, max_checks do
    local c = cands[i]
    local spd = test_profile(c.id)
    if spd > best_mbps then
        best_mbps = spd
        best_id = c.id
        best_name = c.name
    end
    if spd >= 1.5 then
        break
    end
end

if best_id and best_mbps > cur_mbps then
    local body = json.stringify({ id = best_id })
    os.execute(string.format(
        "curl -fsS --max-time 15 -H 'Content-Type: application/json' -d '%s' 'http://127.0.0.1:8888/cgi-bin/api?action=activate' >/dev/null 2>&1",
        body:gsub("'", "'\\''")
    ))
    print(string.format("Silently switched to %s (%.2f Mbps)%s", tostring(best_name), best_mbps, in_direct_fb and " (exited Direct Fallback)" or ""))
elseif cur_mbps <= 0 and best_mbps <= 0 and allow_direct_fb then
    if not in_direct_fb then
        os.execute("curl -fsS --max-time 15 -H 'Content-Type: application/json' -d '{\"cmd\":\"direct_fallback_enter\"}' 'http://127.0.0.1:8888/cgi-bin/api?action=service' >/dev/null 2>&1")
        print("All tested VPN nodes have no ping -> switched to Direct Fallback (all traffic direct + local DNS)")
    else
        print("All VPN nodes still unreachable -> staying in Direct Fallback mode")
    end
else
    print("No faster eligible Public node available right now.")
end
