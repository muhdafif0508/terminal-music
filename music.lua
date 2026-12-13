-- Helper loaded by the PowerShell `play` command (music.ps1).
-- Keeps the play history, extends the queue in radio mode, runs the sleep
-- timer (with a fade out), toggles the bass boost, remembers the volume and
-- shows a toast when a song starts. State is published under
-- user-data/music/* so the status line and `now` can show it.

local options = { dir = '', radio = 'no', notify = 'yes', toast = '' }
require('mp.options').read_options(options, 'music')

local radio = options.radio == 'yes'
local notify = options.notify == 'yes'
local radio_done_for = nil   -- video id the last radio Mix was fetched for
local titles = {}            -- video id -> title, for radio songs
local radio_entries = {}     -- playlist entry ids that radio added
local bass = false
local sleep_at = nil
local sleep_timer = nil
local fade_from = nil        -- volume before the timer fade started

local function path_in_dir(name)
    if options.dir == '' then return nil end
    return options.dir .. '\\' .. name
end

-- Off is stored as "not set", because the status line's ${?...} treats a
-- false user-data value as present.
local function flag(name, value)
    if value then
        mp.set_property_native('user-data/music/' .. name, value)
    else
        mp.del_property('user-data/music/' .. name)
    end
end

local function video_id(url)
    if not url then return nil end
    return url:match('[?&]v=([%w_-]+)') or url:match('youtu%.be/([%w_-]+)')
end

local function log_history(title, url)
    local file = path_in_dir('history.tsv')
    if not file or not url then return end
    local f = io.open(file, 'a')
    if not f then return end
    f:write(os.date('%Y-%m-%d %H:%M'), '\t', (title:gsub('[\t\r\n]', ' ')), '\t', url, '\n')
    f:close()
end

local function show_toast(title)
    if not notify or options.toast == '' then return end
    mp.command_native_async({
        name = 'subprocess',
        playback_only = false,
        args = { 'powershell', '-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden',
                 '-ExecutionPolicy', 'Bypass', '-File', options.toast, '-Title', title },
    }, function() end)
end

-- When the last song in the list starts, append the songs from YouTube's
-- Mix for it, leaving out ones already in the list.
local function extend_radio()
    if not radio or mp.get_property('loop-playlist') ~= 'no' then return end
    local id = video_id(mp.get_property('path'))
    if not id or id == radio_done_for then return end
    local pos = mp.get_property_number('playlist-pos', 0)
    local count = mp.get_property_number('playlist-count', 0)
    if pos ~= count - 1 then return end
    radio_done_for = id

    mp.command_native_async({
        name = 'subprocess',
        capture_stdout = true,
        playback_only = false,
        args = { 'yt-dlp', '--encoding', 'utf-8', '--flat-playlist', '--print', '%(url)s\t%(title)s',
                 '--playlist-items', '2:26',
                 'https://www.youtube.com/watch?v=' .. id .. '&list=RD' .. id },
    }, function(ok, res)
        if not radio then return end   -- turned off while the Mix was loading
        if not ok or not res or res.status ~= 0 then
            mp.msg.error('radio: could not load similar songs')
            return
        end
        local have = {}
        for _, e in ipairs(mp.get_property_native('playlist', {})) do
            local v = video_id(e.filename)
            if v then have[v] = true end
        end
        for line in res.stdout:gmatch('[^\r\n]+') do
            local url, title = line:match('^([^\t]+)\t?(.*)$')
            local v = video_id(url)
            if v and not have[v] then
                have[v] = true
                if title and title ~= '' then titles[v] = title end
                local added = mp.command_native({ 'loadfile', url, 'append' })
                if added and added.playlist_entry_id then
                    radio_entries[added.playlist_entry_id] = true
                end
            end
        end
        -- Radio songs have no title until they load, so `queue` reads them from here.
        mp.set_property_native('user-data/music/titles', titles)
    end)
end

mp.register_event('file-loaded', function()
    local url = mp.get_property('path')
    local title = mp.get_property('media-title') or url
    log_history(title, url)
    show_toast(title)
    extend_radio()
end)

-- Remember the volume for next time (the level from before a fade out).
mp.register_event('shutdown', function()
    local file = path_in_dir('volume.txt')
    if not file then return end
    local f = io.open(file, 'w')
    if not f then return end
    f:write(tostring(math.floor((fade_from or mp.get_property_number('volume', 100)) + 0.5)))
    f:close()
end)

-- Takes the radio songs that haven't played yet back out of the queue.
-- Songs you added yourself, and the one playing now, stay.
local function remove_radio_songs()
    local pos = mp.get_property_number('playlist-pos', -1)
    local list = mp.get_property_native('playlist', {})
    for i = #list, 1, -1 do
        local index = i - 1
        if index > pos and radio_entries[list[i].id] then
            mp.commandv('playlist-remove', tostring(index))
        end
    end
    radio_entries = {}
    radio_done_for = nil
end

mp.register_script_message('music-radio', function(state)
    if state == 'on' then
        radio = true
    elseif state == 'off' then
        radio = false
    else
        radio = not radio
    end
    flag('radio', radio)
    if radio then extend_radio() else remove_radio_songs() end
end)

mp.register_script_message('music-notify', function(state)
    notify = state == 'on'
end)

mp.register_script_message('music-bass', function()
    bass = not bass
    if bass then
        mp.commandv('af', 'add', '@bass:lavfi=[bass=g=6]')
    else
        mp.commandv('af', 'remove', '@bass')
    end
    flag('bass', bass)
end)

local function show_timer()
    if sleep_at then
        flag('timer', math.max(1, math.ceil((sleep_at - os.time()) / 60)) .. 'm')
    else
        flag('timer', false)
    end
end

-- Lower the volume over 10 seconds, then quit.
local function fade_out_and_quit()
    fade_from = mp.get_property_number('volume', 100)
    local steps, step = 20, 0
    local fade
    fade = mp.add_periodic_timer(0.5, function()
        step = step + 1
        mp.set_property_number('volume', fade_from * (1 - step / steps))
        if step >= steps then
            fade:kill()
            mp.command('quit')
        end
    end)
end

mp.register_script_message('music-timer', function(minutes)
    if sleep_timer then sleep_timer:kill() end
    sleep_timer, sleep_at = nil, nil
    local n = tonumber(minutes)
    if n and n > 0 then
        sleep_at = os.time() + n * 60
        sleep_timer = mp.add_timeout(math.max(0, n * 60 - 10), fade_out_and_quit)
    end
    show_timer()
end)

mp.add_periodic_timer(15, show_timer)
flag('radio', radio)
flag('bass', false)
flag('timer', false)
