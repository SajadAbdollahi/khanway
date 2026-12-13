#!/usr/bin/lua
local json = require("luci.jsonc")

local PROFILES_FILE = "/etc/v2ray-free/profiles.json"
local min_mbps = tonumber(arg[1] or "0.60") or 0.60

local f = io.open(PROFILES_FILE, "r")
if not f then os.exit(0) end
local store = json.parse(f:read("*a") or "{}")
f:close()

if not store or not store.auto_switch or type(store.profiles) ~= "table" or #store.profiles < 2 then
    os.exit(0)
end

local function test_profile(id)
    local body = json.stringify({ id = id })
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

local active_id = store.active_id
local cur_mbps = 0
if active_id then
    cur_mbps = test_profile(active_id)
    if cur_mbps < min_mbps then
        -- Confirm once after 5s to avoid switching on a brief hiccup
        os.execute("sleep 5")
        local confirm_mbps = test_profile(active_id)
        if confirm_mbps > cur_mbps then cur_mbps = confirm_mbps end
    end
end

if cur_mbps >= min_mbps then
    os.exit(0)
end

print(string.format("Active %s degraded (%.2f Mbps < %.2f Mbps), silently checking top Public nodes...",
    tostring(active_id), cur_mbps, min_mbps))

-- Prioritize previously-working Public nodes first, then untested, then others (cap at 5 checks)
local cands = {}
for _, pr in ipairs(store.profiles) do
    if pr.enabled and not pr.special and pr.id ~= active_id then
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
    -- Stop early as soon as we find a fast working node (>= 1.5 Mbps)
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
    print(string.format("Silently switched to %s (%.2f Mbps)", tostring(best_name), best_mbps))
else
    print("No faster Public node available right now.")
end
