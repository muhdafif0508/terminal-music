# terminal-music

A small music player for the Windows terminal. You type `play` and a song name, and it plays the audio from YouTube without opening a browser. It runs on [mpv](https://mpv.io) and [yt-dlp](https://github.com/yt-dlp/yt-dlp) and uses around 50 MB of RAM. A YouTube tab in Chrome can easily take 300 MB or more.

I made it because I wanted something like Spotify that I could control from the terminal, without logging in or giving it my account cookies. Nothing here needs a Google account.

```
play jangan marah -Radio
queue yusry dekat padamu
now
```

## What it can do

- Play a song by name, a YouTube link, or a whole playlist
- Queue songs from another terminal window while music is playing
- Radio mode: when your list runs out, it adds songs from YouTube's Mix for the last song
- Save songs into your own mixes and import public YouTube playlists
- Loop, shuffle, sleep timer with a fade out, bass boost
- Lyrics for the current song (from [lrclib.net](https://lrclib.net))
- Media keys and the Windows volume popup work (mpv supports them out of the box)
- A small toast when a new song starts
- Play history and a "most played" list
- A full-screen player view in the terminal (`player`) that adds about 25 MB

## Install

You need Windows 10 or 11, Windows PowerShell 5.1 (the one that comes with Windows) and winget.

```powershell
git clone https://github.com/muhdafif0508/terminal-music.git
cd terminal-music
.\install.ps1
```

The installer gets yt-dlp and mpv through winget if you don't have them, adds mpv to your PATH and adds one line to your PowerShell profile so the commands load in every new window. The mpv installer asks for admin rights once.

Then open a new PowerShell window and try `play lofi hip hop`.

If you downloaded the ZIP instead of cloning, the installer unblocks the files for you. If your profile still doesn't load, run `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.

### Antivirus warnings

Some antivirus programs flag `install.ps1`. AVG, for example, blocked it as `IDP.Generic`. That's a generic warning based on behaviour, not a known virus. The installer gets flagged because it does things that malware also does: it unblocks downloaded files, changes your PATH and edits your PowerShell profile so the commands load at startup.

The script is short, so you can read it before running it. If you'd rather not run it at all, you can set things up by hand:

1. `winget install yt-dlp.yt-dlp` and `winget install shinchiro.mpv`
2. Add `C:\Program Files\MPV Player` to your user PATH
3. Add this line to your profile (`notepad $PROFILE`), pointing at wherever you put the repo:
   ```powershell
   . 'C:\path\to\terminal-music\music.ps1'
   ```

## Full-screen player

Type `player` to open a full-screen view inside the terminal. It shows what's playing with a progress bar, the whole queue (radio songs included), search results and lyrics, and you control everything with the keyboard.

```
 terminal-music                                        [radio]  vol 70
  ▶ Ernie Zakri - Jangan Marah (Official Music Video)
  1:23 ━━━━━━━━━━━━━━━━━━━━──────────────────────────────── 4:05
 ─────────────────────────────────────────────────────────────────────
    1. Yusry - Dekat Padamu (Official Music Video)
  ▶ 2. Ernie Zakri - Jangan Marah (Official Music Video)
    3. Aisha Retno - Tak Adil (Official Music Video)
 ─────────────────────────────────────────────────────────────────────
 Space pause  n/p next/prev  +/- vol  / search  y lyrics  r radio  ? all keys  q close
```

It's plain PowerShell drawing text, so there's nothing extra to install. In my tests it added about 25 MB to the PowerShell window it runs in, and it uses almost no CPU while idle. Closing it with `q` leaves the music playing.

| Key | What it does |
|---|---|
| `↑` `↓` (PgUp, PgDn, Home, End) | move in the list |
| `Shift+↑` `Shift+↓` | move the selected song up or down |
| `Enter` | play the selected song |
| `Space` | pause |
| `←` `→` | seek 5 s (`Shift` for 30 s) |
| `n` / `p` | next / previous |
| `+` / `-` | volume |
| `/` | search YouTube, then `Enter` to play now or `a` to add to the queue |
| `d` or `Delete` | remove the selected song |
| `c` | move the selection back to the playing song |
| `r` / `l` / `b` | radio, loop (off, all, song), bass boost |
| `y` | lyrics |
| `f` | save the playing song to a mix |
| `x` | stop the music |
| `?` | show all keys |
| `q` or `Esc` | close the player (the music keeps playing) |
| `Shift+Q` | stop the music and close the player |

## Commands

### Playing

| Command | What it does |
|---|---|
| `play song name` | search YouTube and play the first result |
| `play song a, song b` | play a few songs in order |
| `play <url>` | play a YouTube link or playlist |
| `play chill` | play something you saved |
| `play again` | play the last song again |
| `search song name` | show the top 5 results and pick one |
| `queue song name` | add to the end of what's playing |
| `queue` | show the whole list, radio songs included |
| `jump 7` | play number 7 from that list |

`play` takes `-Shuffle`, `-Loop`, `-Radio` and `-Background` (no window, control it with the commands below). `search` takes `-Queue`, `-Radio` and `-Background`.

Playing something new stops whatever was playing before.

### Controls

These work from any PowerShell window.

| Command | What it does |
|---|---|
| `pause` | pause or resume |
| `next` / `prev` | next or previous song |
| `stop` | stop |
| `skip` / `back` | jump 30 s forward or back (`skip 15` for 15 s) |
| `vol 70`, `vol +10`, `vol -10` | change the volume (it's remembered for next time) |
| `now` | current song, time, modes and the next 10 songs |
| `lyrics` | lyrics for the current song, or `lyrics song name` for any song |
| `loop`, `loop song`, `loop off` | loop the list, loop one song, stop looping |
| `radio`, `radio on`, `radio off` | keep going with similar songs when the list ends |
| `timer 30`, `timer off` | fade out and stop after 30 minutes |
| `bass` | bass boost on or off |
| `notify on`, `notify off` | the "now playing" toast |

Note that `pause` replaces PowerShell's built-in "Press Enter to continue" command in your interactive sessions.

### Saving

| Command | What it does |
|---|---|
| `save chill` | add the current song to a mix called "chill" |
| `music add chill <url>` | save a link under a name |
| `music import chill <playlist url>` | copy a public YouTube playlist into a mix |
| `music list` | everything you saved |
| `music show chill` | the songs in a mix, numbered |
| `music remove chill` | delete a saved link or mix |
| `music remove chill 3` | remove song 3 from a mix |
| `music rename old new` | rename |
| `music export chill` | print a mix and copy it to the clipboard |
| `music history` | recently played |
| `music stats` | your most played songs |

Names with spaces need quotes, like `play 'malay hits'`. Tab completes saved names.

### Keys in the player window

`Space` pause, `←`/`→` seek 5 s, `↑`/`↓` seek 1 min, `<`/`>` previous/next, `9`/`0` volume, `m` mute, `Shift+L` loop the current song, `q` quit.

## How it works

`play` starts mpv in audio-only mode. mpv hands the search or link to yt-dlp, which finds the audio stream. Every other command talks to that mpv through a named pipe (`\\.\pipe\mpv-music`), which is why you can control it from a different window.

`music.lua` is loaded into mpv and handles the history, radio, sleep timer, bass boost, remembered volume and toasts. Radio uses yt-dlp to read YouTube's Mix for the song.

| File | What it is |
|---|---|
| `music.ps1` | all the PowerShell commands |
| `music.lua` | the mpv script |
| `music-ui.ps1` | the full-screen `player` |
| `music-toast.ps1` | shows the Windows toast |
| `install.ps1` | the installer |

Your own data stays in `~/.music`: saved playlists, history, settings, the last volume and a cache of song titles. None of it is sent anywhere.

## Things to know

- A searched song takes about 5 to 10 seconds to start because yt-dlp has to search first. Links and saved songs start faster.
- When YouTube changes something and songs stop playing, update yt-dlp first: `winget upgrade yt-dlp.yt-dlp`
- Private playlists won't load since nothing here logs in. Set them to Public or Unlisted.
- The only outside requests besides YouTube are lrclib.net for lyrics (it gets the song title) and YouTube's oEmbed endpoint to look up titles for songs in the queue that haven't loaded yet.
- Playing YouTube without ads goes against YouTube's Terms of Service. This is meant for personal listening only. Don't use it to download or share music you don't have the rights to.
- I've only tested it on Windows PowerShell 5.1. It might partly work in PowerShell 7, but I haven't checked.

## License

MIT
