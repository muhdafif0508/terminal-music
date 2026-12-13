# Music shortcuts: play YouTube audio in the terminal with mpv + yt-dlp.
#
# Playing
#   play <saved name | search words | url>[, <more>...] [-Shuffle] [-Loop] [-Radio] [-Background]
#   play again                 replay the last song
#   search <words> [-Queue] [-Radio] [-Background]   pick from the top 5 results
#   queue <song>[, <more>...]  add to the end of what's playing
#   queue                      show the whole list, radio songs included
#   jump <number>              play that number from the list
#
# Full-screen UI
#   player                     queue, search, lyrics and controls on one screen
#
# Controls (work from any window; media keys work too)
#   pause | next | prev | stop
#   skip [seconds] | back [seconds]
#   vol [70 | +10 | -10]       the volume is remembered for next time
#   now                        current song, queue and modes
#   lyrics [song name]         lyrics for the current song, or any song
#   loop [all | song | off]
#   radio [on | off]           keep going with similar songs when the list ends
#   timer <minutes | off>      fade out and stop after a while
#   bass                       toggle bass boost
#   notify [on | off]          toast when a new song starts
#
# Saved music
#   save <mix>                 add the current song to a mix
#   music add <name> <url>     save a link (playlist or song)
#   music import <name> <url>  copy a public YouTube playlist into a mix
#   music list | music show <mix> | music export <name>
#   music rename <old> <new>
#   music remove <name> [song number]
#   music history [count] | music stats

$MusicDir = Join-Path $HOME '.music'
$MusicFile = Join-Path $MusicDir 'playlists.json'
$MusicHistory = Join-Path $MusicDir 'history.tsv'
$MusicSettings = Join-Path $MusicDir 'settings.json'
$MusicScript = Join-Path $PSScriptRoot 'music.lua'
$MusicToast = Join-Path $PSScriptRoot 'music-toast.ps1'
$MusicPipe = 'mpv-music'

# ---------- saved links and mixes ----------

function Get-MusicList {
    $list = [ordered]@{}
    if (Test-Path $MusicFile) {
        $data = Get-Content $MusicFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($data) {
            foreach ($p in $data.PSObject.Properties) { $list[$p.Name] = $p.Value }
        }
    }
    $list
}

function Save-MusicList($list) {
    $dir = Split-Path $MusicFile
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
    [pscustomobject]$list | ConvertTo-Json -Depth 5 | Set-Content $MusicFile -Encoding UTF8
}

function Get-MusicSettings {
    $s = @{ notify = $true }
    if (Test-Path $MusicSettings) {
        $data = Get-Content $MusicSettings -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $data.PSObject.Properties) { $s[$p.Name] = $p.Value }
    }
    $s
}

function Set-MusicSetting([string]$Name, $Value) {
    $s = Get-MusicSettings
    $s[$Name] = $Value
    if (-not (Test-Path $MusicDir)) { New-Item -ItemType Directory -Path $MusicDir | Out-Null }
    [pscustomobject]$s | ConvertTo-Json | Set-Content $MusicSettings -Encoding UTF8
}

# Runs yt-dlp and reads its output as UTF-8, so non-English titles survive.
function Invoke-YtDlp([string[]]$Arguments) {
    $old = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        yt-dlp --encoding utf-8 @Arguments 2>$null
    } finally {
        [Console]::OutputEncoding = $old
    }
}

function Get-MusicHistory {
    if (-not (Test-Path $MusicHistory)) { return }
    Get-Content $MusicHistory -Encoding UTF8 | ForEach-Object {
        $f = $_ -split "`t"
        if ($f.Count -ge 3) { [pscustomobject]@{ Time = $f[0]; Title = $f[1]; Url = $f[2] } }
    }
}

# Turns "song a, song b" into a list of things mpv can open.
# PowerShell hands an unquoted "a, b" over as an array, so arrays mark the
# comma boundaries too.
function Resolve-MusicTargets($Query) {
    $text = ($Query | ForEach-Object { @($_) -join ',' }) -join ' '
    $list = Get-MusicList
    foreach ($song in ($text -split ',')) {
        $song = $song.Trim()
        if (-not $song) { continue }
        if ($list.Contains($song)) {
            $value = $list[$song]
            if ($value -is [string]) {
                Write-Host "Saved: $song"
                $value
            } else {
                $songs = @($value)
                Write-Host "Mix: $song ($($songs.Count) songs)"
                $songs | ForEach-Object { $_.url }
            }
        } elseif ($song -eq 'again') {
            $last = Get-MusicHistory | Select-Object -Last 1
            if ($last) {
                Write-Host "Again: $($last.Title)"
                $last.Url
            } else {
                Write-Host 'No history yet.'
            }
        } elseif ($song -match '^https?://') {
            $song
        } else {
            Write-Host "Search: $song"
            "ytdl://ytsearch:$song"
        }
    }
}

# ---------- talking to mpv ----------

# Sends commands to the mpv that `play` started and returns mpv's replies,
# or nothing when no music is playing.
function Test-MusicPlaying {
    [System.IO.Directory]::GetFiles('\\.\pipe\') -contains "\\.\pipe\$MusicPipe"
}

function Invoke-Music($Commands, [switch]$Quiet) {
    if (-not (Test-MusicPlaying)) {
        if (-not $Quiet) { Write-Host 'Nothing is playing. Start something with play first.' }
        return
    }
    $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', $MusicPipe, [System.IO.Pipes.PipeDirection]::InOut)
    try {
        # The player exists, so wait a little longer: mpv can be slow to
        # open a new pipe instance while it is busy loading a song.
        $pipe.Connect(5000)
    } catch {
        if (-not $Quiet) { Write-Host 'Nothing is playing. Start something with play first.' }
        $pipe.Dispose()
        return
    }
    $replies = New-Object System.Collections.ArrayList
    try {
        $writer = New-Object System.IO.StreamWriter($pipe)
        $writer.AutoFlush = $true
        $reader = New-Object System.IO.StreamReader($pipe, [System.Text.Encoding]::UTF8)
        foreach ($c in $Commands) {
            $writer.WriteLine((@{ command = $c } | ConvertTo-Json -Compress))
            # Skip event lines until mpv answers this command.
            do { $line = $reader.ReadLine() } while ($line -and $line -notmatch '"request_id"')
            if (-not $line) {
                # mpv closed the pipe, which is what `quit` does.
                [void]$replies.Add([pscustomobject]@{ error = 'success'; data = $null })
                break
            }
            $reply = $line | ConvertFrom-Json
            if ($reply.error -ne 'success' -and -not $Quiet) { Write-Host "mpv: $($reply.error)" }
            [void]$replies.Add($reply)
        }
    } finally {
        $pipe.Dispose()
    }
    , $replies.ToArray()
}

function Get-MusicProperty([string[]]$Names) {
    $replies = Invoke-Music @($Names | ForEach-Object { , @('get_property', $_) }) -Quiet
    if (-not $replies) { return }
    $props = @{}
    for ($i = 0; $i -lt $Names.Count; $i++) { $props[$Names[$i]] = $replies[$i].data }
    $props
}

function Send-MusicScript([string[]]$Message) {
    [bool](Invoke-Music @(, (@('script-message-to', 'music') + $Message)))
}

function Format-MusicTime($Seconds) {
    if ($null -eq $Seconds) { return '--:--' }
    $t = [TimeSpan]::FromSeconds([math]::Floor($Seconds))
    if ($t.Hours) { $t.ToString('h\:mm\:ss') } else { $t.ToString('m\:ss') }
}

# ---------- playing ----------

function play {
    param(
        [Parameter(ValueFromRemainingArguments = $true)][object[]]$Query,
        [switch]$Shuffle,
        [switch]$Loop,
        [switch]$Radio,
        [switch]$Background
    )
    if (-not $Query) { music list; return }
    $targets = @(Resolve-MusicTargets $Query)
    if (-not $targets) { return }

    # Only one player at a time: stop whatever is already playing.
    # Wait for its pipe to go away, or the new player can't open its own.
    if (Invoke-Music @(, @('quit')) -Quiet) {
        for ($i = 0; $i -lt 30 -and (Test-MusicPlaying); $i++) { Start-Sleep -Milliseconds 100 }
    }

    if (-not (Test-Path $MusicDir)) { New-Item -ItemType Directory -Path $MusicDir | Out-Null }
    $settings = Get-MusicSettings
    $volumeFile = Join-Path $MusicDir 'volume.txt'
    $volume = if (Test-Path $volumeFile) { (Get-Content $volumeFile -Raw).Trim() } else { '' }

    # Hide mpv's track/format dump and show one clean status line instead.
    $status = '${?pause==yes:[paused] }${?loop-file==inf:[loop song] }' +
              '${?loop-playlist==inf:[loop all] }${?user-data/music/radio:[radio] }' +
              '${?user-data/music/bass:[bass] }${?user-data/music/timer:[stop in ${user-data/music/timer}] }' +
              '${media-title}  ${time-pos} / ${duration}' +
              '${!playlist-count==1:  [${playlist-pos-1}/${playlist-count}]}'
    $opts = @(
        '--no-video',
        '--ytdl-format=bestaudio/best',
        '--msg-level=all=error,statusline=status',
        "--term-status-msg=$status",
        "--input-ipc-server=\\.\pipe\$MusicPipe",
        "--script=$MusicScript",
        ("--script-opts=music-dir=$MusicDir,music-toast=$MusicToast," +
         "music-radio=$(if ($Radio) { 'yes' } else { 'no' }),music-notify=$(if ($settings.notify) { 'yes' } else { 'no' })")
    )
    if ($volume -match '^\d+$') { $opts += "--volume=$volume" }
    if ($Shuffle) { $opts += '--shuffle' }
    if ($Loop) { $opts += '--loop-playlist=inf' }

    if ($Background) {
        $mpv = (Get-Command mpv -CommandType Application | Select-Object -First 1).Source
        $quoted = ($opts + $targets) | ForEach-Object { '"' + $_ + '"' }
        Start-Process $mpv -ArgumentList $quoted -WindowStyle Hidden
        Write-Host 'Playing in the background. Use now / pause / next / stop.'
    } else {
        mpv @opts @targets
    }
}

function queue {
    param([Parameter(ValueFromRemainingArguments = $true)][object[]]$Query)
    if (-not $Query) { Show-MusicQueue; return }
    $targets = @(Resolve-MusicTargets $Query)
    if (-not $targets) { return }
    $commands = @(foreach ($t in $targets) { , @('loadfile', $t, 'append-play') })
    if (Invoke-Music $commands) { Write-Host "Queued $($targets.Count) song(s)." }
}

# Shows the top 5 YouTube results and plays (or queues) the one you pick.
function search {
    param(
        [Parameter(ValueFromRemainingArguments = $true)][object[]]$Words,
        [switch]$Queue,
        [switch]$Radio,
        [switch]$Background
    )
    $q = ($Words | ForEach-Object { @($_) -join ', ' }) -join ' '
    if (-not $q) { Write-Host 'Usage: search <words> [-Queue]'; return }
    Write-Host "Searching: $q"
    $results = @(Invoke-YtDlp @('--flat-playlist', '--print', "%(id)s`t%(title)s`t%(duration_string)s`t%(channel)s", "ytsearch5:$q") |
        ForEach-Object {
            $f = $_ -split "`t"
            if ($f.Count -ge 4) { [pscustomobject]@{ Id = $f[0]; Title = $f[1]; Length = $f[2]; Channel = $f[3] } }
        })
    if (-not $results) { Write-Host 'No results.'; return }

    for ($i = 0; $i -lt $results.Count; $i++) {
        $r = $results[$i]
        Write-Host ("  {0}. {1}  [{2}]  {3}" -f ($i + 1), $r.Title, $r.Length, $r.Channel)
    }
    $pick = Read-Host "Pick 1-$($results.Count) (Enter to cancel)"
    if ($pick -notmatch '^\d+$' -or [int]$pick -lt 1 -or [int]$pick -gt $results.Count) { return }
    $url = "https://www.youtube.com/watch?v=$($results[[int]$pick - 1].Id)"
    if ($Queue) { queue $url } else { play $url -Radio:$Radio -Background:$Background }
}

# ---------- controls ----------

function skip {
    param([int]$Seconds = 30)
    if (Invoke-Music @(, @('seek', "$Seconds", 'relative'))) { Write-Host "Forward $Seconds s." }
}

function back {
    param([int]$Seconds = 30)
    if (Invoke-Music @(, @('seek', "-$Seconds", 'relative'))) { Write-Host "Back $Seconds s." }
}

function notify {
    param([ValidateSet('on', 'off')][string]$State)
    if (-not $State) { $State = if ((Get-MusicSettings).notify) { 'off' } else { 'on' } }
    Set-MusicSetting 'notify' ($State -eq 'on')
    $null = Invoke-Music @(, @('script-message-to', 'music', 'music-notify', $State)) -Quiet
    Write-Host "Notifications: $State"
}

# Lowercase words without accents, for comparing titles.
function Get-MusicWords([string]$Text) {
    $plain = $Text.ToLowerInvariant().Normalize([System.Text.NormalizationForm]::FormD) -replace '\p{Mn}', ''
    @([regex]::Matches($plain, '[\p{L}\p{N}]+') | ForEach-Object { $_.Value })
}

# Turns a video title into a search for the song, e.g.
# "Ungu - Percaya Padaku | Official Music Video" -> "Ungu - Percaya Padaku".
# Brackets are only dropped when they hold video noise, so a title like
# "Ernie zakri (jangan marah)" keeps the song name.
function Get-MusicSongQuery([string]$Title) {
    $noise = '(?i)\b(official|oficial|music|video|audio|áudio|lyrics?|lirik|letra|lyrical|mv|m/v|hd|hq|4k|visuali[sz]er|explicit|clip|ost|soundtrack|feat|ft|prod|remaster(ed)?|throwback)\b'
    $clean = $Title -replace '\[[^\]]*\]', ' ' -replace '#\S+', ' '
    $clean = [regex]::Replace($clean, '\(([^)]*)\)', { param($m) if ($m.Groups[1].Value -match $noise) { ' ' } else { ' ' + $m.Groups[1].Value + ' ' } })
    # "Song | Official Music Video": keep the first part, drop noisy extra parts.
    $parts = @($clean -split '\s+\|\s+')
    $clean = (@($parts[0]) + @($parts | Select-Object -Skip 1 | Where-Object { $_ -notmatch $noise })) -join ' '
    $clean = $clean -replace '(?i)\s(ft|feat)\.?\s[^-|]*', ' '
    # Noise outside brackets, like "... Official Music Video".
    $clean = $clean -replace '(?i)\b(official|oficial)(\s+(music|lyric|audio|áudio))?(\s+(video|audio|áudio|mv))?\b', ' '
    $clean = $clean -replace '(?i)(\s+(music|lyrics?|video|audio|mv|hd|4k))+\s*$', ''
    $clean = $clean -replace "[^\p{L}\p{N}\s&'-]", ' '
    ($clean -replace '\s+', ' ').Trim(' ', '-')
}

# Lyrics from lrclib.net (free, no account). Every result is checked
# against the title (and the song's length when known), so it says "not
# found" instead of showing another song's lyrics. Returns an object with
# Heading and Text, or a string saying why there are none.
function Get-MusicLyrics([string]$Title, [double]$Duration = 0, [string]$Uploader = '') {
    $query = Get-MusicSongQuery $Title
    if (-not $query) { return "No lyrics found for: $Title" }

    $searches = @("q=$([uri]::EscapeDataString(($query -replace '\s+-\s+', ' ')))")
    if ($query -match '^(.+?)\s+-\s+(.+)$') {
        $searches += "artist_name=$([uri]::EscapeDataString($Matches[1]))&track_name=$([uri]::EscapeDataString($Matches[2]))"
        $searches += "artist_name=$([uri]::EscapeDataString($Matches[2]))&track_name=$([uri]::EscapeDataString($Matches[1]))"
    }

    $candidates = @{}
    try {
        foreach ($s in $searches) {
            $resp = Invoke-WebRequest "https://lrclib.net/api/search?$s" -UseBasicParsing -UserAgent 'terminal-music-player'
            $json = [System.Text.Encoding]::UTF8.GetString($resp.RawContentStream.ToArray()) | ConvertFrom-Json
            foreach ($c in @($json)) { if ($c.plainLyrics) { $candidates["$($c.id)"] = $c } }
        }
    } catch {
        return "Could not reach lrclib.net: $($_.Exception.Message)"
    }

    # The words we know about this song: the title, plus the channel name,
    # which is often the artist ("Yusry - Topic").
    $known = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($w in (Get-MusicWords "$Title $($Uploader -replace '(?i)\s*-\s*topic$|vevo$', '')")) { [void]$known.Add($w) }

    $best = $null
    $bestScore = -99
    foreach ($c in $candidates.Values) {
        $track = @(Get-MusicWords $c.trackName)
        $artist = @(Get-MusicWords $c.artistName)
        if (-not $track) { continue }
        $trackHit = @($track | Where-Object { $known.Contains($_) }).Count / $track.Count
        $artistHit = if ($artist) { @($artist | Where-Object { $known.Contains($_) }).Count / $artist.Count } else { 0 }
        $gap = if ($Duration -gt 0 -and $c.duration) { [math]::Abs($Duration - $c.duration) } else { -1 }

        # The song name has to be in the title; then either the artist or
        # the length has to agree too (when we know the length).
        if ($trackHit -lt 0.67) { continue }
        if ($Duration -gt 0 -and $artistHit -lt 0.5 -and ($gap -lt 0 -or $gap -gt 5)) { continue }

        $score = 2 * $trackHit + $artistHit
        if ($gap -ge 0) { $score += if ($gap -le 3) { 1 } elseif ($gap -le 10) { 0.5 } elseif ($gap -gt 30) { -1 } else { 0 } }
        if ($score -gt $bestScore) { $best = $c; $bestScore = $score }
    }

    if (-not $best) { return "No lyrics found for: $query" }
    [pscustomobject]@{ Heading = "$($best.artistName) - $($best.trackName)"; Text = $best.plainLyrics }
}

# Uses the current song unless a name is given.
function lyrics {
    param([Parameter(ValueFromRemainingArguments = $true)][object[]]$Song)
    $title = ($Song | ForEach-Object { @($_) -join ', ' }) -join ' '
    $duration = 0
    $uploader = ''
    if (-not $title) {
        $p = Get-MusicProperty 'media-title', 'duration', 'metadata'
        if (-not $p) { Write-Host 'Nothing is playing. Use: lyrics <song name>'; return }
        $title = $p['media-title']
        $duration = [double]$p.duration
        $uploader = "$($p.metadata.uploader)"
    }
    $result = Get-MusicLyrics $title $duration $uploader
    if ($result -is [string]) { Write-Host $result; return }
    Write-Host ''
    Write-Host $result.Heading
    Write-Host ''
    Write-Host $result.Text
}

# Note: this replaces PowerShell's built-in `pause` (press Enter to continue)
# in interactive sessions.
function pause {
    if (Invoke-Music @(, @('cycle', 'pause'))) {
        $p = Get-MusicProperty 'pause'
        Write-Host $(if ($p.pause) { 'Paused.' } else { 'Playing.' })
    }
}

function next { if (Invoke-Music @(, @('playlist-next'))) { Write-Host 'Next.' } }
function prev { if (Invoke-Music @(, @('playlist-prev'))) { Write-Host 'Previous.' } }
function stop { if (Invoke-Music @(, @('quit'))) { Write-Host 'Stopped.' } }

function vol {
    param([string]$Level)
    $cmd = if (-not $Level) { $null }
           elseif ($Level -match '^[+-]\d+$') { @('add', 'volume', $Level) }
           elseif ($Level -match '^\d+$') { @('set', 'volume', $Level) }
           else { Write-Host 'Usage: vol 70 | vol +10 | vol -10'; return }
    if ($cmd -and -not (Invoke-Music @(, $cmd))) { return }
    $p = Get-MusicProperty 'volume'
    if ($p) { Write-Host "Volume: $([math]::Round($p.volume))" }
}

function loop {
    param([ValidateSet('all', 'song', 'off')][string]$Mode = 'all')
    $commands = @(switch ($Mode) {
        'all'  { , @('set', 'loop-playlist', 'inf'); , @('set', 'loop-file', 'no') }
        'song' { , @('set', 'loop-file', 'inf') }
        'off'  { , @('set', 'loop-playlist', 'no'); , @('set', 'loop-file', 'no') }
    })
    if (Invoke-Music $commands) { Write-Host "Loop: $Mode" }
}

function radio {
    param([ValidateSet('on', 'off', 'toggle')][string]$State = 'toggle')
    $before = (Get-MusicProperty 'playlist-count')['playlist-count']
    if (-not (Send-MusicScript 'music-radio', $State)) { return }
    Start-Sleep -Milliseconds 200   # let the mpv script finish
    $p = Get-MusicProperty 'user-data/music/radio', 'playlist-count'
    if ($p['user-data/music/radio']) {
        Write-Host 'Radio: on'
    } else {
        $removed = $before - $p['playlist-count']
        Write-Host "Radio: off$(if ($removed -gt 0) { " (removed $removed radio songs from the queue)" })"
    }
}

function timer {
    param([Parameter(Mandatory = $true)][string]$Minutes)
    if ($Minutes -eq 'off') {
        if (Send-MusicScript 'music-timer', 'off') { Write-Host 'Timer off.' }
    } elseif ($Minutes -match '^\d+$' -and [int]$Minutes -gt 0) {
        if (Send-MusicScript 'music-timer', $Minutes) { Write-Host "Stopping in $Minutes min." }
    } else {
        Write-Host 'Usage: timer 30 | timer off'
    }
}

function bass {
    if (-not (Send-MusicScript 'music-bass')) { return }
    $p = Get-MusicProperty 'user-data/music/bass'
    Write-Host "Bass boost: $(if ($p['user-data/music/bass']) { 'on' } else { 'off' })"
}

function now {
    $p = Get-MusicProperty 'media-title', 'time-pos', 'duration', 'pause', 'volume',
        'loop-file', 'loop-playlist', 'playlist', 'playlist-pos', 'user-data/music'
    if (-not $p) { Write-Host 'Nothing is playing.'; return }

    $state = if ($p.pause) { 'Paused ' } else { 'Playing' }
    Write-Host "$state  $($p['media-title'])"
    Write-Host "         $(Format-MusicTime $p['time-pos']) / $(Format-MusicTime $p.duration)   volume $([math]::Round($p.volume))"

    $modes = @()
    if ($p['loop-file'] -eq 'inf') { $modes += 'loop song' }
    if ($p['loop-playlist'] -eq 'inf') { $modes += 'loop all' }
    $u = $p['user-data/music']
    if ($u.radio) { $modes += 'radio' }
    if ($u.bass) { $modes += 'bass' }
    if ($u.timer) { $modes += "stop in $($u.timer)" }
    if ($modes) { Write-Host "         [$($modes -join '] [')]" }

    $names = Get-MusicTitleLookup $u
    $pos = $p['playlist-pos']
    $upcoming = @(@($p.playlist) | Select-Object -Skip ($pos + 1))
    if ($upcoming) {
        Add-MissingMusicTitles ($upcoming | Select-Object -First 10) $names
        Write-Host ''
        Write-Host 'Up next:'
        $i = $pos + 2
        foreach ($e in ($upcoming | Select-Object -First 10)) {
            Write-Host ("  {0,3}. {1}" -f $i, (Get-MusicEntryName $e $names))
            $i++
        }
        if ($upcoming.Count -gt 10) { Write-Host "  ...and $($upcoming.Count - 10) more (see the full list with: queue)" }
    }
}

function Get-MusicVideoId([string]$Url) {
    if ($Url -match '[?&]v=([\w-]+)' -or $Url -match 'youtu\.be/([\w-]+)') { $Matches[1] }
}

# Video id -> title, from radio songs and saved mixes, for entries that
# haven't loaded yet.
function Get-MusicTitleLookup($UserData) {
    $names = @{}
    foreach ($value in (Get-MusicList).Values) {
        if ($value -isnot [string]) {
            foreach ($s in @($value)) { $id = Get-MusicVideoId $s.url; if ($id) { $names[$id] = $s.title } }
        }
    }
    if ($UserData.titles) {
        foreach ($t in $UserData.titles.PSObject.Properties) { $names[$t.Name] = $t.Value }
    }
    $names
}

# Fills in titles for songs that haven't loaded yet and aren't known from
# radio or a mix, using YouTube's public oEmbed endpoint (no account).
# Results are cached in titles.json so each song is looked up only once.
function Add-MissingMusicTitles($Entries, $Names) {
    $cacheFile = Join-Path $MusicDir 'titles.json'
    $cache = @{}
    if (Test-Path $cacheFile) {
        $data = Get-Content $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $data.PSObject.Properties) { $cache[$p.Name] = $p.Value }
    }

    $missing = @($Entries | Where-Object { -not $_.title } | ForEach-Object { Get-MusicVideoId $_.filename } |
        Where-Object { $_ -and -not $Names[$_] } | Select-Object -Unique)
    $lookups = @($missing | Where-Object { -not $cache[$_] })
    if ($lookups.Count -gt 3) { Write-Host "Looking up $($lookups.Count) titles..." -ForegroundColor DarkGray }

    foreach ($id in $lookups) {
        try {
            $url = 'https://www.youtube.com/oembed?format=json&url=' +
                   [uri]::EscapeDataString("https://www.youtube.com/watch?v=$id")
            $resp = Invoke-WebRequest $url -UseBasicParsing -TimeoutSec 5
            $cache[$id] = ([System.Text.Encoding]::UTF8.GetString($resp.RawContentStream.ToArray()) | ConvertFrom-Json).title
        } catch {
            # Leave it as a link if the lookup fails.
        }
    }
    if ($lookups) {
        if (-not (Test-Path $MusicDir)) { New-Item -ItemType Directory -Path $MusicDir | Out-Null }
        [pscustomobject]$cache | ConvertTo-Json | Set-Content $cacheFile -Encoding UTF8
    }
    foreach ($id in $missing) { if ($cache[$id]) { $Names[$id] = $cache[$id] } }
}

function Get-MusicEntryName($Entry, $Names) {
    if ($Entry.title) { return $Entry.title }
    if ($Entry.filename -like 'ytdl://ytsearch:*') { return 'search: ' + $Entry.filename.Substring(16) }
    $id = Get-MusicVideoId $Entry.filename
    if ($id -and $Names[$id]) { return $Names[$id] }
    $Entry.filename
}

# Full list: played songs, the current one (>) and everything queued,
# radio songs included.
function Show-MusicQueue {
    $p = Get-MusicProperty 'playlist', 'playlist-pos', 'user-data/music'
    if (-not $p) { Write-Host 'Nothing is playing.'; return }
    $names = Get-MusicTitleLookup $p['user-data/music']
    $list = @($p.playlist)
    Add-MissingMusicTitles $list $names
    for ($i = 0; $i -lt $list.Count; $i++) {
        $mark = if ($i -eq $p['playlist-pos']) { '>' } else { ' ' }
        $line = "{0} {1,3}. {2}" -f $mark, ($i + 1), (Get-MusicEntryName $list[$i] $names)
        if ($i -lt $p['playlist-pos']) { Write-Host $line -ForegroundColor DarkGray }
        elseif ($mark -eq '>') { Write-Host $line -ForegroundColor Green }
        else { Write-Host $line }
    }
    Write-Host ''
    Write-Host "$($list.Count) songs, now on $($p['playlist-pos'] + 1). Jump with: jump <number>"
}

function jump {
    param([Parameter(Mandatory = $true)][int]$Number)
    if (Invoke-Music @(, @('set', 'playlist-pos', "$($Number - 1)"))) { Write-Host "Jumped to $Number." }
}

# ---------- saving ----------

function save {
    param([Parameter(Mandatory = $true, ValueFromRemainingArguments = $true)][string[]]$Mix)
    $name = $Mix -join ' '
    $p = Get-MusicProperty 'path', 'media-title'
    if (-not $p) { Write-Host 'Nothing is playing.'; return }

    $list = Get-MusicList
    if ($list.Contains($name) -and $list[$name] -is [string]) {
        Write-Host "'$name' is a saved link, not a mix. Pick another name."
        return
    }
    $songs = @(@($list[$name]) | Where-Object { $_ })
    if ($songs | Where-Object { $_.url -eq $p.path }) {
        Write-Host "Already in '$name'."
        return
    }
    $list[$name] = $songs + [pscustomobject]@{ title = $p['media-title']; url = $p.path }
    Save-MusicList $list
    Write-Host "Added to '$name' ($($songs.Count + 1) songs): $($p['media-title'])"
}

function music {
    param(
        [Parameter(Position = 0)]
        [ValidateSet('add', 'list', 'show', 'remove', 'rename', 'import', 'export', 'history', 'stats')]
        [string]$Action = 'list',
        [Parameter(Position = 1)][string]$Name,
        [Parameter(Position = 2)][string]$Value
    )
    $list = Get-MusicList
    switch ($Action) {
        'add' {
            if (-not $Name -or $Value -notmatch '^https?://') {
                Write-Host 'Usage: music add <name> <url>'
                return
            }
            if ($list.Contains($Name) -and $list[$Name] -isnot [string]) {
                Write-Host "'$Name' is a mix. Pick another name."
                return
            }
            $list[$Name] = $Value
            Save-MusicList $list
            Write-Host "Saved '$Name'."
        }
        'remove' {
            if (-not $Name -or -not $list.Contains($Name)) {
                Write-Host "Nothing saved as '$Name'."
                return
            }
            if ($Value) {
                $songs = @($list[$Name])
                if ($list[$Name] -is [string] -or $Value -notmatch '^\d+$' -or [int]$Value -lt 1 -or [int]$Value -gt $songs.Count) {
                    Write-Host "Usage: music remove <mix> <song number from music show $Name>"
                    return
                }
                $gone = $songs[[int]$Value - 1]
                $list[$Name] = @($songs | Where-Object { $_ -ne $gone })
                Write-Host "Removed '$($gone.title)' from '$Name'."
            } else {
                $list.Remove($Name)
                Write-Host "Removed '$Name'."
            }
            Save-MusicList $list
        }
        'show' {
            if (-not $Name -or -not $list.Contains($Name)) {
                Write-Host "Nothing saved as '$Name'."
                return
            }
            if ($list[$Name] -is [string]) { Write-Host $list[$Name]; return }
            $i = 1
            foreach ($s in @($list[$Name])) { Write-Host ("{0,3}. {1}" -f $i, $s.title); $i++ }
        }
        'rename' {
            if (-not $Name -or -not $Value) { Write-Host 'Usage: music rename <old> <new>'; return }
            if (-not $list.Contains($Name)) { Write-Host "Nothing saved as '$Name'."; return }
            if ($list.Contains($Value)) { Write-Host "'$Value' already exists."; return }
            $renamed = [ordered]@{}
            foreach ($k in $list.Keys) {
                if ($k -eq $Name) { $renamed[$Value] = $list[$k] } else { $renamed[$k] = $list[$k] }
            }
            Save-MusicList $renamed
            Write-Host "Renamed '$Name' to '$Value'."
        }
        'import' {
            if (-not $Name -or $Value -notmatch '^https?://') {
                Write-Host 'Usage: music import <name> <playlist url>'
                return
            }
            if ($list.Contains($Name)) {
                Write-Host "'$Name' already exists. Pick another name or remove it first."
                return
            }
            Write-Host 'Reading playlist...'
            $songs = @(Invoke-YtDlp @('--flat-playlist', '--print', "%(url)s`t%(title)s", $Value) |
                ForEach-Object {
                    $f = $_ -split "`t", 2
                    if ($f.Count -eq 2 -and $f[0] -match '^https?://' -and $f[1] -notmatch '^\[(Private|Deleted) video\]$') {
                        [pscustomobject]@{ title = $f[1]; url = $f[0] }
                    }
                })
            if (-not $songs) {
                Write-Host 'Could not read that playlist. It has to be Public or Unlisted.'
                return
            }
            $list[$Name] = $songs
            Save-MusicList $list
            Write-Host "Imported $($songs.Count) songs into '$Name'."
        }
        'export' {
            if (-not $Name -or -not $list.Contains($Name)) { Write-Host "Nothing saved as '$Name'."; return }
            $text = if ($list[$Name] -is [string]) { $list[$Name] }
                    else { (@($list[$Name]) | ForEach-Object { "$($_.title)  $($_.url)" }) -join "`r`n" }
            Write-Host $text
            Set-Clipboard -Value $text
            Write-Host ''
            Write-Host '(copied to clipboard)'
        }
        'stats' {
            $h = @(Get-MusicHistory)
            if (-not $h) { Write-Host 'No history yet.'; return }
            $songs = $h | Group-Object { $_.Url -replace '&.*$', '' }
            Write-Host "$($h.Count) plays of $(@($songs).Count) different songs since $($h[0].Time.Substring(0, 10))."
            $songs | Sort-Object Count -Descending | Select-Object -First 10 | ForEach-Object {
                [pscustomobject]@{ Plays = $_.Count; Title = ($_.Group | Select-Object -Last 1).Title }
            } | Format-Table -AutoSize
        }
        'history' {
            $count = if ($Name -match '^\d+$') { [int]$Name } else { 15 }
            $h = @(Get-MusicHistory | Select-Object -Last $count)
            if (-not $h) { Write-Host 'No history yet.'; return }
            [array]::Reverse($h)
            $h | Format-Table Time, Title -AutoSize
        }
        'list' {
            if ($list.Count -eq 0) {
                Write-Host 'Nothing saved yet. Use: music add <name> <url>  or  save <mix>'
                return
            }
            $list.GetEnumerator() | ForEach-Object {
                if ($_.Value -is [string]) {
                    [pscustomobject]@{ Name = $_.Key; Type = 'link'; Content = $_.Value }
                } else {
                    [pscustomobject]@{ Name = $_.Key; Type = 'mix'; Content = "$(@($_.Value).Count) songs" }
                }
            } | Format-Table -AutoSize
        }
    }
}

# ---------- tab completion for saved names ----------

$musicCompleter = {
    param($commandName, $parameterName, $wordToComplete)
    $word = $wordToComplete.Trim("'", '"')
    (Get-MusicList).Keys | Where-Object { $_ -like "$word*" } | ForEach-Object {
        $text = if ($_ -match '\s') { "'$_'" } else { $_ }
        [System.Management.Automation.CompletionResult]::new($text, $_, 'ParameterValue', $_)
    }
}
Register-ArgumentCompleter -CommandName play -ParameterName Query -ScriptBlock $musicCompleter
Register-ArgumentCompleter -CommandName queue -ParameterName Query -ScriptBlock $musicCompleter
Register-ArgumentCompleter -CommandName save -ParameterName Mix -ScriptBlock $musicCompleter
Register-ArgumentCompleter -CommandName music -ParameterName Name -ScriptBlock $musicCompleter

# The full-screen UI (`player`).
. (Join-Path $PSScriptRoot 'music-ui.ps1')
