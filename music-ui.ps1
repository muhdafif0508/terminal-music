# Full-screen terminal UI for terminal-music: run `player`.
#
# It draws inside the current PowerShell window and controls mpv through the
# same pipe as the other commands, so it adds almost nothing on top of mpv's
# own memory use. Closing it (q) leaves the music playing.

$MusicEsc = [char]27
$script:Ui = @{
    Play     = [string][char]0x25B6   # play triangle
    Full     = [string][char]0x2501   # thick line, played part of the bar
    Empty    = [string][char]0x2500   # thin line
    Ellipsis = [string][char]0x2026
    Reset    = "$MusicEsc[0m"
    Dim      = "$MusicEsc[90m"
    Green    = "$MusicEsc[32m"
    Cyan     = "$MusicEsc[36m"
    Yellow   = "$MusicEsc[33m"
    Bold     = "$MusicEsc[1m"
    Reverse  = "$MusicEsc[7m"
}

# Cuts or pads text to exactly $Width characters.
function Format-PlayerText([string]$Text, [int]$Width) {
    if ($Width -le 0) { return '' }
    if ($Text.Length -le $Width) { return $Text.PadRight($Width) }
    $cut = $Width - 1
    if ($cut -gt 0 -and [char]::IsHighSurrogate($Text[$cut - 1])) { $cut-- }
    $Text.Substring(0, $cut) + $Ui.Ellipsis + (' ' * ($Width - 1 - $cut))
}

# The key hints for the bottom row, most important first, for each screen.
$MusicUpDown = [string][char]0x2191 + [char]0x2193
$script:PlayerHints = @{
    queue  = @(@('Enter', 'play'), @('Space', 'pause'), @('n/p', 'next/prev'), @('/', 'search'),
               @('?', 'all keys'), @('q', 'close'), @('Q', 'stop & quit'), @('y', 'lyrics'), @('d', 'remove'),
               @('+/-', 'vol'), @('r', 'radio'))
    search = @(@($MusicUpDown, 'select'), @('Enter', 'play now'), @('a', 'add to queue'), @('/', 'new search'),
               @('Esc', 'back'))
    lyrics = @(@($MusicUpDown, 'scroll'), @('PgUp/PgDn', 'page'), @('Space', 'pause'), @('y/Esc', 'back'))
    help   = @(@('Esc', 'back'), @('Q', 'stop & quit'))
    typing = @(@('Enter', 'ok'), @('Esc', 'cancel'), @('Backspace', 'delete'), @('Ctrl+Backspace', 'delete word'),
               @('Ctrl+U', 'clear'))
}

# Builds the hint row. Hints that don't fit are left out whole.
function Format-PlayerHints([string]$Mode, [int]$Width) {
    $out = ''
    $used = 1
    foreach ($h in $PlayerHints[$Mode]) {
        $len = $h[0].Length + $h[1].Length + 3
        if ($used + $len -gt $Width) { break }
        $out += " $($Ui.Cyan)$($Ui.Bold)$($h[0])$($Ui.Reset) $($Ui.Dim)$($h[1])$($Ui.Reset) "
        $used += $len
    }
    $out
}

# Runs one of the normal commands and shows its last line as the status message.
function Invoke-PlayerAction($State, [scriptblock]$Action) {
    $out = & $Action 6>&1 | Select-Object -Last 1
    if ($out) { $State.Message = "$out"; $State.MessageUntil = [DateTime]::Now.AddSeconds(4) }
    $State.NextPoll = [DateTime]::Now.AddMilliseconds(150)
}

function Set-PlayerMessage($State, [string]$Text) {
    $State.Message = $Text
    $State.MessageUntil = [DateTime]::Now.AddSeconds(4)
}

# Asks for a line of text on the status row. Esc or empty input cancels.
# This is its own small editor because the player turns on Ctrl+C-as-a-key,
# which also switches off the console's normal line editing (Backspace etc).
function Read-PlayerLine($State, [string]$Prompt, [scriptblock]$NextKey = { [Console]::ReadKey($true) }) {
    $text = New-Object System.Text.StringBuilder
    $cursor = 0
    $result = $null
    [Console]::Write("$MusicEsc[?25h")
    try {
        while ($true) {
            $h = [Console]::WindowHeight
            $w = [Console]::WindowWidth
            # Keep the end of long input visible.
            $room = [math]::Max(5, $w - $Prompt.Length - 2)
            $start = [math]::Max(0, $cursor - $room + 1)
            $shown = $text.ToString()
            if ($start -gt 0) { $shown = $shown.Substring($start) }
            if ($shown.Length -gt $room) { $shown = $shown.Substring(0, $room) }
            $col = $Prompt.Length + ($cursor - $start) + 2
            $hints = Format-PlayerHints 'typing' ($w - 1)
            [Console]::Write("$MusicEsc[$h;1H$MusicEsc[K$hints$MusicEsc[$($h - 1);1H$MusicEsc[K $($Ui.Yellow)$Prompt$($Ui.Reset)$shown$MusicEsc[$($h - 1);$($col)H")

            $key = & $NextKey
            $ctrl = ($key.Modifiers -band [ConsoleModifiers]::Control) -ne 0
            switch ($key.Key) {
                'Enter'      { $result = $text.ToString().Trim(); break }
                'Escape'     { $result = ''; break }
                'Backspace'  {
                    if ($ctrl) {
                        # Delete the word before the cursor.
                        $before = $text.ToString(0, $cursor)
                        $keep = ($before -replace '\S+\s*$', '').Length
                        [void]$text.Remove($keep, $cursor - $keep)
                        $cursor = $keep
                    } elseif ($cursor -gt 0) {
                        [void]$text.Remove($cursor - 1, 1)
                        $cursor--
                    }
                }
                'Delete'     { if ($cursor -lt $text.Length) { [void]$text.Remove($cursor, 1) } }
                'LeftArrow'  { if ($cursor -gt 0) { $cursor-- } }
                'RightArrow' { if ($cursor -lt $text.Length) { $cursor++ } }
                'Home'       { $cursor = 0 }
                'End'        { $cursor = $text.Length }
                default {
                    if ($ctrl -and $key.Key -eq 'C') { $result = ''; break }
                    if ($ctrl -and $key.Key -eq 'U') { [void]$text.Clear(); $cursor = 0 }
                    elseif (-not $ctrl -and -not [char]::IsControl($key.KeyChar)) {
                        [void]$text.Insert($cursor, $key.KeyChar)
                        $cursor++
                    }
                }
            }
            if ($null -ne $result) { break }
        }
    } finally {
        [Console]::Write("$MusicEsc[?25l")
        $State.Redraw = $true
    }
    if ($result) { $result }
}

function Update-PlayerState($State) {
    $p = Get-MusicProperty 'media-title', 'time-pos', 'duration', 'pause', 'volume', 'loop-file',
        'loop-playlist', 'playlist-count', 'playlist-pos', 'user-data/music'
    $State.P = $p
    if (-not $p) {
        $State.Playlist = @()
        $State.Count = 0
        $State.Pos = -1
        return
    }

    $now = [DateTime]::Now
    $pos = $p['playlist-pos']
    if ($p['playlist-count'] -ne $State.Count -or $pos -ne $State.Pos -or $now -ge $State.NextList) {
        $list = Get-MusicProperty 'playlist'
        if ($list) { $State.Playlist = @($list.playlist) }
        # Follow the playing song if the selection was on it.
        if ($State.Sel -eq $State.Pos -or $State.Pos -lt 0) { $State.Sel = $pos }
        $State.Count = $p['playlist-count']
        $State.Pos = $pos
        $State.NextList = $now.AddSeconds(3)
        $titles = $p['user-data/music'].titles
        if ($titles) { foreach ($t in $titles.PSObject.Properties) { $State.Names[$t.Name] = $t.Value } }
    }
}

function Get-PlayerHeader($State, [int]$Width) {
    $p = $State.P
    $lines = @()
    $modes = @()
    if ($p) {
        if ($p['loop-file'] -eq 'inf') { $modes += 'loop song' }
        if ($p['loop-playlist'] -eq 'inf') { $modes += 'loop all' }
        $u = $p['user-data/music']
        if ($u.radio) { $modes += 'radio' }
        if ($u.bass) { $modes += 'bass' }
        if ($u.timer) { $modes += "stop in $($u.timer)" }
    }
    $right = ''
    if ($modes) { $right = '[' + ($modes -join '] [') + ']  ' }
    if ($p) { $right += "vol $([math]::Round($p.volume))" }
    $left = ' terminal-music'
    $gap = [math]::Max(1, $Width - $left.Length - $right.Length - 1)
    $lines += "$($Ui.Bold)$($Ui.Cyan)$left$($Ui.Reset)" + (' ' * $gap) + "$($Ui.Dim)$right$($Ui.Reset)"

    if (-not $p) {
        $lines += ''
        $lines += "  $($Ui.Dim)Nothing playing. Press / to search.$($Ui.Reset)"
        return $lines
    }

    $icon = if ($p.pause) { '||' } else { $Ui.Play }
    $title = Format-PlayerText "$($p['media-title'])" ($Width - 6)
    $lines += "  $($Ui.Green)$icon $($Ui.Bold)$title$($Ui.Reset)"

    $elapsed = Format-MusicTime $p['time-pos']
    $total = Format-MusicTime $p.duration
    $barWidth = [math]::Max(10, $Width - $elapsed.Length - $total.Length - 8)
    $filled = 0
    if ($p.duration -gt 0 -and $null -ne $p['time-pos']) {
        $filled = [math]::Min($barWidth, [math]::Floor($p['time-pos'] / $p.duration * $barWidth))
    }
    $lines += "  $elapsed $($Ui.Green)$($Ui.Full * $filled)$($Ui.Dim)$($Ui.Empty * ($barWidth - $filled))$($Ui.Reset) $total"
    $lines
}

function Get-PlayerQueueLines($State, [int]$Width, [int]$Height) {
    $list = $State.Playlist
    if (-not $list) { return @("  $($Ui.Dim)The queue is empty.$($Ui.Reset)") }

    $State.Sel = [math]::Max(0, [math]::Min($State.Sel, $list.Count - 1))
    if ($State.Sel -lt $State.Top) { $State.Top = $State.Sel }
    if ($State.Sel -ge $State.Top + $Height) { $State.Top = $State.Sel - $Height + 1 }
    $State.Top = [math]::Max(0, [math]::Min($State.Top, [math]::Max(0, $list.Count - $Height)))
    $visible = @($list | Select-Object -Skip $State.Top -First $Height)

    # Look up titles only for what's on screen, and only once per song.
    $unknown = @($visible | Where-Object {
        $id = Get-MusicVideoId $_.filename
        -not $_.title -and $id -and -not $State.Names[$id] -and $State.Tried.Add($id)
    })
    if ($unknown) { Add-MissingMusicTitles $unknown $State.Names 6>$null }

    $digits = "$($list.Count)".Length
    for ($i = 0; $i -lt $visible.Count; $i++) {
        $n = $State.Top + $i
        $mark = if ($n -eq $State.Pos) { $Ui.Play } else { ' ' }
        $text = "  $mark " + "$($n + 1)".PadLeft($digits) + '. ' + (Get-MusicEntryName $visible[$i] $State.Names)
        $text = Format-PlayerText $text ($Width - 1)
        $color = if ($n -eq $State.Pos) { $Ui.Green } elseif ($n -lt $State.Pos) { $Ui.Dim } else { '' }
        if ($n -eq $State.Sel) { $color += $Ui.Reverse }
        "$color$text$($Ui.Reset)"
    }
}

function Get-PlayerSearchLines($State, [int]$Width) {
    "  $($Ui.Yellow)Results for: $($State.Query)$($Ui.Reset)"
    ''
    if (-not $State.Results) { "  $($Ui.Dim)No results.$($Ui.Reset)"; return }
    $State.SearchSel = [math]::Max(0, [math]::Min($State.SearchSel, $State.Results.Count - 1))
    for ($i = 0; $i -lt $State.Results.Count; $i++) {
        $r = $State.Results[$i]
        $text = Format-PlayerText "  $($i + 1). $($r.Title)  [$($r.Length)]  $($r.Channel)" ($Width - 1)
        if ($i -eq $State.SearchSel) { "$($Ui.Reverse)$text$($Ui.Reset)" } else { $text }
    }
}

function Get-PlayerLyricsLines($State, [int]$Width, [int]$Height) {
    $lines = @($State.Lyrics)
    $State.LyricsTop = [math]::Max(0, [math]::Min($State.LyricsTop, [math]::Max(0, $lines.Count - $Height)))
    $lines | Select-Object -Skip $State.LyricsTop -First $Height | ForEach-Object {
        Format-PlayerText "  $_" ($Width - 1)
    }
}

function Get-PlayerHelpLines {
    @(
        "  $($Ui.Yellow)Keys$($Ui.Reset)",
        '',
        '  Up / Down        move in the list (PgUp, PgDn, Home, End too)',
        '  Shift+Up/Down    move the selected song up or down',
        '  Enter            play the selected song',
        '  Space            pause / resume',
        '  Left / Right     seek 5 s (Shift for 30 s)',
        '  n / p            next / previous song',
        '  + / -            volume',
        '  /                search YouTube',
        '  d or Delete      remove the selected song from the queue',
        '  c                jump the selection back to the playing song',
        '  r                radio on / off',
        '  l                loop: off, all, song',
        '  b                bass boost',
        '  y                lyrics',
        '  f                save the playing song to a mix',
        '  x                stop the music',
        '  q or Esc         close this screen (the music keeps playing)',
        '  Shift+Q          stop the music and close this screen'
    )
}

function Show-PlayerFrame($State) {
    [Console]::Write((Get-PlayerFrame $State))
}

# Builds the whole screen as one string, so it's drawn in a single write.
function Get-PlayerFrame($State) {
    $w = [Console]::WindowWidth
    $h = [Console]::WindowHeight
    $clear = ''
    if ($w -ne $State.Width -or $h -ne $State.Height) {
        $clear = "$MusicEsc[2J"
        $State.Width = $w
        $State.Height = $h
    }
    if ($h -lt 10 -or $w -lt 40) {
        return "$MusicEsc[1;1H$MusicEsc[2JMake the window bigger."
    }

    $header = @(Get-PlayerHeader $State $w)
    $rule = "$($Ui.Dim)$($Ui.Empty * ($w - 1))$($Ui.Reset)"
    $bodyHeight = $h - $header.Count - 4

    $body = @(switch ($State.Mode) {
        'search' { Get-PlayerSearchLines $State $w }
        'lyrics' { Get-PlayerLyricsLines $State $w $bodyHeight }
        'help'   { Get-PlayerHelpLines }
        default  { Get-PlayerQueueLines $State $w $bodyHeight }
    })

    if ($State.Message -and [DateTime]::Now -gt $State.MessageUntil) { $State.Message = '' }
    $status = Format-PlayerText " $($State.Message)" ($w - 1)
    $keys = Format-PlayerHints $State.Mode ($w - 1)

    $rows = New-Object System.Collections.Generic.List[string]
    foreach ($l in $header) { $rows.Add($l) }
    $rows.Add($rule)
    for ($i = 0; $i -lt $bodyHeight; $i++) { $rows.Add($(if ($i -lt $body.Count) { $body[$i] } else { '' })) }
    $rows.Add($rule)
    $rows.Add("$($Ui.Yellow)$status$($Ui.Reset)")
    $rows.Add($keys)

    $sb = New-Object System.Text.StringBuilder
    if ($clear) { [void]$sb.Append($clear) }
    for ($i = 0; $i -lt $rows.Count -and $i -lt $h; $i++) {
        [void]$sb.Append("$MusicEsc[$($i + 1);1H").Append($rows[$i]).Append("$MusicEsc[K")
    }
    $sb.ToString()
}

function Open-PlayerLyrics($State) {
    $title = if ($State.P) { "$($State.P['media-title'])" } else { '' }
    if (-not $title) { Set-PlayerMessage $State 'Nothing is playing.'; return }
    $State.Mode = 'lyrics'
    $State.LyricsTop = 0
    if ($State.LyricsFor -eq $title) { return }
    $State.Lyrics = @('', "  $($Ui.Dim)Loading lyrics...$($Ui.Reset)")
    Show-PlayerFrame $State
    $extra = Get-MusicProperty 'duration', 'metadata'
    $result = Get-MusicLyrics $title ([double]$extra.duration) "$($extra.metadata.uploader)"
    $State.LyricsFor = $title
    $State.Lyrics = if ($result -is [string]) { @('', $result) }
                    else { @("$($Ui.Yellow)$($result.Heading)$($Ui.Reset)", '') + ($result.Text -split "`r?`n") }
}

function Start-PlayerSearch($State) {
    $q = Read-PlayerLine $State 'Search: '
    if (-not $q) { return }
    Set-PlayerMessage $State "Searching: $q ..."
    Show-PlayerFrame $State
    $State.Query = $q
    $State.Results = @(Invoke-YtDlp @('--flat-playlist', '--print', "%(id)s`t%(title)s`t%(duration_string)s`t%(channel)s", "ytsearch8:$q") |
        ForEach-Object {
            $f = $_ -split "`t"
            if ($f.Count -ge 4) { [pscustomobject]@{ Id = $f[0]; Title = $f[1]; Length = $f[2]; Channel = $f[3] } }
        })
    $State.SearchSel = 0
    $State.Mode = 'search'
    Set-PlayerMessage $State ''
}

function Invoke-PlayerSearchPick($State, [bool]$PlayNow) {
    if (-not $State.Results) { return }
    $r = $State.Results[$State.SearchSel]
    $url = "https://www.youtube.com/watch?v=$($r.Id)"
    $State.Names[$r.Id] = $r.Title
    if (-not $State.P) {
        Invoke-PlayerAction $State { play $url -Background }
        Set-PlayerMessage $State "Starting: $($r.Title)"
        $State.Mode = 'queue'
    } elseif ($PlayNow) {
        Invoke-PlayerAction $State { $null = Invoke-Music @(, @('loadfile', $url, 'insert-next-play')) }
        Set-PlayerMessage $State "Playing: $($r.Title)"
        $State.Mode = 'queue'
    } else {
        Invoke-PlayerAction $State { $null = Invoke-Music @(, @('loadfile', $url, 'append-play')) }
        Set-PlayerMessage $State "Added: $($r.Title)"
    }
}

# Handles one key press. Returns $true when the screen should close.
function Invoke-PlayerKey($State, [ConsoleKeyInfo]$Key) {
    $k = $Key.Key
    $c = $Key.KeyChar
    $shift = ($Key.Modifiers -band [ConsoleModifiers]::Shift) -ne 0
    $ctrl = ($Key.Modifiers -band [ConsoleModifiers]::Control) -ne 0
    $page = [math]::Max(1, [Console]::WindowHeight - 10)

    if ($ctrl -and $k -eq 'C') { return $true }

    # Shift+Q: stop the music and close the player in one go.
    if ($c -ceq 'Q') {
        $null = stop 6>&1
        $State.ExitMessage = 'Music stopped and player closed.'
        return $true
    }

    # Keys that work the same everywhere.
    switch ($c) {
        ' ' { Invoke-PlayerAction $State { pause }; return $false }
        'n' { Invoke-PlayerAction $State { next }; return $false }
        'p' { Invoke-PlayerAction $State { prev }; return $false }
        '+' { Invoke-PlayerAction $State { vol +5 }; return $false }
        '=' { Invoke-PlayerAction $State { vol +5 }; return $false }
        '-' { Invoke-PlayerAction $State { vol -5 }; return $false }
        '/' { Start-PlayerSearch $State; return $false }
        'r' { Invoke-PlayerAction $State { radio }; return $false }
        'b' { Invoke-PlayerAction $State { bass }; return $false }
        'x' { Invoke-PlayerAction $State { stop }; return $false }
        '?' { $State.Mode = if ($State.Mode -eq 'help') { 'queue' } else { 'help' }; return $false }
        'y' {
            if ($State.Mode -eq 'lyrics') { $State.Mode = 'queue' } else { Open-PlayerLyrics $State }
            return $false
        }
        'l' {
            $p = $State.P
            $next = if (-not $p) { 'all' }
                    elseif ($p['loop-file'] -eq 'inf') { 'off' }
                    elseif ($p['loop-playlist'] -eq 'inf') { 'song' }
                    else { 'all' }
            Invoke-PlayerAction $State { loop $next }
            return $false
        }
        'f' {
            $mix = Read-PlayerLine $State 'Save to mix: '
            if ($mix) { Invoke-PlayerAction $State { save $mix } }
            return $false
        }
    }
    if ($k -eq 'LeftArrow') { $s = if ($shift) { 30 } else { 5 }; Invoke-PlayerAction $State { back $s }; return $false }
    if ($k -eq 'RightArrow') { $s = if ($shift) { 30 } else { 5 }; Invoke-PlayerAction $State { skip $s }; return $false }

    switch ($State.Mode) {
        'search' {
            switch ($k) {
                'UpArrow'   { $State.SearchSel-- }
                'DownArrow' { $State.SearchSel++ }
                'Enter'     { Invoke-PlayerSearchPick $State $true }
                'Escape'    { $State.Mode = 'queue' }
                default     { if ($c -eq 'a') { Invoke-PlayerSearchPick $State $false } elseif ($c -eq 'q') { $State.Mode = 'queue' } }
            }
        }
        'lyrics' {
            switch ($k) {
                'UpArrow'   { $State.LyricsTop-- }
                'DownArrow' { $State.LyricsTop++ }
                'PageUp'    { $State.LyricsTop -= $page }
                'PageDown'  { $State.LyricsTop += $page }
                'Escape'    { $State.Mode = 'queue' }
                default     { if ($c -eq 'q') { $State.Mode = 'queue' } }
            }
        }
        'help' {
            if ($k -eq 'Escape' -or $c -eq 'q') { $State.Mode = 'queue' }
        }
        default {
            $last = $State.Playlist.Count - 1
            switch ($k) {
                'UpArrow' {
                    if ($shift -and $State.Sel -gt 0) {
                        Invoke-PlayerAction $State { $null = Invoke-Music @(, @('playlist-move', "$($State.Sel)", "$($State.Sel - 1)")) }
                        $State.NextList = [DateTime]::MinValue
                    }
                    $State.Sel--
                }
                'DownArrow' {
                    if ($shift -and $State.Sel -lt $last) {
                        Invoke-PlayerAction $State { $null = Invoke-Music @(, @('playlist-move', "$($State.Sel)", "$($State.Sel + 2)")) }
                        $State.NextList = [DateTime]::MinValue
                    }
                    $State.Sel++
                }
                'PageUp'   { $State.Sel -= $page }
                'PageDown' { $State.Sel += $page }
                'Home'     { $State.Sel = 0 }
                'End'      { $State.Sel = $last }
                'Enter'    { if ($last -ge 0) { Invoke-PlayerAction $State { jump ($State.Sel + 1) } } }
                'Delete'   { Remove-PlayerSelected $State }
                'Escape'   { return $true }
                default {
                    if ($c -eq 'q') { return $true }
                    if ($c -eq 'd') { Remove-PlayerSelected $State }
                    if ($c -eq 'c') { $State.Sel = $State.Pos }
                }
            }
        }
    }
    $false
}

function Remove-PlayerSelected($State) {
    if (-not $State.Playlist) { return }
    $name = Get-MusicEntryName $State.Playlist[$State.Sel] $State.Names
    Invoke-PlayerAction $State { $null = Invoke-Music @(, @('playlist-remove', "$($State.Sel)")) }
    Set-PlayerMessage $State "Removed: $name"
    $State.NextList = [DateTime]::MinValue
}

function player {
    $state = @{
        Mode = 'queue'; Sel = 0; Top = 0; Pos = -1; Count = 0; P = $null; Playlist = @()
        Names = (Get-MusicTitleLookup $null)
        Tried = New-Object 'System.Collections.Generic.HashSet[string]'
        NextPoll = [DateTime]::MinValue; NextList = [DateTime]::MinValue
        Message = ''; MessageUntil = [DateTime]::MinValue
        Query = ''; Results = @(); SearchSel = 0
        Lyrics = @(); LyricsFor = ''; LyricsTop = 0
        Width = 0; Height = 0; Redraw = $true
    }

    $oldCtrlC = [Console]::TreatControlCAsInput
    $oldEncoding = [Console]::OutputEncoding
    [Console]::TreatControlCAsInput = $true
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    # Use the alternate screen so your scrollback is untouched when it closes.
    [Console]::Write("$MusicEsc[?1049h$MusicEsc[?25l$MusicEsc[2J")
    try {
        while ($true) {
            if ([DateTime]::Now -ge $state.NextPoll) {
                Update-PlayerState $state
                $state.NextPoll = [DateTime]::Now.AddMilliseconds(500)
                $state.Redraw = $true
            }
            if ($state.Redraw) {
                Show-PlayerFrame $state
                $state.Redraw = $false
            }
            if ([Console]::KeyAvailable) {
                if (Invoke-PlayerKey $state ([Console]::ReadKey($true))) { break }
                $state.Redraw = $true
            } else {
                Start-Sleep -Milliseconds 40
            }
        }
    } finally {
        [Console]::Write("$MusicEsc[?25h$MusicEsc[?1049l")
        [Console]::TreatControlCAsInput = $oldCtrlC
        [Console]::OutputEncoding = $oldEncoding
    }
    if ($state.ExitMessage) { Write-Host $state.ExitMessage }
}
