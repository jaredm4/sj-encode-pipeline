<#
.SYNOPSIS
    Rebuilds the audio of encoded MKVs from their Blu-ray source MKVs: a compatible
    default track first, then commentary, then every lossless master. Muxed with
    mkvmerge; new audio is encoded with ffmpeg.

.DESCRIPTION
    Works on one pair of files, or on whole mirrored folder trees.

    Single mode: -Source is the source MKV and -Dest is the encoded video (.mkv, or an
                 older .mp4 to migrate).

    Batch mode:  -Source and -Dest are two mirrored folder trees. Every MKV
                 under -Source (recursively) is matched only to the file at the same
                 relative path under -Dest with the same name: "<name>.mkv", or else
                 "<name>.mp4" (an older encode, migrated to MKV by this script):
                   S:\Sources\Shows\Show (2010)\Season 01\Show (2010) S01E05 Episode Title.mkv
                   L:\Library\Shows\Show (2010)\Season 01\Show (2010) S01E05 Episode Title.mkv
                 Encodes named "<name> - <resolution>.mkv" match too (e.g. a title kept as
                 Dolby Vision 7: "<name> - 2160p.mkv" and "<name> - 1080p.mkv"); one source
                 can have several. -DestFilter limits which encodes are processed.
                 -Source and -Dest can also be the same folder: then every MKV in it is
                 rebuilt from its own audio (e.g. to drop tracks).

    -Source and -Dest can be the same file, too: its own audio is the source. Handy for a
    one-off fix of a finished file (e.g. -PassthruMasters None), at the cost of reading it twice.
                 - A folder whose MKVs have no mirrored file at all is skipped.
                 - In a partly matched folder, the matched pairs are processed and each
                   MKV without a mirrored file is listed with the path that was expected.
                 Everything skipped or failed is listed in the summary at the end.
                 One failed pair doesn't stop the batch.

    Every run (including -WhatIf previews) also saves the summary to a log file on
    your Desktop, named after the start time, e.g.
    "Add-BluRayAudio 2026-10-01 193512.log"

    For each pair:
    1. Checks that the encoded file and the source MKV are the same length (within 2 s).
    2. Masters: every lossless track in the source (TrueHD incl. Atmos, DTS-HD MA incl.
       DTS:X and its built-in DTS core, PCM, FLAC, ALAC, MLP), and every track with the Keep
       tag (see step 5: a master this script converted, when the source is an earlier result). The source's Default flag
       is ignored. Main track: the master with the most channels (then highest
       bitrate, then first in the list). -SourceTrack overrides it (single mode only).
    3. Default (compatibility) track, chosen from the main track:
         - TrueHD 5.1 or more: its AC-3 core, copied (448 kbps or more). The core is
           the AC-3 with the same disc stream ID (the SOURCE_ID tag), or else the
           AC-3 right after the TrueHD. No core, or one under 448 kbps, is an ERROR:
           the source MKV is probably missing tracks (or use -NewDefaultTrack to make a new
           AC-3 5.1 from the TrueHD instead).
         - Other masters of 5.1 or more (DTS-HD MA, PCM...): an existing 5.1 AC-3 that
           the comparison (step 4) shows is the same mix, copied. Otherwise a new
           AC-3 5.1 (-Ac3Bitrate).
         - Stereo or mono masters: an existing lossy track with the same channel count
           (not DTS) that is the same mix, copied. Otherwise a new AAC (-AacBitrate).
         - No lossless track at all: the best lossy track (listed in its own summary
           section). AC-3, E-AC-3 or AAC is copied as-is; anything else (e.g. lossy
           DTS) is converted (AC-3 5.1 or AAC) and the original is kept as a master.
    4. Comparison: each lossy track that could be a copy or a commentary is compared
       with the main track in 7 clips of up to 60 s (one starting 5 s in, where the
       film is often quiet while commentators introduce themselves, and six spread over
       15-80% of the runtime). Both
       are mixed to mono and their loudness is measured 10 times a second. Two shares
       are counted: moments where the track is clearly LOUDER than the main track
       predicts (someone talking over the film), and moments where it is clearly
       QUIETER (something missing, e.g. an isolated score). Then:
         - median louder share across the clips 35%+ -> commentary (kept
           automatically, if stereo or mono). A commentator talks through most of the
           film (the median tolerates a couple of quiet clips); a different mix, like an
           original theatrical stereo mix, only differs in some scenes.
         - louder 3%+ in some clip, but quieter under 10% -> narration / audio
           description (dropped): the film plus a narrator, nothing removed.
         - louder and quieter both under 3% -> same mix as the main track (usable as
           the default track).
         - anything else -> a different mix (dropped).
       Every compared track is listed in the summary with its result. The cutoffs and
       clip settings are at the top of the script, for tuning.
    5. Output track order: default track, then commentary (flagged as commentary),
       then every master (main one first; none with -PassthruMasters None). Everything
       else is dropped. PCM, FLAC, ALAC and DTS-HD MA masters are stored as Opus to save
       space: 96 kbps mono, 192 stereo, 480 for 5.1, 672 for 7.1 ($OpusKbps at the top).
       Only channel-based audio Opus can hold exactly: DTS-HD MA only when ffprobe reports
       plain "DTS-HD MA" (DTS:X is object-based, and an ffprobe older than 6.1 can't tell
       them apart), and only mono, stereo, 5.1, 6.1 or 7.1 (anything else would be remapped).
       Dolby TrueHD (with Atmos or not, any channel count) and MLP are always kept as they
       are: Atmos is object-based, and a TrueHD stream carries a dialogue level (how much
       the player turns it down) that Opus has no place for.
       The original isn't kept, so the Opus track gets a track tag, ADD_BLURAYAUDIO =
       "Keep; from PCM 2.0 master" (Keep, then where it came from). When this script runs
       on a file that has it (e.g. on a finished file against itself), that track is a
       master: copied as is, never compared, dropped or converted again (only
       -PassthruMasters None drops it, like any master). Copied tracks get no tag.
       Track names: every track this script encodes (except commentaries) is named after
       what it was made from, e.g. "Opus 5.1 from DTS-HD MA", "Dolby Digital 5.1 from
       TrueHD Atmos 7.1" (the source's channels only when they differ). Copied tracks keep
       the plain name ("Dolby Digital 5.1"), except an Opus master with the Keep tag (named
       from its tag) or a track that already has a name like that (from an earlier run). A file
       made before the tag existed has none: run it against its Blu-ray source once (the
       missing tag alone makes it redo the file), and its Opus track gets the tag.
       Every other master is copied unchanged. Chapters come from the source MKV.
       Metadata comes from the file name, using Matroska's tag scheme: bracketed parts
       like " [tmdbid-1234]" are removed and trailing ".tag" parts become " [tag]".
         Episodes: "Show Name (2024) S01E04 Episode Title" -> title "Episode Title", show
                   "Show Name", season 1, episode 4, year 2024.
         Movies:   "Name, Inc. (2001) [tmdbid-12345] - 2160p.imax" -> title
                   "Name, Inc. (2001) - 2160p [imax]", year 2001.
       The file title and the video track name are set to the title.
       If the encoded MKV's audio already matches this plan, the title is skipped: the same
       tracks (codec and channels), the default and commentary flags where the plan puts
       them, and no subtitle tracks (this script's output never has any). A source copied
       into place (Encode-Batch -UseSourceVideo) whose tracks happen to line up with the plan
       still has the disc's flags and subtitles, so it's rebuilt.
    Sync: if the encoder moved the video's start time (e.g. the source video starts at
       0.5 s and the encode at 0), or dropped the source's first frames (sources that start
       mid-sequence, found by comparing frame counts), the picture is put back where it was
       in the source: when it would start too early, the VIDEO track is delayed by that much
       (mkvmerge --sync), so the audio and any subtitles keep the source's timing and nothing
       is cut; when it would start too late, every audio track is delayed instead (and .srt
       subtitles need the same delay). After muxing, each audio track's start relative to the
       video must match the source's within 50 ms.
    Duplicate commentary: a lossless track (not the main track) that is the same audio
       as a kept commentary (compared directly, both directions under 10%) is dropped;
       the lossy commentary is kept.
    6. Warns when a kept track's length in the source differs from the video by more
       than 2 s (e.g. a main track that ends early). That's how the disc is.
       Verifies the result: the tracks match the plan, each track is as long as its
       source track, the file is as long as the original, the default track is set and
       Dolby Vision survived (if the encoded video had it).

    The remux is written as "<name>.remux.mkv.partial" and only renamed once it passes
    verification; a failed one stays ".partial" for inspection (Jellyfin ignores it).
    Output without -Replace: "<name>.remux.mkv" next to the original, for review.
    Output with -Replace:    "<name>.mkv" replaced in place (an .mp4 original is
                             deleted after its .mkv replacement is verified).
    Reviewing first: run without -Replace, check the .remux.mkv files, then run again
    with -Replace. A .remux.mkv has already passed full verification, so -Replace only
    gives it a quick check (opens, has audio, same length, Dolby Vision kept) and swaps
    it in, with no source analysis or comparisons. -Force redoes it from scratch.

    Subtitles are not touched (the remux has no subtitle tracks): Convert-Subtitles.ps1 makes
    .srt files, and backs up the source's subtitle tracks. When the audio had to be
    shifted to match the encode, the summary lists the same shift for the subtitles
    (Convert-Subtitles -OffsetMs).
    New audio is encoded to temporary files in your local temp folder, which are
    deleted afterwards.

    Requires ffmpeg, ffprobe and mkvmerge (MKVToolNix) on PATH. MKVToolNix installs
    to "C:\Program Files\MKVToolNix", which is not on PATH by default.

.PARAMETER Source
    Required. The source MKV (single mode), or the root folder of the source MKV tree
    (batch mode). Must be the same kind as -Dest: both files or both folders.
    Alias: -SourceFile.
.PARAMETER Dest
    Required. The encoded .mkv or .mp4 (single mode), or the root folder of the mirrored
    encoded tree (batch mode). Can be the same as -Source (the file is rebuilt from its own audio).
    Alias: -VideoFile.
.PARAMETER SourceTrack
    Single mode only. Use this source audio track as the main track (the one the
    default track is made from) instead of auto-detecting it. Doesn't change which
    tracks are masters. Track numbers work as described under -PassthruCommentaries.
    Default: -1 (auto-detect: the master with the most channels, or the best lossy
    track if there is no lossless one).
.PARAMETER PassthruCommentaries
    Overrides which commentary tracks are kept. Without this option (the default), every
    stereo or mono track the comparison detects as commentary is kept.
      -PassthruCommentaries 2,3
          Single mode only: keep exactly these source audio tracks as commentary, copied as-is.
      -PassthruCommentaries None
          Keep no commentary (e.g. if the comparison got it wrong). Also works in batch
          mode, for every file.
    TRACK NUMBERS: 0 = the first AUDIO track in the source MKV. Video and subtitle
    tracks are not counted. Use the "Pos" column the script prints (run with -WhatIf).
      - MediaInfo's "Audio #1" is Pos 0 (subtract 1).
      - Don't use MKVToolNix track IDs: those count the video track too.
    Default: automatic (keep every detected commentary).
.PARAMETER PassthruTitles
    Titles for the tracks given as numbers in -PassthruCommentaries, one per track, in
    the same order. Separate them with commas, and use double quotes (needed for names
    with an apostrophe):
      -PassthruCommentaries 2,3 -PassthruTitles "Director's Commentary","Cast Commentary"
    Only works with track numbers (not with None, and not in batch mode).
    Default: "Commentary1", "Commentary2", ... in the order given (automatic: in the source's
    order), matching Convert-Subtitles' "<name>.en.Commentary1.srt", ...
.PARAMETER PassthruMasters
    Auto (the default): keep every lossless master. None: keep no masters, only the default
    track (and any commentary), e.g. for a 1080p copy whose 2160p file has the masters
    (Encode-Batch does this for the 1080p copy of a title kept as Dolby Vision 7, along with
    -PassthruCommentaries None). Works in single and batch mode.
.PARAMETER DestFilter
    Batch mode only: process only the matched encodes whose file name matches this wildcard,
    e.g. '* - 1080p.mkv' for the 1080p copies of titles kept as Dolby Vision 7.
    Default: * (all).
.PARAMETER NewDefaultTrack
    Always make a new default track from the main track (AC-3 5.1 at -Ac3Bitrate for 5.1 or
    more, AAC for stereo or mono), instead of copying the TrueHD's AC-3 core or an existing
    track that's the same mix. E.g. for a disc whose AC-3 core is under 448 kbps (normally an
    error). Works in single and batch mode. Default: off.
    A new AC-3 made from a TrueHD that has an AC-3 core gets the core's playback metadata
    (dialogue level, downmix levels and mode: they're in the AC-3 stream itself, not the
    container), so it plays at the same loudness as the core and the TrueHD. With no core, it
    gets the TrueHD's own dialogue level (what eac3to shows as dialnorm) instead. Without it,
    ffmpeg writes its defaults (dialogue level -31, i.e. no attenuation: typically several dB
    louder than the disc's tracks). The core's dynamic range compression values can't be
    carried over (ffmpeg's AC-3 encoder doesn't write them).
.PARAMETER LossyPerMaster
    A lossy track for EVERY lossless master, not just the main one: e.g. a disc with a Japanese
    TrueHD 5.1 and an English TrueHD 2.0 gets an AC-3 5.1 and an AAC 2.0, so viewers can switch
    between the two mixes. Each is made like the default track: the master's own AC-3 core
    copied when it's good enough, else a new track encoded from the master: AC-3 (with the
    core's dialogue level and downmix settings, or the TrueHD's own dialogue level) for surround
    and for a stereo TrueHD (-Ac3StereoBitrate, so it plays at the same loudness as the rest:
    ffmpeg's AAC can't carry a dialogue level); AAC for other stereo masters. A core under
    -CoreMinKbps (or missing) is re-encoded instead of being an error. The lossy tracks come
    first, the main master's first (see -FewestChannelsFirst), and that one is the default.
    The masters are still kept unless -PassthruMasters None. A master's own lossy core isn't
    also kept as a commentary. Works in single and batch mode.
.PARAMETER FewestChannelsFirst
    Order the lossy tracks from fewest channels to most, so the one with the fewest (e.g. the
    stereo mix) comes first and is the default. Mainly with -LossyPerMaster; without it there's
    only one lossy track. Works in single and batch mode.
.PARAMETER AacBitrate
    AAC bitrate in kbps for a new default track made from a stereo source.
    Mono sources are capped at 256 (AAC's per-channel limit).
    Allowed: 96-576. Default: 512.
.PARAMETER Ac3Bitrate
    AC-3 (Dolby Digital) bitrate in kbps for a new 5.1 default track.
    Allowed: 384, 448, 512, 576, 640 (640 is AC-3's maximum). Default: 640.
.PARAMETER Ac3StereoBitrate
    Bitrate (kbps) of a new AC-3 2.0 track: with -LossyPerMaster, a stereo TrueHD master's lossy
    track. Default: 320
.PARAMETER DialNorm
    The dialogue level (dB) written on a new AC-3 track, for when there's no AC-3 core to copy
    it from (e.g. the core was dropped from the source MKV): players turn an AC-3 down by -31 minus
    this, so -27 plays 4 dB quieter than -31. Find the disc's value with eac3to: its track list
    shows "dialnorm: -27dB" for TrueHD and AC-3 tracks. Overrides the core's when both exist.
    Allowed: -31 to -1. Default: the core's, else -31 (ffmpeg's default: no attenuation).
.PARAMETER AudioLanguage
    ISO 639-2 three-letter language tag written on every audio track.
    Default: eng.
.PARAMETER Replace
    Replace each original with its remux once it passes verification ("<name>.mkv";
    an .mp4 original is deleted). Uses an existing "<name>.remux.mkv" from an earlier
    run if there is one (after a quick check, without redoing any analysis); otherwise
    the remux is created first.
    Default: off (writes "<name>.remux.mkv" next to the original).
.PARAMETER SourceStartFrames
    Single mode only: the encode's first frame is this frame of the source (0 = the first),
    measured elsewhere (Encode-Batch passes compare_encode's alignment). Used for the sync
    instead of the frame-count difference, which can't tell frames missing at the start from
    ones missing elsewhere.
    Default: -1 (work it out from the frame counts).
.PARAMETER LogPath
    Where to write the log: everything shown on screen, then the summary. An existing
    log is added to, not replaced (a rerun of the same title keeps the earlier run).
    Default: "Add-BluRayAudio <date> <time>.log" on your Desktop.
.PARAMETER Plumbing
    For other scripts (Encode-Batch uses it). Single files only. Nothing is shown; the
    log gets it all (see -LogPath), and stdout gets one line of JSON when done:
      Status        Done, Skipped, Planned (with -WhatIf) or Failed
      Message       what happened, or why it failed
      Output        the file with the new audio
      Summary       e.g. "Dolby Digital 5.1 (default) + TrueHD Atmos 7.1 (master) + 1 commentary"
      Tracks        the output audio tracks in order: Track, Role (default, commentary or
                    master), Name, Codec, Channels, Kbps, Title, Made (copied or encoded),
                    SourceTrack and SourceName (the source track it came from), Keep (has
                    the Keep tag)
      Dropped       source tracks not kept: SourceTrack, Name, Channels, Kbps, Title,
                    Reason, and the comparison's Louder/Quieter/Median shares if compared
      SyncMs        how far the encode's picture is from the source's (negative = early);
                    DroppedFrames: video frames the encoder dropped at the start
      VideoDelayMs  how much the video track was delayed to fix it (0 = none)
      AudioShiftMs  how much the audio tracks were delayed instead (0 = none)
      SubtitleShiftMs  the shift .srt subtitles from the source need: AudioShiftMs
      SubtitleShift what to do with OCR'd subtitles when the audio was shifted, or ""
      NoLossless    true if the source had no lossless track
      Warnings      every warning, "SUBTITLES TO FIX: ..." first when there is a shift
      LogPath       where the log went
    Exit code: 0, or 1 if anything failed (also reported as Status Failed).
    Default: off.
.PARAMETER Force
    Redo remuxes even if a .remux.mkv exists (overwriting it, also with -Replace), even
    if the encoded MKV's audio already matches the plan.
    Default: off.
.PARAMETER WhatIf
    Built-in PowerShell switch. Show the matching, the comparisons and every plan,
    including the exact ffmpeg and mkvmerge commands, without writing anything.

.EXAMPLE
    .\Add-BluRayAudio.ps1 -Source 'S:\Sources\Shows' -Dest 'L:\Library\Shows' -WhatIf
    Previews the whole tree.
.EXAMPLE
    .\Add-BluRayAudio.ps1 -Source 'S:\Sources\Shows' -Dest 'L:\Library\Shows' -Replace
    Processes the whole tree, replacing the encoded files in place.
.EXAMPLE
    .\Add-BluRayAudio.ps1 -Source '.\sources\Movie.mkv' -Dest '.\encodes\Movie.mkv' -PassthruCommentaries 3 -PassthruTitles "Director's Commentary"
    Single pair, keeping the source's 4th audio track (Pos 3) as a titled commentary.
.EXAMPLE
    .\Add-BluRayAudio.ps1 -Source 'S:\Sources\Movies' -Dest 'L:\Library\Movies' -DestFilter '* - 1080p.mkv' -PassthruMasters None -PassthruCommentaries None -Replace
    Strips the 1080p copies (of titles kept as Dolby Vision 7) down to their default track.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][Alias('SourceFile')][string]$Source,
    [Parameter(Mandatory)][Alias('VideoFile')][string]$Dest,
    [int]$SourceTrack = -1,
    [string[]]$PassthruCommentaries = @(),
    [string[]]$PassthruTitles = @(),
    [ValidateSet('Auto', 'None')][string]$PassthruMasters = 'Auto',
    [switch]$NewDefaultTrack,
    [switch]$LossyPerMaster,
    [switch]$FewestChannelsFirst,
    [string]$DestFilter = '*',
    [ValidateRange(96, 576)][int]$AacBitrate = 512,
    [ValidateSet(384, 448, 512, 576, 640)][int]$Ac3Bitrate = 640,
    [ValidateSet(192, 224, 256, 320, 384, 448, 512, 576, 640)][int]$Ac3StereoBitrate = 320,
    [ValidateRange(-31, -1)][int]$DialNorm = -31,
    [ValidatePattern('^[a-z]{3}$')][string]$AudioLanguage = 'eng',
    [switch]$Replace,
    [int]$SourceStartFrames = -1,
    [string]$LogPath = '',
    [switch]$Plumbing,
    [switch]$Force
)

# Defaults from the settings file (encode-settings.ini) for parameters not given, and paths
# as typed or tab-completed: Shared.ps1, next to this script.
if (-not [IO.File]::Exists((Join-Path $PSScriptRoot 'Shared.ps1'))) { throw "Shared.ps1 not found next to this script ($PSScriptRoot); keep the scripts together." }
. (Join-Path $PSScriptRoot 'Shared.ps1')
$script:SettingsUsed = @(Get-ScriptSettings $MyInvocation.MyCommand $PSBoundParameters)
foreach ($setting in $script:SettingsUsed) { Set-Variable -Name $setting.Name -Value $setting.Value -WhatIf:$false }
$Source = Resolve-InputPath $Source; $Dest = Resolve-InputPath $Dest; $LogPath = Resolve-InputPath $LogPath

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$script:Cmdlet = $PSCmdlet

# ---- Tunables (adjust after testing on your discs) ----
$CommentaryMinMedian  = 35    # median louder share across the clips at or above: commentary.
                              # A commentator talks through most of the film; the median
                              # tolerates a couple of quiet clips, while a different mix (e.g.
                              # an original theatrical stereo mix) only differs in some scenes.
$NarrationMinPercent  = 3     # louder share at or above (in any clip): narration...
$NarrationMaxQuieter  = 10    # ...if its quieter share stays below this (nothing removed)
$SameMixMaxPercent    = 3     # louder and quieter shares both below this: same mix
$CommentaryCopyMaxPercent = 10  # lossless track vs a kept commentary, both below this: a copy of it
$CoreMinKbps          = 448   # minimum bitrate for a TrueHD's AC-3 core
# Opus bitrates (kbps) for channel-based lossless masters (PCM, FLAC, ALAC, DTS-HD MA): 96
# kbps per full channel (the LFE costs next to nothing): Xiph's top recommendation for
# stereo (128) x1.5 for headroom, the same for every layout. libopus allows at most 256 kbps
# per channel.
$OpusKbps = @{ 1 = 96; 2 = 192; 6 = 480; 8 = 672 }
$CheckClipCount       = 6     # comparison clips per title, spread over 15-80% of the runtime...
$CheckOpeningClip     = $true # ...plus one starting 5 s in: the opening is often quiet in the
                              # film, while commentators introduce themselves right away
$CheckClipSeconds     = 60    # longest clip length

# Note: PowerShell variable names are case-insensitive, so names in the same scope
# differ by more than case. Property shorthand like "ForEach-Object Name" is avoided:
# it honors -WhatIf and then returns nothing ("ForEach-Object { $_.Name }" is used).

# ================================================================ output and log

# Everything shown is also kept for the log (written at the end). With -Plumbing nothing is
# shown: under "powershell -File", Write-Host and warnings land on stdout, which has to hold
# only the JSON result line. Warnings are also collected for that result.
$script:LogLines = [Collections.Generic.List[string]]::new()
$script:Warnings = [Collections.Generic.List[string]]::new()
$script:LogLines.Add(('Add-BluRayAudio {0:yyyy-MM-dd HH:mm:ss}' -f (Get-Date)))

function Write-Host {
    param([Parameter(Position = 0, ValueFromPipeline)][object]$Object = '',
          [ConsoleColor]$ForegroundColor, [ConsoleColor]$BackgroundColor, [switch]$NoNewline)
    process {
        foreach ($l in ("$Object" -split "`r?`n")) { $script:LogLines.Add($l) }
        if (-not $Plumbing) { Microsoft.PowerShell.Utility\Write-Host @PSBoundParameters }
    }
}

function Write-Warning {
    param([Parameter(Position = 0, Mandatory)][string]$Message)
    $script:Warnings.Add($Message)
    $script:LogLines.Add("WARNING: $Message")
    if (-not $Plumbing) { Microsoft.PowerShell.Utility\Write-Warning $Message }
}

# Tables (Format-Table | Out-Host) go through Write-Host, so they reach the log too.
function Out-Host {
    param([Parameter(ValueFromPipeline)]$InputObject)
    begin { $items = [Collections.Generic.List[object]]::new() }
    process { $items.Add($InputObject) }
    end {
        $text = ($items | Out-String -Width 250).TrimEnd()
        foreach ($l in ($text -split "`r?`n")) { Write-Host $l }
    }
}

# -Plumbing: runs ffmpeg or mkvmerge with its output going to the log instead of the screen
# (progress lines left out). Without -Plumbing the tools are run directly, so their output
# shows live. Check $LASTEXITCODE afterwards either way.
function Invoke-ToolLogged([string]$Exe, [string[]]$ArgList) {
    $eap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'   # stderr lines arrive as error records under 2>&1
    try {
        & $Exe @ArgList 2>&1 | ForEach-Object {
            foreach ($l in ("$_" -split "`r|`n")) {
                if ($l.Trim() -and $l -notmatch '^\s*(Progress: \d+%|size=|frame=)') { $script:LogLines.Add("    $l") }
            }
        }
    } finally { $ErrorActionPreference = $eap }
}

# ================================================================ helpers

function Get-Tool([string]$ToolName) {
    $cmd = Get-Command $ToolName -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $cmd) { throw "'$ToolName' was not found on PATH. Install it or add its folder to PATH." }
    return $cmd.Source
}

function Get-Field($Object, [string]$FieldName) {
    if ($null -eq $Object) { return $null }
    $prop = $Object.PSObject.Properties[$FieldName]
    if ($prop) { return $prop.Value } else { return $null }
}

function ConvertTo-Number($Value) {
    $n = 0.0
    $ok = [double]::TryParse([string]$Value, [Globalization.NumberStyles]::Float,
        [Globalization.CultureInfo]::InvariantCulture, [ref]$n)
    if ($ok) { return $n } else { return 0.0 }
}

function Get-ChannelLabel([int]$Channels) {
    switch ($Channels) {
        8 { return '7.1' }
        7 { return '6.1' }
        6 { return '5.1' }
        2 { return '2.0' }
        1 { return '1.0' }
    }
    return "$Channels ch"
}

function Get-FriendlyName([string]$CodecName, [string]$CodecProfile) {
    if ($CodecName -in @('dts', 'truehd') -and $CodecProfile -and $CodecProfile -ne 'unknown' -and $CodecProfile -notmatch '^-?\d+$') {
        return $CodecProfile   # e.g. "DTS-HD MA", "DTS-HD MA + DTS:X", "Dolby TrueHD + Dolby Atmos"
    }
    switch -Regex ($CodecName) {
        '^truehd$' { return 'Dolby TrueHD' }
        '^dts$'    { return 'DTS' }
        '^ac3$'    { return 'Dolby Digital' }
        '^eac3$'   { return 'Dolby Digital Plus' }
        '^flac$'   { return 'FLAC' }
        '^alac$'   { return 'ALAC' }
        '^mlp$'    { return 'Meridian Lossless Packing' }
        '^opus$'   { return 'Opus' }
        '^aac$'    { return 'AAC' }
        '^pcm_'    { return 'PCM' }
    }
    return $CodecName.ToUpper()
}

function Test-Lossless([string]$CodecName, [string]$CodecProfile) {
    if ($CodecName -match '^(truehd|mlp|flac|alac|pcm_.*)$') { return $true }
    if ($CodecName -eq 'dts' -and $CodecProfile -like 'DTS-HD MA*') { return $true }
    return $false
}

function Format-Arg([string]$Arg) {
    if ($Arg -eq '' -or $Arg -match '[\s"]') { return '"' + ($Arg -replace '"', '\"') + '"' }
    return $Arg
}

function Format-Command([string]$Exe, [string[]]$ArgList) {
    return (Format-Arg $Exe) + ' ' + (($ArgList | ForEach-Object { Format-Arg $_ }) -join ' ')
}

function Get-Streams([string]$File) {
    $json = & $script:ffprobe -v error -show_streams -of json $File | Out-String
    if ($LASTEXITCODE -ne 0) { throw "ffprobe failed on $File" }
    return @((ConvertFrom-Json $json).streams)
}

function Get-Format([string]$File) {
    $json = & $script:ffprobe -v error -show_format -of json $File | Out-String
    if ($LASTEXITCODE -ne 0) { throw "ffprobe failed on $File" }
    return (ConvertFrom-Json $json).format
}

# mkvmerge's view of a file's tracks (its track IDs are what mkvmerge options use).
function Get-MkvTracks([string]$File) {
    $json = & $script:mkvmerge -J $File | Out-String
    if ($LASTEXITCODE -ne 0) { throw "mkvmerge couldn't read $File" }
    return @((ConvertFrom-Json $json).tracks)
}

# Length of one stream in seconds: ffprobe's duration, or the DURATION tag muxers and
# mkvmerge write into MKVs (e.g. "00:43:00.586666666"). 0 if unknown.
function Get-StreamSeconds($Stream) {
    $secs = ConvertTo-Number (Get-Field $Stream 'duration')
    if ($secs -gt 0) { return $secs }
    $tags = Get-Field $Stream 'tags'
    foreach ($key in @('DURATION', 'DURATION-eng')) {
        $text = [string](Get-Field $tags $key)
        if ($text -match '^(\d+):(\d{2}):(\d{2}(?:\.\d+)?)$') {
            return [int]$Matches[1] * 3600 + [int]$Matches[2] * 60 + (ConvertTo-Number $Matches[3])
        }
    }
    return 0.0
}

# e.g. 2580.5867 -> "0:43:00.587"
function Format-Duration([double]$Seconds) {
    return [TimeSpan]::FromSeconds($Seconds).ToString('h\:mm\:ss\.fff')
}

# Number of frames in a video stream: the NUMBER_OF_FRAMES tag mkvmerge (and others) write
# (instant), else ffprobe counts the packets (reads the whole file, so a few seconds on a
# local disk, longer over the network).
function Get-FrameCount([string]$File, $VideoStream) {
    $tags = Get-Field $VideoStream 'tags'
    foreach ($key in @('NUMBER_OF_FRAMES', 'NUMBER_OF_FRAMES-eng')) {
        $n = ConvertTo-Number (Get-Field $tags $key)
        if ($n -gt 0) { return [long]$n }
    }
    $out = (& $script:ffprobe -v error -select_streams v:0 -count_packets -show_entries stream=nb_read_packets -of csv=p=0 $File | Out-String).Trim()
    return [long](ConvertTo-Number $out)
}

# Seconds per frame from "24000/1001"-style rates (0 if unknown).
function Get-FrameSeconds($VideoStream) {
    foreach ($key in @('r_frame_rate', 'avg_frame_rate')) {
        $rate = [string](Get-Field $VideoStream $key)
        if ($rate -match '^(\d+)/(\d+)$' -and [double]$Matches[1] -gt 0) {
            return [double]$Matches[2] / [double]$Matches[1]
        }
    }
    return 0.0
}

# Seconds per counted frame: Frames over Seconds (a video stream's count and length), snapped to
# a standard rate (field rates included) when within 0.2% of one. 0 if either is missing.
function Get-CountedFrameSeconds([double]$Frames, [double]$Seconds) {
    if ($Frames -le 0 -or $Seconds -le 0) { return 0.0 }
    $rate = $Frames / $Seconds
    foreach ($std in @((24000 / 1001), 24, 25, (30000 / 1001), 30, 48, 50, (60000 / 1001), 60)) {
        if ([Math]::Abs($rate / $std - 1) -lt 0.002) { return 1 / $std }
    }
    return 1 / $rate
}

function Test-DolbyVision($VideoStream) {
    $sideData = @(Get-Field $VideoStream 'side_data_list')
    return [bool](@($sideData | Where-Object { (Get-Field $_ 'side_data_type') -like 'DOVI*' }).Count)
}

# The track tag this script puts on a master it converted (e.g. PCM stored as Opus), whose
# original isn't kept: ADD_BLURAYAUDIO = "Keep; from <the master>". A track with it counts as a
# master on a later run (copied as is, never dropped or converted again). Returns its value, or ''.
# (ffprobe may show the name with a language suffix, e.g. "ADD_BLURAYAUDIO-eng".)
$KeepTagName = 'ADD_BLURAYAUDIO'
function Get-KeepTag($Stream) {
    $tags = Get-Field $Stream 'tags'
    if (-not $tags) { return '' }
    foreach ($p in $tags.PSObject.Properties) {
        if ($p.Name -match "^$KeepTagName(-[A-Za-z]{2,3})?$" -and [string]$p.Value -match '^\s*Keep\b') { return [string]$p.Value }
    }
    return ''
}

# "codec channels" for each audio stream, e.g. "ac3 6", "truehd 8", plus " keep" for a track with
# the Keep tag ("opus 2 keep"); compared with the plan.
function Get-AudioLayout($Streams) {
    return @($Streams | Where-Object { $_.codec_type -eq 'audio' } |
        ForEach-Object { "$($_.codec_name) $([int]$_.channels)$(if (Get-KeepTag $_) { ' keep' })" })
}

# mkvmerge --tags file for one track: the Keep tag.
function Get-KeepTagXml([string]$Value) {
    "<?xml version=`"1.0`" encoding=`"UTF-8`"?>`n<Tags><Tag><Targets></Targets><Simple><Name>$KeepTagName</Name><String>$([Security.SecurityElement]::Escape($Value))</String></Simple></Tag></Tags>"
}

# One planned output audio track.
#   From:   'source' (copied from the source MKV) or 'encode' (made with ffmpeg)
#   Layout: what ffprobe should report for it afterwards
function New-OutputTrack([string]$From, [int]$SrcPos, [string]$Codec, [int]$Kbps, [int]$Ac,
                         [string]$Title, [string]$Note, [string]$Layout) {
    return [pscustomobject]@{
        From = $From; SrcPos = $SrcPos; Codec = $Codec; Kbps = $Kbps; Ac = $Ac
        Title = $Title; Note = $Note; Layout = $Layout
        IsDefault = $false; IsCommentary = $false; TempFile = ''; KeepTag = ''; TagsFile = ''
        EncArgs = @()
    }
}

# A TrueHD track's dialogue levels, from its first major sync's channel_meaning(): one per
# presentation (2ch, 6ch, 8ch), in dB (-1 to -63), or 0 where it isn't set (stored 0 = -31,
# no adjustment). This is what eac3to shows as "dialnorm". Reads about a second of the track.
# Layout (Dolby TrueHD high-level bitstream description; the truehd crate): format_sync
# 0xF8726FBA, format_info 32, signature 0xB752, flags 16, reserved 16, rate 16, substream
# fields 16, then channel_meaning: heavy DRC gain 6, 3 control flags + 1 reserved, DRC gain 7,
# 2ch dialogue norm 6, 2ch mix 6, 6ch dialogue norm 5, 6ch mix 6, 6ch format 5, 8ch dialogue norm 5.
function Read-TrueHdDialNorm([byte[]]$b) {
    for ($i = 0; $i -lt $b.Length - 26; $i++) {
        if ($b[$i] -ne 0xF8 -or $b[$i + 1] -ne 0x72 -or $b[$i + 2] -ne 0x6F -or $b[$i + 3] -ne 0xBA) { continue }
        if ($b[$i + 8] -ne 0xB7 -or $b[$i + 9] -ne 0x52) { continue }   # signature
        $base = ($i + 18) * 8
        $get = { param([int]$off, [int]$n) $v = 0; for ($k = 0; $k -lt $n; $k++) { $p = $base + $off + $k; $v = ($v -shl 1) -bor (($b[[int][Math]::Floor($p / 8)] -shr (7 - ($p % 8))) -band 1) }; $v }
        return [pscustomobject]@{ D2 = -(& $get 17 6); D6 = -(& $get 29 5); D8 = -(& $get 45 5) }
    }
    $null
}
function Get-TrueHdDialNorm([string]$File, [int]$Pos) {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('abr-' + [guid]::NewGuid().ToString('N') + '.thd')
    try {
        # (-v quiet and 'Continue': under 'Stop', Windows PowerShell turns any line ffmpeg writes to
        # stderr, such as the raw TrueHD muxer's harmless timestamp warnings, into an error)
        $ErrorActionPreference = 'Continue'
        & $script:ffmpeg -v quiet -nostdin -i $File -map "0:a:$Pos" -c copy -t 1 -f truehd -y $tmp 2>$null | Out-Null
        if (-not [IO.File]::Exists($tmp)) { return $null }
        Read-TrueHdDialNorm ([IO.File]::ReadAllBytes($tmp))
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue -WhatIf:$false }
}

# An AC-3 track's playback metadata, from its first frame's header (BSI): what MediaInfo
# shows as Dialog Normalization, cmixlev, surmixlev, dmixmod, ltrt/loro levels. Returns
# ffmpeg AC-3 encoder options that write the same values, plus a summary; $null if it can't
# be read. Reads about a second of the track (ffmpeg -c copy to a temp .ac3).
function Get-Ac3Metadata([string]$File, [int]$Pos) {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('abr-' + [guid]::NewGuid().ToString('N') + '.ac3')
    try {
        $ErrorActionPreference = 'Continue'   # (see Get-TrueHdDialNorm)
        & $script:ffmpeg -v quiet -nostdin -i $File -map "0:a:$Pos" -c copy -t 1 -f ac3 -y $tmp 2>$null | Out-Null
        if (-not [IO.File]::Exists($tmp)) { return $null }
        $b = [IO.File]::ReadAllBytes($tmp)
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue -WhatIf:$false }
    $start = -1
    for ($i = 0; $i -lt $b.Length - 16; $i++) { if ($b[$i] -eq 0x0B -and $b[$i + 1] -eq 0x77) { $start = $i; break } }
    if ($start -lt 0) { return $null }
    $st = @{ Pos = ($start + 2) * 8 }
    $bits = { param([int]$n) $v = 0; for ($k = 0; $k -lt $n; $k++) { $p = $st.Pos; $v = ($v -shl 1) -bor (($b[[int][Math]::Floor($p / 8)] -shr (7 - ($p % 8))) -band 1); $st.Pos++ }; $v }
    [void](& $bits 16)                     # crc1
    [void](& $bits 8)                      # fscod, frmsizecod
    $bsid = & $bits 5
    if ($bsid -gt 8) { return $null }      # (E-AC-3 or not AC-3)
    [void](& $bits 3)                      # bsmod
    $acmod = & $bits 3
    $cmix = -1; $smix = -1
    if (($acmod -band 1) -and $acmod -ne 1) { $cmix = & $bits 2 }
    if ($acmod -band 4) { $smix = & $bits 2 }
    if ($acmod -eq 2) { [void](& $bits 2) }    # dsurmod
    [void](& $bits 1)                      # lfeon
    $dialnorm = & $bits 5
    if (& $bits 1) { [void](& $bits 8) }   # compr (DRC: can't be written by ffmpeg)
    if (& $bits 1) { [void](& $bits 8) }   # langcod
    if (& $bits 1) { [void](& $bits 7) }   # mixlevel, roomtyp
    if ($acmod -eq 0) {
        [void](& $bits 5); if (& $bits 1) { [void](& $bits 8) }; if (& $bits 1) { [void](& $bits 8) }; if (& $bits 1) { [void](& $bits 7) }
    }
    [void](& $bits 2)                      # copyrightb, origbs
    $x = $null
    if ($bsid -eq 6 -and (& $bits 1)) {    # alternate BSI: extended downmix info
        $x = @{ Mode = (& $bits 2); LtRtC = (& $bits 3); LtRtS = (& $bits 3); LoRoC = (& $bits 3); LoRoS = (& $bits 3) }
    }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $cTab = @(0.707, 0.595, 0.5)                                   # cmixlev: -3, -4.5, -6 dB
    $sTab = @(0.707, 0.5, 0.0)                                     # surmixlev: -3, -6 dB, off
    $xTab = @(1.414, 1.189, 1.0, 0.841, 0.707, 0.595, 0.5, 0.0)    # extended: +3 .. -6 dB, off
    $dbTab = @('+3', '+1.5', '0', '-1.5', '-3', '-4.5', '-6', 'off')
    $a = @('-dialnorm', "-$(if ($dialnorm -eq 0) { 31 } else { $dialnorm })")
    $sum = @("dialnorm -$(if ($dialnorm -eq 0) { 31 } else { $dialnorm }) dB")
    if ($cmix -ge 0 -and $cmix -le 2) { $a += @('-center_mixlev', $cTab[$cmix].ToString($inv)); $sum += "center mix $(@('-3', '-4.5', '-6')[$cmix]) dB" }
    if ($smix -ge 0 -and $smix -le 2) { $a += @('-surround_mixlev', $sTab[$smix].ToString($inv)); $sum += "surround mix $(@('-3 dB', '-6 dB', 'off')[$smix])" }
    if ($x) {
        $a += @('-dmix_mode', "$($x.Mode)")
        # (codes 0-2 are reserved for the surround levels: left to ffmpeg's default)
        $a += @('-ltrt_cmixlev', $xTab[$x.LtRtC].ToString($inv), '-loro_cmixlev', $xTab[$x.LoRoC].ToString($inv))
        if ($x.LtRtS -ge 3) { $a += @('-ltrt_surmixlev', $xTab[$x.LtRtS].ToString($inv)) }
        if ($x.LoRoS -ge 3) { $a += @('-loro_surmixlev', $xTab[$x.LoRoS].ToString($inv)) }
        $sum += "downmix mode $(@('not indicated', 'Lt/Rt', 'Lo/Ro', 'Pro Logic II')[$x.Mode]), Lt/Rt $($dbTab[$x.LtRtC])/$($dbTab[$x.LtRtS]) dB, Lo/Ro $($dbTab[$x.LoRoC])/$($dbTab[$x.LoRoS]) dB"
    }
    [pscustomobject]@{ Args = $a; Summary = ($sum -join ', ') }
}

# e.g. "audio 3: Dolby Digital 2.0, 192 kbps, 'Stereo'"
function Get-TrackDesc($Track) {
    $desc = "audio $($Track.Pos): $($Track.Name) $(Get-ChannelLabel $Track.Channels)"
    if ($Track.BitRate -gt 0) { $desc += ", $([math]::Round($Track.BitRate / 1000)) kbps" }
    if ($Track.Title) { $desc += ", '$($Track.Title)'" }
    return $desc
}

# Opus bitrate for a channel count: the table above, else 64 kbps per channel.
function Get-OpusKbps([int]$Channels) {
    if ($OpusKbps.ContainsKey($Channels)) { return $OpusKbps[$Channels] }
    return [Math]::Min(256 * $Channels, 64 * [Math]::Max(1, $Channels))
}

# A source track's short name for track names: "Opus 5.1 from <this>".
function Get-SourceLabel([string]$Name) {
    switch ($Name) {
        'Dolby TrueHD + Dolby Atmos' { return 'TrueHD Atmos' }
        'Dolby TrueHD'               { return 'TrueHD' }
        'DTS-HD MA + DTS:X'          { return 'DTS:X' }
        'DTS-HD MA + DTS:X IMAX'     { return 'DTS:X IMAX' }
        'PCM'                        { return 'LPCM' }
        'Meridian Lossless Packing'  { return 'MLP' }
    }
    $Name
}

# Names the planned tracks after where they came from (see "Track names" in the help).
function Set-SourceTitles($Outputs, $Audio) {
    foreach ($o in $Outputs) {
        if ($o.IsCommentary) { continue }
        $s = $Audio[$o.SrcPos]
        if ($o.From -eq 'encode') {
            $outCh = [int](($o.Layout -split ' ')[1])
            $from = Get-SourceLabel $s.Name
            if ($s.Channels -ne $outCh) { $from += " $(Get-ChannelLabel $s.Channels)" }
            $o.Title = "$($o.Title) from $from"
        } elseif ($s.Keep -and $s.Keep -match '\bfrom (.+?) (\d\.\d|\d+ ch) master\s*$') {
            # An Opus master from an earlier run: its tag says what it was made from.
            $o.Title = "$($o.Title) from $(Get-SourceLabel $Matches[1])"
        } elseif ($s.Title -and $s.Title -like "$($o.Title) from *") {
            $o.Title = $s.Title
        }
    }
}

# Why a lossless master can't be stored as Opus ('' = it can). Opus is for channel-based
# audio with nothing Opus can't hold:
#   - TrueHD (and MLP, its predecessor): kept. Atmos is object-based, and a TrueHD stream's
#     dialogue level (how much the player turns it down) has no place in Opus: the Opus
#     track would play louder than the disc's other tracks.
#   - DTS-HD MA: only when ffprobe says plain "DTS-HD MA". DTS:X is object-based, and
#     ffprobe only tells the two apart from 6.1 on (older ones say "DTS-HD MA" for both).
#   - PCM, FLAC, ALAC: yes.
#   - Only mono, stereo, 5.1, 6.1 and 7.1: other layouts (wide or height channels, 3.0,
#     quad...) would be remapped.
function Get-OpusBlocker($Track) {
    if (-not $Track.Lossless) { return 'not lossless' }
    switch -Regex ($Track.Codec) {
        '^(pcm_.*|flac|alac)$' { break }
        '^dts$' {
            if ($Track.Profile -ne 'DTS-HD MA') { return "$($Track.Name): object-based, or not plain DTS-HD MA" }
            if (-not $script:FfprobeKnowsDtsX) { return "ffprobe $($script:FfprobeVersion) can't tell DTS:X from DTS-HD MA (6.1 or later can)" }
            break
        }
        '^truehd$' { return "TrueHD: Opus can't carry its dialogue level$(if ($Track.Name -match 'Atmos') { ' (and Atmos is object-based)' })" }
        '^mlp$' { return 'MLP: kept like TrueHD' }
        default { return "$($Track.Codec) isn't converted" }
    }
    if ($Track.Layout) {
        if (@('mono', 'stereo', '5.1', '5.1(side)', '6.1', '7.1') -notcontains $Track.Layout) { return "channel layout $($Track.Layout) (Opus would remap it)" }
    } elseif (@(1, 2, 6, 8) -notcontains $Track.Channels) {
        return "$($Track.Channels) channels with no layout"
    }
    ''
}

# Whether this ffprobe tells DTS:X from DTS-HD MA (added to FFmpeg in March 2023, released in
# 6.1): from its version, or for a build from git, its date.
function Test-FfprobeKnowsDtsX {
    $script:FfprobeVersion = 'of unknown version'
    try { $v = [string](& $script:ffprobe -version 2>$null | Select-Object -First 1) } catch { return $false }
    if ($v -match 'version\s+(\S+)') { $script:FfprobeVersion = $Matches[1] }
    if ($v -match 'version\s+n?(\d+)\.(\d+)') { return ([version]"$($Matches[1]).$($Matches[2])" -ge [version]'6.1') }
    if ($v -match '(20\d\d)-?([01]\d)-?([0-3]\d)') { return ([int]"$($Matches[1])$($Matches[2])$($Matches[3])" -ge 20230401) }
    $false
}

function New-Result([string]$Status, [string]$Message) {
    return [pscustomobject]@{ Status = $Status; Message = $Message }
}

# Loudness of one audio track over a clip, 10 values per second (dB). The track is mixed
# to mono first, so where the dialogue sits (centre vs left/right) doesn't matter.
# The values go through a tiny temp file in the local Windows temp folder.
function Get-LoudnessCurve([string]$File, [int]$AudioPos, [double]$Start, [double]$Length) {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('abr-' + [guid]::NewGuid().ToString('N') + '.f32')
    $inv = [Globalization.CultureInfo]::InvariantCulture
    try {
        & $script:ffmpeg -v error -nostdin -ss $Start.ToString($inv) -t $Length.ToString($inv) -i $File `
            -map "0:a:$AudioPos" -af 'aformat=channel_layouts=mono,aeval=val(0)*val(0),aresample=10:filter_size=256' `
            -f f32le -y $tmp
        if ($LASTEXITCODE -ne 0) { throw "ffmpeg failed measuring audio track $AudioPos" }
        $bytes = [IO.File]::ReadAllBytes($tmp)
        $count = [int][Math]::Floor($bytes.Length / 4)
        $curve = New-Object double[] $count
        for ($i = 0; $i -lt $count; $i++) {
            $power = [double][BitConverter]::ToSingle($bytes, $i * 4)
            if ($power -lt 1e-9) { $power = 1e-9 }
            $curve[$i] = 10 * [Math]::Log10($power)
        }
        return ,$curve
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue -WhatIf:$false
    }
}

# Share (%) of moments where $Other is more than 6 dB louder than predicted from $Main
# (a straight-line fit of Other's loudness against Main's). Swap the arguments to count
# moments where Other is quieter than predicted.
function Get-ExtraSoundPercent([double[]]$Main, [double[]]$Other) {
    $count = [Math]::Min($Main.Length, $Other.Length)
    if ($count -lt 10) { return 0.0 }
    $sumM = 0.0; $sumO = 0.0
    for ($i = 0; $i -lt $count; $i++) { $sumM += $Main[$i]; $sumO += $Other[$i] }
    $meanM = $sumM / $count; $meanO = $sumO / $count
    $cov = 0.0; $varM = 0.0
    for ($i = 0; $i -lt $count; $i++) {
        $dm = $Main[$i] - $meanM
        $cov += $dm * ($Other[$i] - $meanO)
        $varM += $dm * $dm
    }
    $slope = 0.0
    if ($varM -gt 0) { $slope = $cov / $varM }
    $offset = $meanO - $slope * $meanM
    $louder = 0
    for ($i = 0; $i -lt $count; $i++) {
        if ($Other[$i] - ($offset + $slope * $Main[$i]) -gt 6) { $louder++ }
    }
    return 100.0 * $louder / $count
}

# Title info from the file name (without extension):
#   "Name, Inc. (2001) [tmdbid-12345] - 2160p.imax"
#     -> movie, Title "Name, Inc. (2001) - 2160p [imax]", Year 2001
#   "Show Name (2024) S01E04 Episode Title"
#     -> episode, Title "Episode Title", Show "Show Name", Season 1, Episode 4, Year 2024
# Bracketed parts like " [tmdbid-1234]" are removed; trailing ".tag" parts become " [tag]".
# A ".tag" counts only if it has no spaces, isn't all digits, and the dot isn't followed
# by a space (so "Name, Inc. (2001)" and "Dr. Name" are safe).
function Get-TitleInfo([string]$BaseName) {
    $text = $BaseName.Trim()
    $tags = [Collections.Generic.List[string]]::new()
    while ($text -match '^(.*\S)\.([^\s.\[\]()]+)$' -and $Matches[2] -notmatch '^\d+$') {
        $tags.Insert(0, $Matches[2])
        $text = $Matches[1]
    }
    $text = $text -replace '\s*\[[^\]]*\]', ''     # drop [tmdbid-...] and other bracketed bits
    $text = $text -replace '\s+-\s*$', ''            # no dangling " -" at the end
    $text = ($text -replace '\s{2,}', ' ').Trim()
    $tagSuffix = ($tags | ForEach-Object { " [$_]" }) -join ''

    $result = [pscustomobject]@{
        Kind = 'Movie'; Title = ''; Show = ''; Season = 0; Episode = 0; EpisodeId = ''; Year = ''
    }
    if ($text -match '^(?<show>.+?)\s+(?<id>S(?<s>\d{1,3})E(?<e>\d{1,4})(?:-?E\d{1,4})*)(?:\s+(?:-\s+)?(?<ep>.*))?$') {
        $show = ($Matches['show'].Trim() -replace '\s*-$', '').Trim()
        $epId = $Matches['id'].ToUpper()
        $seasonNum = [int]$Matches['s']
        $episodeNum = [int]$Matches['e']
        $epName = ([string]$Matches['ep']).Trim()
        if ($show -match '^(.*?)\s*\((\d{4})\)$') {
            $result.Year = $Matches[2]
            $show = $Matches[1].Trim()
        }
        if (-not $epName) { $epName = $epId }
        $result.Kind = 'Episode'
        $result.Title = $epName + $tagSuffix
        $result.Show = $show
        $result.Season = $seasonNum
        $result.Episode = $episodeNum
        $result.EpisodeId = $epId
    } else {
        if ($text -match '\((\d{4})\)') { $result.Year = $Matches[1] }
        $result.Title = $text + $tagSuffix
    }
    return $result
}

function Get-TitleSummary($TitleInfo) {
    $yearText = ''
    if ($TitleInfo.Year) { $yearText = ", $($TitleInfo.Year)" }
    if ($TitleInfo.Kind -eq 'Episode') {
        return "title '$($TitleInfo.Title)' (TV: $($TitleInfo.Show), season $($TitleInfo.Season), episode $($TitleInfo.Episode)$yearText)"
    }
    return "title '$($TitleInfo.Title)' (movie$yearText)"
}

# Matroska's own tag scheme (the MKV counterpart of the MP4 show/season/episode tags):
#   level 70 = the show, 60 = the season, 50 = the episode or movie.
function Get-TagsXml($TitleInfo) {
    function Simple([string]$TagName, [string]$Value) {
        return "<Simple><Name>$TagName</Name><String>$([Security.SecurityElement]::Escape($Value))</String></Simple>"
    }
    $parts = [Collections.Generic.List[string]]::new()
    $parts.Add('<?xml version="1.0" encoding="UTF-8"?>')
    $parts.Add('<Tags>')
    if ($TitleInfo.Kind -eq 'Episode') {
        $showTags = Simple 'TITLE' $TitleInfo.Show
        if ($TitleInfo.Year) { $showTags += Simple 'DATE_RELEASED' $TitleInfo.Year }
        $parts.Add("<Tag><Targets><TargetTypeValue>70</TargetTypeValue></Targets>$showTags</Tag>")
        $parts.Add("<Tag><Targets><TargetTypeValue>60</TargetTypeValue></Targets>$(Simple 'PART_NUMBER' "$($TitleInfo.Season)")</Tag>")
        $parts.Add("<Tag><Targets><TargetTypeValue>50</TargetTypeValue></Targets>$(Simple 'TITLE' $TitleInfo.Title)$(Simple 'PART_NUMBER' "$($TitleInfo.Episode)")</Tag>")
    } else {
        $movieTags = Simple 'TITLE' $TitleInfo.Title
        if ($TitleInfo.Year) { $movieTags += Simple 'DATE_RELEASED' $TitleInfo.Year }
        $parts.Add("<Tag><Targets><TargetTypeValue>50</TargetTypeValue></Targets>$movieTags</Tag>")
    }
    $parts.Add('</Tags>')
    return $parts -join "`n"
}

# ================================================================ one pair

function Invoke-AudioRebuild([string]$SourceFile, [string]$DestFile) {

    $dir = [IO.Path]::GetDirectoryName($DestFile)
    $base = [IO.Path]::GetFileNameWithoutExtension($DestFile)
    $destIsMp4 = ([IO.Path]::GetExtension($DestFile) -eq '.mp4')
    $finalFile = Join-Path $dir ($base + '.mkv')
    $outFile = Join-Path $dir ($base + '.remux.mkv')
    $partialFile = $outFile + '.partial'   # written first; renamed to .remux.mkv once verified
    $titleInfo = Get-TitleInfo $base
    $videoTitle = $titleInfo.Title
    $titleDesc = Get-TitleSummary $titleInfo

    if ($destIsMp4 -and (Test-Path -LiteralPath $finalFile)) {
        throw "Both $base.mp4 and $base.mkv exist; remove one of them first."
    }

    # ------------------------------------------------ inspect the encoded file
    $destFormat = Get-Format $DestFile
    $destAll = Get-Streams $DestFile
    $destVideo = @($destAll | Where-Object { $_.codec_type -eq 'video' })
    if ($destVideo.Count -eq 0) { throw "No video stream found in $DestFile" }
    $destHasDv = Test-DolbyVision $destVideo[0]
    $currentLayout = Get-AudioLayout $destAll

    # A .remux.mkv from an earlier run has already passed full verification (it only gets
    # that name afterwards). Without -Replace it's left for review. With -Replace it gets a
    # quick sanity check and is swapped in: no source analysis, no comparisons.
    # -Force skips this and redoes everything.
    if ((Test-Path -LiteralPath $outFile) -and -not $Force) {
        if (-not $Replace) {
            return New-Result 'Skipped' 'a .remux.mkv from an earlier run exists; review it, then run with -Replace to use it (or -Force to redo)'
        }
        $origLen = ConvertTo-Number (Get-Field $destFormat 'duration')
        $rLen = ConvertTo-Number (Get-Field (Get-Format $outFile) 'duration')
        $rStreams = Get-Streams $outFile
        $rVideo = @($rStreams | Where-Object { $_.codec_type -eq 'video' })
        $rLayout = Get-AudioLayout $rStreams
        $quick = [Collections.Generic.List[string]]::new()
        if ($rVideo.Count -eq 0) { $quick.Add('no video') }
        if ($rLayout.Count -eq 0) { $quick.Add('no audio') }
        if ($origLen -gt 0 -and [Math]::Abs($origLen - $rLen) -gt 2) {
            $quick.Add(("it is {0} but the original is {1}" -f (Format-Duration $rLen), (Format-Duration $origLen)))
        }
        if ($destHasDv -and -not ($rVideo.Count -gt 0 -and (Test-DolbyVision $rVideo[0]))) { $quick.Add('Dolby Vision missing') }
        if ($quick.Count -gt 0) {
            throw "The existing .remux.mkv failed its quick check ($($quick -join '; ')). Use -Force to redo it."
        }
        $rWhat = 'replaced with the reviewed .remux.mkv'
        if ($destIsMp4) { $rWhat += ' (MP4 migrated to MKV)' }
        Write-Host "Reviewed remux found: $outFile (audio: $($rLayout -join ', '))"
        if (-not $script:Cmdlet.ShouldProcess($DestFile, 'Replace with the reviewed .remux.mkv')) {
            return New-Result 'Planned' "$rWhat; audio: $($rLayout -join ', ')"
        }
        Move-Item -LiteralPath $outFile -Destination $finalFile -Force
        if ($destIsMp4) { Remove-Item -LiteralPath $DestFile -Force }
        Write-Host '  Original replaced.' -ForegroundColor Green
        return New-Result 'Done' "$rWhat; audio: $($rLayout -join ', ')"
    }

    # ------------------------------------------------ check the pair
    # The video tracks' lengths, not the files': a disc's audio (or a commentary) often runs a
    # few seconds past the video, which makes the source file longer than its video-only encode.
    # (The file's length when a track has none.)
    $srcFormat = Get-Format $SourceFile
    $vLen = 0.0; if ($destVideo.Count) { $vLen = Get-StreamSeconds $destVideo[0] }
    if ($vLen -le 0) { $vLen = ConvertTo-Number (Get-Field $destFormat 'duration') }
    $sLen = 0.0
    $sv = @(Get-Streams $SourceFile | Where-Object { $_.codec_type -eq 'video' })
    if ($sv.Count) { $sLen = Get-StreamSeconds $sv[0] }
    if ($sLen -le 0) { $sLen = ConvertTo-Number (Get-Field $srcFormat 'duration') }
    if ($vLen -gt 0 -and $sLen -gt 0 -and [Math]::Abs($vLen - $sLen) -gt 2) {
        throw ("Length mismatch: the encode's video is {0}, the source's {1}. Is this the right pair?" -f (Format-Duration $vLen), (Format-Duration $sLen))
    }

    $srcStreams = Get-Streams $SourceFile
    $srcVideo = @($srcStreams | Where-Object { $_.codec_type -eq 'video' })

    # ---- sync: where the video starts in the source vs in the encoded file
    # Source audio is in sync with the SOURCE video. If the encoder moved the video's start
    # (e.g. the source video starts at 0.5 s and the encode restarts it at 0), every audio
    # track has to move by the same amount: shift = encoded video start - source video start.
    # Some sources start mid-sequence (leading frames that can't be decoded); an encoder may
    # drop those, so the encode's first frame is a LATER source frame. That time is added:
    # source time of the encode's first frame = source video start + dropped x frame length.
    $srcVideoStart = 0.0
    if ($srcVideo.Count -gt 0) { $srcVideoStart = ConvertTo-Number (Get-Field $srcVideo[0] 'start_time') }
    $destVideoStart = ConvertTo-Number (Get-Field $destVideo[0] 'start_time')
    $droppedFrames = 0
    $droppedSecs = 0.0
    if ($srcVideo.Count -gt 0) {
        $srcFrames = Get-FrameCount $SourceFile $srcVideo[0]
        $destFrames = Get-FrameCount $DestFile $destVideo[0]
        $frameSecs = Get-FrameSeconds $srcVideo[0]
        # Counted at different rates: e.g. an interlaced source stored as separate fields counts
        # 59.94 fields a second where the decoder has 29.97 frames, or the encode was made from a
        # progressive copy (Encode-Batch, for an interlaced / telecined / pulled-down source):
        # 23.976 film frames from 29.97, or 59.94 from 29.97 deinterlaced. Then the source's count
        # is put in the encode's frames, and frames below are the encode's (as compare_encode
        # measured -SourceStartFrames). Each rate is its own count over its own video length,
        # snapped to a standard rate: labels can't be trusted for this (a field-coded source says
        # 29.97 but counts fields; NVEncC's MKVs label 23.976 as 24).
        $destFrameSecs = Get-CountedFrameSeconds $destFrames $vLen
        if ($destFrameSecs -le 0) { $destFrameSecs = Get-FrameSeconds $destVideo[0] }
        $srcCountSecs = Get-CountedFrameSeconds $srcFrames $sLen
        if ($srcCountSecs -le 0) { $srcCountSecs = $frameSecs }
        $conv = 0
        if ($srcFrames -gt 0 -and $srcCountSecs -gt 0 -and $destFrameSecs -gt 0 -and [Math]::Abs($srcCountSecs / $destFrameSecs - 1) -gt 0.01) {
            $conv = [int64][Math]::Round($srcFrames * $srcCountSecs / $destFrameSecs)
        }
        # Only when that's what makes the counts agree: a soft-pulldown DVD is labelled 29.97 but
        # its count is already its real 23.976 frames, like the encode's.
        if ($conv -gt 0 -and $destFrames -gt 0 -and [Math]::Abs($srcFrames - $destFrames) -gt 240 -and [Math]::Abs($conv - $destFrames) -le 240) {
            Write-Host ("Frames: the source counts {0} at {1:N3} a second, the encode {2} at {3:N3} (fields vs frames, or a progressive copy's encode): comparing as {4} of the encode's frames" -f
                $srcFrames, (1 / $srcCountSecs), $destFrames, (1 / $destFrameSecs), $conv)
            # Converted counts are only good to a frame or two (rounding, a field left over).
            if ([Math]::Abs($conv - $destFrames) -le 2) { $conv = $destFrames }
            $srcFrames = $conv; $frameSecs = $destFrameSecs
        }
        if ($srcFrames -gt 0 -and $destFrames -gt 0) {
            $droppedFrames = [int]($srcFrames - $destFrames)
            if ($droppedFrames -gt 240) {
                throw "The encode has $droppedFrames fewer video frames than the source ($destFrames vs $srcFrames); can't tell where they went, so the audio can't be synced safely."
            } elseif ($droppedFrames -lt 0) {
                Write-Warning "The encode has $(-$droppedFrames) MORE video frames than the source ($destFrames vs $srcFrames); not adjusting for it. Check sync by ear."
                $droppedFrames = 0
            } elseif ($droppedFrames -gt 0) {
                $droppedSecs = $droppedFrames * $frameSecs
            }
        }
        # Measured by the caller (Encode-Batch, from compare_encode's alignment): which source
        # frame the encode starts at. More exact than the frame count, which can't tell frames
        # missing at the start from ones missing elsewhere (e.g. the last couple).
        if ($SourceStartFrames -ge 0) {
            if ($srcFrames -gt 0 -and $destFrames -gt 0 -and $droppedFrames -ne $SourceStartFrames) {
                Write-Host ("Sync: the encode starts at the source's frame {0} (measured); it has {1} fewer frames in all, so {2} are missing elsewhere (usually the end)" -f
                    $SourceStartFrames, ($srcFrames - $destFrames), ($srcFrames - $destFrames - $SourceStartFrames)) -ForegroundColor Yellow
            }
            $droppedFrames = $SourceStartFrames
            # Measured in the encode's frames (it and compare_encode's reference share a rate).
            $droppedSecs = $droppedFrames * $(if ($destFrameSecs -gt 0) { $destFrameSecs } else { $frameSecs })
        }
    }
    # Where the encode's first frame was in the source's timeline.
    $srcVideoRef = $srcVideoStart + $droppedSecs
    $syncMs = [int][Math]::Round(($destVideoStart - $srcVideoRef) * 1000)
    if ([Math]::Abs($syncMs) -lt 10) { $syncMs = 0 }
    # Picture too early (the usual case: the encoder dropped undecodable leading frames and
    # started the rest at 0): delay the video, so audio and subtitles keep the source's timing.
    # Picture too late: delay the audio (a negative delay would cut the start of the video).
    $videoDelayMs = 0; $audioShiftMs = 0
    if ($syncMs -lt 0) { $videoDelayMs = -$syncMs } elseif ($syncMs -gt 0) { $audioShiftMs = $syncMs }
    $script:PlanSyncMs = $syncMs
    $script:PlanVideoDelayMs = $videoDelayMs
    $script:PlanAudioShiftMs = $audioShiftMs
    $script:PlanDroppedFrames = $droppedFrames
    if ($audioShiftMs -ne 0) {
        $script:SubShiftNote = "shift its .srt subtitles by $audioShiftMs ms (Convert-Subtitles -OffsetMs $audioShiftMs; video start $([Math]::Round($srcVideoStart, 3))s -> $([Math]::Round($destVideoStart, 3))s)"
    }

    # mkvmerge track IDs (its options refer to tracks by these).
    $destMkvVideo = @(Get-MkvTracks $DestFile | Where-Object { $_.type -eq 'video' })
    if ($destMkvVideo.Count -eq 0) { throw "mkvmerge sees no video track in $DestFile" }
    $srcMkvAudioIds = @(Get-MkvTracks $SourceFile | Where-Object { $_.type -eq 'audio' } | ForEach-Object { $_.id })

    # ------------------------------------------------ inspect source audio
    $srcAudio = @($srcStreams | Where-Object { $_.codec_type -eq 'audio' })
    if ($srcAudio.Count -eq 0) { throw "No audio tracks found in $SourceFile" }
    if ($srcMkvAudioIds.Count -ne $srcAudio.Count) {
        throw "ffprobe sees $($srcAudio.Count) audio tracks but mkvmerge sees $($srcMkvAudioIds.Count); refusing to guess the mapping."
    }

    $audio = @(for ($i = 0; $i -lt $srcAudio.Count; $i++) {
        $st = $srcAudio[$i]
        $codecName = [string]$st.codec_name
        $codecProfile = [string](Get-Field $st 'profile')
        $tags = Get-Field $st 'tags'
        $bitrate = ConvertTo-Number (Get-Field $st 'bit_rate')
        if ($bitrate -le 0) { $bitrate = ConvertTo-Number (Get-Field $tags 'BPS') }
        if ($bitrate -le 0) { $bitrate = ConvertTo-Number (Get-Field $tags 'BPS-eng') }
        $sourceId = [string](Get-Field $tags 'SOURCE_ID')
        if (-not $sourceId) { $sourceId = [string](Get-Field $tags 'SOURCE_ID-eng') }

        [pscustomobject]@{
            Pos      = $i
            MkvId    = $srcMkvAudioIds[$i]
            Codec    = $codecName
            Profile  = $codecProfile
            Layout   = [string](Get-Field $st 'channel_layout')
            Name     = Get-FriendlyName $codecName $codecProfile
            Channels = [int](ConvertTo-Number (Get-Field $st 'channels'))
            BitRate  = $bitrate
            Lossless = Test-Lossless $codecName $codecProfile
            Keep     = Get-KeepTag $st
            Title    = [string](Get-Field $tags 'title')
            Seconds  = Get-StreamSeconds $st
            Start    = ConvertTo-Number (Get-Field $st 'start_time')
            SourceId = $sourceId
        }
    })

    Write-Host 'Audio tracks in source:'
    $audio | Format-Table -AutoSize Pos, Name,
        @{ n = 'Ch';   e = { Get-ChannelLabel $_.Channels } },
        @{ n = 'kbps'; e = { if ($_.BitRate -gt 0) { [math]::Round($_.BitRate / 1000) } else { '?' } } },
        Lossless, @{ n = 'Keep'; e = { [bool]$_.Keep } }, Title | Out-Host

    # ------------------------------------------------ masters and the main track
    # Masters = every lossless track (a DTS-HD MA track keeps its DTS core inside it), and every
    # track with the Keep tag (a master this script converted earlier, e.g. PCM stored as Opus).
    $masters = @($audio | Where-Object { $_.Lossless -or $_.Keep })

    # Best track = most channels, then highest bitrate, then first in the list.
    function Select-BestTrack($Tracks) {
        $best = $null
        foreach ($t in $Tracks) {
            if (-not $best -or $t.Channels -gt $best.Channels -or
                ($t.Channels -eq $best.Channels -and $t.BitRate -gt $best.BitRate)) { $best = $t }
        }
        return $best
    }

    $script:FlagNoLossless = ($masters.Count -eq 0)
    if ($SourceTrack -ge 0) {
        if ($SourceTrack -ge $audio.Count) { throw "There is no audio track $SourceTrack (0-$($audio.Count - 1))." }
        $pick = $audio[$SourceTrack]
        $why = 'chosen with -SourceTrack'
    } elseif ($masters.Count -gt 0) {
        $pick = Select-BestTrack $masters
        $why = 'lossless track with the most channels'
        if ($pick.Keep) { $why = "master with the most channels; kept from an earlier run ($($pick.Keep))" }
    } else {
        $pick = Select-BestTrack $audio
        $why = 'NO LOSSLESS TRACK in the source; best lossy track'
        Write-Warning 'The source has no lossless audio track.'
    }
    $srcLabel = "$($pick.Name) $(Get-ChannelLabel $pick.Channels)"
    Write-Host "Main track: audio $($pick.Pos) - $srcLabel ($why)"

    # ------------------------------------------------ comparison with the main track
    $isTrueHdMain = ($pick.Lossless -and $pick.Codec -eq 'truehd' -and $pick.Channels -ge 6)
    $pickMaster = ($pick.Lossless -or $pick.Keep)
    $toCompare = @($audio | Where-Object {
        -not $_.Lossless -and -not $_.Keep -and $_.Pos -ne $pick.Pos -and (
            $_.Channels -le 2 -or
            ($_.Codec -eq 'ac3' -and $_.Channels -eq 6 -and $pickMaster -and -not $isTrueHdMain -and $pick.Channels -ge 6))
    })

    $runtime = $sLen
    if ($runtime -le 0) { $runtime = $vLen }
    $clipLen = [Math]::Min($CheckClipSeconds, [Math]::Floor($runtime * 0.1))
    if ($clipLen -lt 10) { $clipLen = [Math]::Max(1, [Math]::Floor($runtime / 2)) }
    $starts = @(for ($c = 0; $c -lt $CheckClipCount; $c++) {
        $runtime * (0.15 + 0.65 * $c / [Math]::Max(1, $CheckClipCount - 1))
    })
    # Opening clip, only when it fits before the first spread clip.
    if ($CheckOpeningClip -and (5 + $clipLen) -le $starts[0]) { $starts = @(5.0) + $starts }

    $verdicts = @{}   # source position -> verdict
    if ($toCompare.Count -gt 0) {
        Write-Host ("Comparing {0} track(s) with the main track, {1} x {2:N0}s clips..." -f
            $toCompare.Count, $starts.Count, $clipLen)

        $mainCurves = [Collections.Generic.List[object]]::new()
        foreach ($st0 in $starts) { $mainCurves.Add((Get-LoudnessCurve $SourceFile $pick.Pos $st0 $clipLen)) }

        foreach ($cand in $toCompare) {
            $louder = [Collections.Generic.List[double]]::new()
            $quieter = [Collections.Generic.List[double]]::new()
            for ($c = 0; $c -lt $starts.Count; $c++) {
                $curve = Get-LoudnessCurve $SourceFile $cand.Pos $starts[$c] $clipLen
                $louder.Add((Get-ExtraSoundPercent $mainCurves[$c] $curve))
                $quieter.Add((Get-ExtraSoundPercent $curve $mainCurves[$c]))
            }
            $topLouder = ($louder | Measure-Object -Maximum).Maximum
            $topQuieter = ($quieter | Measure-Object -Maximum).Maximum
            # Commentary talks through the whole film: high in (nearly) every clip. A different
            # mix (e.g. an original theatrical stereo mix) only differs in some scenes.
            $sortedL = @($louder | Sort-Object)
            $medLouder = $sortedL[[int][Math]::Floor(($sortedL.Count - 1) / 2)]
            if ($sortedL.Count % 2 -eq 0 -and $sortedL.Count -gt 0) {
                $medLouder = ($sortedL[$sortedL.Count / 2 - 1] + $sortedL[$sortedL.Count / 2]) / 2
            }
            $kind = 'different mix'
            if ($medLouder -ge $CommentaryMinMedian) { $kind = 'commentary' }
            elseif ($topLouder -ge $NarrationMinPercent -and $topQuieter -lt $NarrationMaxQuieter) { $kind = 'narration' }
            elseif ($topLouder -lt $SameMixMaxPercent -and $topQuieter -lt $SameMixMaxPercent) { $kind = 'same mix' }
            $verdicts[$cand.Pos] = [pscustomobject]@{
                Kind = $kind; Louder = $topLouder; Quieter = $topQuieter
                Median = $medLouder
                Clips = (($louder | ForEach-Object { '{0:N1}' -f $_ }) -join ' / ')
            }
            Write-Host ("  {0} -> {1} (louder {2:N1}%, quieter {3:N1}%; louder per clip {4}; median {5:N1}%, commentary at {6}%+)" -f
                (Get-TrackDesc $cand), $kind, $topLouder, $topQuieter, $verdicts[$cand.Pos].Clips,
                $medLouder, $CommentaryMinMedian)
        }
    }

    # Highest-bitrate track among $Tracks that the comparison found to be the same mix.
    function Select-SameMix($Tracks) {
        $best = $null
        foreach ($t in $Tracks) {
            if (-not $verdicts.ContainsKey($t.Pos) -or $verdicts[$t.Pos].Kind -ne 'same mix') { continue }
            if (-not $best -or $t.BitRate -gt $best.BitRate) { $best = $t }
        }
        return $best
    }

    # ------------------------------------------------ default (compatibility) track
    # The lossy track made for a master (the main track; with -LossyPerMaster, each master).
    # (-IsMain:$false for another master: the "same mix" checks compare with the main track, so
    # they say nothing about it. Its lossy track is its AC-3 core, or a new encode.)
    function New-CompatTrack($pick, [bool]$IsMain = $true) {
    $srcLabel = "$($pick.Name) $(Get-ChannelLabel $pick.Channels)"
    $isTrueHdMain = ($pick.Lossless -and $pick.Codec -eq 'truehd' -and $pick.Channels -ge 6)
    $pickMaster = ($pick.Lossless -or $pick.Keep)
    $copyable = $pick.Codec -in @('ac3', 'eac3', 'aac')
    $compat = $null

    # -NewDefaultTrack: no copy (no AC-3 core, no existing same mix); always a new track below.
    if ($NewDefaultTrack) {
        Write-Host "Default track: a new one from the main track (-NewDefaultTrack)"
    } elseif ($masters.Count -eq 0 -and $copyable) {
        $compat = New-OutputTrack 'source' $pick.Pos 'copy' 0 0 $srcLabel 'copied as-is (no lossless track)' "$($pick.Codec) $($pick.Channels)"
    } elseif ($isTrueHdMain) {
        $core = @($audio | Where-Object {
            $_.Codec -eq 'ac3' -and $_.Pos -ne $pick.Pos -and $pick.SourceId -and $_.SourceId -eq $pick.SourceId }) |
            Select-Object -First 1
        $how = 'same disc stream ID'
        if (-not $core -and ($pick.Pos + 1) -lt $audio.Count -and $audio[$pick.Pos + 1].Codec -eq 'ac3') {
            $core = $audio[$pick.Pos + 1]
            $how = 'the AC-3 right after the TrueHD'
        }
        # (-LossyPerMaster: a missing or too-small core is re-encoded instead of being an error)
        if (-not $core -and -not $LossyPerMaster) {
            throw "The TrueHD master (audio $($pick.Pos)) has no AC-3 core track. The source MKV is probably missing tracks (or use -NewDefaultTrack to encode a new AC-3 from the TrueHD)."
        }
        if ($core -and $core.BitRate -gt 0 -and $core.BitRate -lt $CoreMinKbps * 1000) {
            if (-not $LossyPerMaster) {
                throw ("The TrueHD's AC-3 core (audio {0}) is {1} kbps, below {2}. The source MKV is probably missing tracks (or use -NewDefaultTrack to encode a new AC-3 from the TrueHD)." -f
                    $core.Pos, [math]::Round($core.BitRate / 1000), $CoreMinKbps)
            }
            Write-Host ("  audio {0}'s AC-3 core (audio {1}) is {2} kbps, below {3}: a new one is encoded (-LossyPerMaster)" -f $pick.Pos, $core.Pos, [math]::Round($core.BitRate / 1000), $CoreMinKbps)
            $core = $null
        }
        if ($core) {
            $compat = New-OutputTrack 'source' $core.Pos 'copy' 0 0 "$($core.Name) $(Get-ChannelLabel $core.Channels)" `
                "audio $($core.Pos): the TrueHD's AC-3 core ($how), copied" "ac3 $($core.Channels)"
        }
    } elseif ($IsMain -and $pickMaster -and $pick.Channels -ge 6) {
        $same = Select-SameMix @($audio | Where-Object { $_.Codec -eq 'ac3' -and $_.Channels -eq 6 })
        if ($same) {
            $compat = New-OutputTrack 'source' $same.Pos 'copy' 0 0 "$($same.Name) $(Get-ChannelLabel $same.Channels)" `
                "audio $($same.Pos): existing AC-3, same mix as the main track, copied" "ac3 6"
        }
    } elseif ($IsMain -and $pickMaster -and $pick.Channels -le 2) {
        $same = Select-SameMix @($audio | Where-Object {
            -not $_.Lossless -and -not $_.Keep -and $_.Codec -ne 'dts' -and $_.Channels -eq $pick.Channels })
        if ($same) {
            $compat = New-OutputTrack 'source' $same.Pos 'copy' 0 0 "$($same.Name) $(Get-ChannelLabel $same.Channels)" `
                "audio $($same.Pos): existing $($same.Name), same mix as the main track, copied" "$($same.Codec) $($same.Channels)"
        }
    }

    # -LossyPerMaster: a stereo TrueHD master gets AC-3 2.0, not AAC: AC-3 carries a dialogue
    # level (copied from its core, or read from the TrueHD), so it plays at the same loudness as
    # the other tracks; ffmpeg's AAC can't carry one.
    $stereoAc3 = ($LossyPerMaster -and $pick.Lossless -and $pick.Codec -eq 'truehd' -and $pick.Channels -eq 2)
    if (-not $compat) {
        if ($pick.Channels -le 2 -and -not $stereoAc3) {
            $kbps = $AacBitrate
            if ($pick.Channels -eq 1) { $kbps = [Math]::Min($AacBitrate, 256) }
            $compat = New-OutputTrack 'encode' $pick.Pos 'aac' $kbps 0 "AAC $(Get-ChannelLabel $pick.Channels)" `
                "new, encoded from $srcLabel at $kbps kbps" "aac $($pick.Channels)"
        } else {
            $ac = 0
            if ($pick.Channels -gt 6) { $ac = 6 }
            $outCh = [Math]::Min($pick.Channels, 6)
            $kb = $(if ($outCh -le 2) { $Ac3StereoBitrate } else { $Ac3Bitrate })
            $compat = New-OutputTrack 'encode' $pick.Pos 'ac3' $kb $ac "Dolby Digital $(Get-ChannelLabel $outCh)" `
                "new, encoded from $srcLabel at $kb kbps" "ac3 $outCh"
            if ($script:DialNormGiven) { $compat.Note += "; dialnorm $DialNorm dB (-DialNorm)" }
            # From a TrueHD with an AC-3 core: the core's dialogue level and downmix metadata,
            # so the new track plays at the same loudness (see -NewDefaultTrack).
            if ($isTrueHdMain -or $stereoAc3) {
                $core = @($audio | Where-Object {
                    $_.Codec -eq 'ac3' -and $_.Pos -ne $pick.Pos -and $pick.SourceId -and $_.SourceId -eq $pick.SourceId }) | Select-Object -First 1
                if (-not $core -and ($pick.Pos + 1) -lt $audio.Count -and $audio[$pick.Pos + 1].Codec -eq 'ac3') { $core = $audio[$pick.Pos + 1] }
                $meta = $null
                if ($core) {
                    $meta = Get-Ac3Metadata $SourceFile $core.Pos
                    if ($meta) {
                        $compat.EncArgs = $meta.Args
                        $compat.Note += "; the AC-3 core's metadata (audio $($core.Pos): $($meta.Summary)$(if ($script:DialNormGiven) { '; its dialnorm replaced by -DialNorm' }))"
                    } else { Write-Warning "Couldn't read the AC-3 core's metadata (audio $($core.Pos))." }
                }
                # No core (or unreadable): the TrueHD's own dialogue level, from the presentation
                # matching the new track (6ch for 5.1; else 8ch, 2ch). Downmix levels stay ffmpeg's.
                if (-not $meta -and -not $script:DialNormGiven) {
                    $tdn = Get-TrueHdDialNorm $SourceFile $pick.Pos
                    $dn = 0
                    $order = $(if ($outCh -le 2) { @($tdn.D2, $tdn.D6, $tdn.D8) } else { @($tdn.D6, $tdn.D8, $tdn.D2) })
                    if ($tdn) { foreach ($v in $order) { if ($v -lt 0 -and $v -ge -31) { $dn = $v; break } } }
                    if ($dn -lt 0) {
                        $compat.EncArgs = @('-dialnorm', "$dn")
                        $compat.Note += "; the TrueHD's dialogue level ($dn dB; no AC-3 core)"
                    } else {
                        Write-Warning "No AC-3 core, and $(if ($tdn) { 'the TrueHD sets no dialogue level' } else { "the TrueHD's dialogue level couldn't be read" }): the new track gets -31 (no attenuation). Pass -DialNorm to set it (eac3to shows it as dialnorm)."
                    }
                }
            }
        }
    }
    $compat
    }
    $compat = New-CompatTrack $pick
    # -LossyPerMaster: one for each other master too. -FewestChannelsFirst: stereo before
    # surround. The first one is the default.
    $compats = @($compat)
    if ($LossyPerMaster) {
        foreach ($m in @($masters | Where-Object { $_.Pos -ne $pick.Pos })) {
            Write-Host "Lossy track for master audio $($m.Pos) ($($m.Name) $(Get-ChannelLabel $m.Channels)) (-LossyPerMaster):"
            $compats += New-CompatTrack $m $false
        }
    }
    if ($FewestChannelsFirst -and $compats.Count -gt 1) {
        $i = 0
        $compats = @($compats | ForEach-Object { [pscustomobject]@{ T = $_; Ch = [int](($_.Layout -split ' ')[1]); I = $i++ } } |
            Sort-Object Ch, I | ForEach-Object { $_.T })
    }
    foreach ($c in $compats) { $c.IsDefault = $false }
    $compat = $compats[0]
    $compat.IsDefault = $true
    # The lossy cores of the masters that got their own lossy track: not commentary candidates.
    $compatSrcIds = @(if ($LossyPerMaster) { $masters | Where-Object { $_.SourceId } | ForEach-Object { $_.SourceId } })

    # Kept as masters: every lossless track, main one first. With no lossless track, a
    # main track that had to be converted (e.g. lossy DTS) is kept as-is instead.
    $keep = @($masters | Where-Object { $_.Pos -eq $pick.Pos }) + @($masters | Where-Object { $_.Pos -ne $pick.Pos })
    if ($masters.Count -eq 0 -and $compat.From -eq 'encode') { $keep = @($pick) }
    # -PassthruMasters None: the default track only (e.g. a 1080p copy next to a 2160p file
    # that has the masters).
    $masterPos = @($keep | ForEach-Object { $_.Pos })
    if ($PassthruMasters -eq 'None') { $keep = @() }
    $keepPos = @($keep | ForEach-Object { $_.Pos })

    # ------------------------------------------------ commentary tracks to keep
    # Default: every detected stereo/mono commentary. Overrides (single mode): numbers, or None.
    $passTracks = [Collections.Generic.List[object]]::new()
    $passTitles = [Collections.Generic.List[string]]::new()
    if ($script:PassMode -eq 'List') {
        for ($k = 0; $k -lt $script:PassList.Count; $k++) {
            $pp = $script:PassList[$k]
            if ($pp -lt 0 -or $pp -ge $audio.Count) {
                throw "-PassthruCommentaries: there is no audio track $pp. Valid: 0-$($audio.Count - 1) (the 'Pos' column above)."
            }
            if ($pp -in $keepPos) { throw "-PassthruCommentaries: audio track $pp is already kept as a master." }
            if ($pp -eq $compat.SrcPos -or $pp -eq $pick.Pos) { throw "-PassthruCommentaries: audio track $pp is the main or default track." }
            $passTracks.Add($audio[$pp])
            if ($PassthruTitles.Count -gt 0) { $passTitles.Add($PassthruTitles[$k]) } else { $passTitles.Add("Commentary$($k + 1)") }
        }
    } elseif ($script:PassMode -eq 'Auto') {
        foreach ($cand in $toCompare) {
            if ($cand.Channels -le 2 -and $verdicts[$cand.Pos].Kind -eq 'commentary' -and $cand.Pos -notin @($compats | ForEach-Object { $_.SrcPos }) -and
                -not ($cand.SourceId -and $cand.SourceId -in $compatSrcIds)) {
                $passTracks.Add($cand)
                # Numbered in the source's order (Commentary1, Commentary2, ...), like
                # Convert-Subtitles' commentary .srt files, so the two line up.
                $passTitles.Add("Commentary$($passTracks.Count)")
            }
        }
    }
    $passPos = @($passTracks | ForEach-Object { $_.Pos })

    # ------------------------------------------------ lossless copies of a kept commentary
    # Some discs carry the commentary twice: lossy and lossless. A lossless track (not the
    # main track) with the same channel count is compared DIRECTLY with each kept
    # commentary; if both directions are under the same-mix cutoff it's the same audio,
    # so the lossless copy is dropped and the lossy commentary is kept as before.
    $dupLines = [Collections.Generic.List[string]]::new()
    $dupDropped = @()
    foreach ($pt in $passTracks) {
        $twins = @($keep | Where-Object {
            ($_.Lossless -or $_.Keep) -and $_.Pos -ne $pick.Pos -and $_.Channels -eq $pt.Channels -and $_.Pos -notin $dupDropped })
        if ($twins.Count -eq 0) { continue }
        $ptCurves = @(foreach ($st0 in $starts) { ,(Get-LoudnessCurve $SourceFile $pt.Pos $st0 $clipLen) })
        foreach ($tw in $twins) {
            $maxL = 0.0; $maxQ = 0.0
            for ($c = 0; $c -lt $starts.Count; $c++) {
                $twCurve = Get-LoudnessCurve $SourceFile $tw.Pos $starts[$c] $clipLen
                $maxL = [Math]::Max($maxL, (Get-ExtraSoundPercent $ptCurves[$c] $twCurve))
                $maxQ = [Math]::Max($maxQ, (Get-ExtraSoundPercent $twCurve $ptCurves[$c]))
            }
            $isDup = ($maxL -lt $CommentaryCopyMaxPercent -and $maxQ -lt $CommentaryCopyMaxPercent)
            $fate = 'different audio, kept as a master'
            if ($isDup) { $fate = 'lossless copy of the commentary, dropped'; $dupDropped += $tw.Pos }
            $line = ("{0} vs commentary audio {1}: louder {2:N1}%, quieter {3:N1}% -> {4}" -f
                (Get-TrackDesc $tw), $pt.Pos, $maxL, $maxQ, $fate)
            Write-Host "  $line"
            $dupLines.Add($line)
        }
    }
    if ($dupDropped.Count -gt 0) {
        $keep = @($keep | Where-Object { $_.Pos -notin $dupDropped })
        $keepPos = @($keep | ForEach-Object { $_.Pos })
    }

    # ------------------------------------------------ plan the output audio
    $outputs = [Collections.Generic.List[object]]::new()
    foreach ($c in $compats) { $outputs.Add($c) }
    for ($k = 0; $k -lt $passTracks.Count; $k++) {
        $pt = $passTracks[$k]
        $track = New-OutputTrack 'source' $pt.Pos 'copy' 0 0 $passTitles[$k] `
            "audio $($pt.Pos): commentary, copied ($($pt.Name) $(Get-ChannelLabel $pt.Channels))" "$($pt.Codec) $($pt.Channels)"
        $track.IsCommentary = $true
        $outputs.Add($track)
    }
    foreach ($m in $keep) {
        $blocker = if ($m.Keep) { 'Keep tag' } else { Get-OpusBlocker $m }
        if (-not $blocker) {
            # Channel-based lossless (no objects or dialogue level to lose): stored as
            # high-bitrate Opus to save space. The original isn't kept, so the Opus track
            # gets the Keep tag: a later run (e.g. on this file itself) keeps it as the master.
            $ok = Get-OpusKbps $m.Channels
            $t = New-OutputTrack 'encode' $m.Pos 'libopus' $ok 0 "Opus $(Get-ChannelLabel $m.Channels)" `
                "audio $($m.Pos): $($m.Name) encoded to Opus at $ok kbps (tagged Keep)" "opus $($m.Channels) keep"
            $t.KeepTag = "Keep; from $($m.Name) $(Get-ChannelLabel $m.Channels) master"
            $outputs.Add($t)
        } else {
            $note = "audio $($m.Pos): copied"
            $layout = "$($m.Codec) $($m.Channels)"
            if ($m.Keep) { $note = "audio $($m.Pos): copied (Keep tag: $($m.Keep))"; $layout += ' keep' }
            elseif (-not $m.Lossless) { $note = "audio $($m.Pos): copied (original lossy track; the default track is a converted copy)" }
            else { $note = "audio $($m.Pos): copied (not stored as Opus: $blocker)" }
            $outputs.Add((New-OutputTrack 'source' $m.Pos 'copy' 0 0 "$($m.Name) $(Get-ChannelLabel $m.Channels)" $note $layout))
        }
    }
    Set-SourceTitles $outputs $audio
    $plannedLayout = @($outputs | ForEach-Object { $_.Layout })
    $usedPos = @($outputs | ForEach-Object { $_.SrcPos })

    # e.g. "Dolby Digital 5.1 from DTS-HD MA, Commentary, Opus 5.1 from DTS-HD MA"
    $trackLabel = (@($outputs | ForEach-Object { $_.Title })) -join ', '

    # For -Plumbing: the planned tracks with their roles, and what was dropped and why.
    $script:PlanTracks = @(for ($i = 0; $i -lt $outputs.Count; $i++) {
        $o = $outputs[$i]
        $s = $audio[$o.SrcPos]
        $role = 'master'
        if ($o.IsDefault) { $role = 'default' } elseif ($o.IsCommentary) { $role = 'commentary' } elseif ($o -in $compats) { $role = 'alternate' }
        $srcName = "$($s.Name) $(Get-ChannelLabel $s.Channels)"
        $outCh = [int](($o.Layout -split ' ')[1])
        $kb = $o.Kbps
        if ($kb -le 0 -and $s.BitRate -gt 0) { $kb = [int][Math]::Round($s.BitRate / 1000) }
        $made = 'copied'
        if ($o.From -eq 'encode') { $made = 'encoded' }
        $trackName = $o.Title
        if ($o.IsCommentary) { $trackName = $srcName }
        [ordered]@{
            Track = $i; Role = $role; Name = $trackName; Codec = ($o.Layout -split ' ')[0]; Channels = $outCh; Keep = [bool]($o.Layout -like '* keep')
            Kbps = $kb; Title = $o.Title; Made = $made; SourceTrack = $o.SrcPos; SourceName = $srcName
        }
    })
    $script:PlanDropped = @(foreach ($d in @($audio | Where-Object { $_.Pos -notin $usedPos })) {
        $v = $null
        if ($verdicts.ContainsKey($d.Pos)) { $v = $verdicts[$d.Pos] }
        if ($d.Pos -in $dupDropped) { $reason = 'lossless copy of a kept commentary' }
        elseif ($PassthruMasters -eq 'None' -and $d.Pos -in $masterPos) { $reason = 'master, not kept (-PassthruMasters None)' }
        elseif ($v -and $v.Kind -eq 'commentary') { $reason = 'commentary, not kept (-PassthruCommentaries)' }
        elseif ($v) { $reason = $v.Kind }
        elseif ($masters.Count -gt 0) { $reason = 'lossy surround, not compared (the lossless master is kept)' }
        else { $reason = 'not compared' }
        $entry = [ordered]@{
            SourceTrack = $d.Pos; Name = "$($d.Name) $(Get-ChannelLabel $d.Channels)"; Channels = $d.Channels
            Kbps = [int][Math]::Round($d.BitRate / 1000); Title = $d.Title; Reason = $reason
        }
        if ($v) {
            $entry.Louder = [Math]::Round($v.Louder, 1)
            $entry.Quieter = [Math]::Round($v.Quieter, 1)
            $entry.Median = [Math]::Round($v.Median, 1)
        }
        $entry
    })

    # Comparison report: one line per compared track, with what happens to it.
    $keptWord = 'kept'
    if ($WhatIfPreference) { $keptWord = 'would be kept' }
    $reportLines = [Collections.Generic.List[string]]::new()
    foreach ($cand in $toCompare) {
        $v = $verdicts[$cand.Pos]
        $fate = 'dropped'
        if ($cand.Pos -eq $compat.SrcPos -and $compat.From -eq 'source') { $fate = "used as the default track" }
        elseif (@($compats | Where-Object { $_.SrcPos -eq $cand.Pos -and $_.From -eq 'source' }).Count) { $fate = "used as a lossy track (-LossyPerMaster)" }
        elseif ($cand.Pos -in $passPos) { $fate = "$keptWord as commentary" }
        $reportLines.Add(("{0} -> {1} (louder {2:N1}%, quieter {3:N1}%, louder per clip {4}, median {5:N1}%) -> {6}" -f
            (Get-TrackDesc $cand), $v.Kind, $v.Louder, $v.Quieter, $v.Clips, $v.Median, $fate))
    }
    if ($script:PassMode -eq 'List') {
        foreach ($pt in $passTracks) {
            if (-not $verdicts.ContainsKey($pt.Pos)) {
                $reportLines.Add("$(Get-TrackDesc $pt) -> chosen with -PassthruCommentaries -> $keptWord as commentary")
            }
        }
    }
    foreach ($dl in $dupLines) { $reportLines.Add($dl) }
    $script:StereoReport = $reportLines -join "`n      "

    # ------------------------------------------------ source length check (warning only)
    $srcVideoLen = 0.0
    if ($srcVideo.Count -gt 0) { $srcVideoLen = Get-StreamSeconds $srcVideo[0] }
    $lengthLines = [Collections.Generic.List[string]]::new()
    if ($srcVideoLen -gt 0) {
        foreach ($srcPos in @($usedPos | Select-Object -Unique)) {
            $srcTrack = $audio[$srcPos]
            if ($srcTrack.Seconds -le 0) { continue }
            $diff = $srcTrack.Seconds - $srcVideoLen
            if ([Math]::Abs($diff) -le 2) { continue }
            $how = 'ends {0:N1} s before the video'
            if ($diff -gt 0) { $how = 'runs {0:N1} s past the video' }
            $lengthLines.Add(("audio {0} ({1} {2}) is {3}, video is {4}: {5}" -f $srcPos, $srcTrack.Name,
                (Get-ChannelLabel $srcTrack.Channels), (Format-Duration $srcTrack.Seconds),
                (Format-Duration $srcVideoLen), ($how -f [Math]::Abs($diff))))
        }
    }
    if ($lengthLines.Count -gt 0) {
        foreach ($l in $lengthLines) { Write-Warning "Source length: $l" }
        $script:LengthReport = $lengthLines -join "`n      "
    }

    # ------------------------------------------------ already done?
    if (-not $Force -and -not $destIsMp4 -and (($currentLayout -join '|') -eq ($plannedLayout -join '|'))) {
        # The same tracks isn't enough on its own: a file this script made also has the plan's
        # default and commentary flags, and no subtitle tracks (they go to .srt files). A source
        # copied into place (e.g. Encode-Batch -UseSourceVideo) can line up track for track and
        # still have neither. (Names aren't compared: they've changed over time, and a renamed
        # track isn't worth rebuilding a finished file for.)
        $destAudio = @($destAll | Where-Object { $_.codec_type -eq 'audio' })
        $notYet = [Collections.Generic.List[string]]::new()
        if (@($destAll | Where-Object { $_.codec_type -eq 'subtitle' }).Count) { $notYet.Add('it still has subtitle tracks') }
        for ($i = 0; $i -lt [Math]::Min($destAudio.Count, $outputs.Count); $i++) {
            $disp = Get-Field $destAudio[$i] 'disposition'
            $isDef = (ConvertTo-Number (Get-Field $disp 'default')) -eq 1
            $isCom = (ConvertTo-Number (Get-Field $disp 'comment')) -eq 1
            if ($isDef -ne [bool]$outputs[$i].IsDefault) { $notYet.Add("a:$i is$(if (-not $isDef) { "n't" }) flagged default") }
            if ($isCom -ne [bool]$outputs[$i].IsCommentary) { $notYet.Add("a:$i is$(if (-not $isCom) { "n't" }) flagged commentary") }
        }
        if (-not $notYet.Count) { return New-Result 'Skipped' "already has the planned audio ($trackLabel)" }
        Write-Host "Same tracks as planned, but not made by this script ($($notYet -join '; ')): rebuilding."
    }

    # ------------------------------------------------ build the commands
    $tempDir = [IO.Path]::GetTempPath()
    # All new tracks come from ONE ffmpeg run with one output per track, so the source
    # (often on a network drive) is read once, however many tracks are encoded.
    $encodeCmds = [Collections.Generic.List[object]]::new()
    $enc = [Collections.Generic.List[string]]::new()
    # -copyts keeps the source track's start time, so a track that starts late stays in sync.
    $stats = '-stats'
    if ($Plumbing) { $stats = '-nostats' }   # no progress lines in the log
    $enc.AddRange([string[]]@('-hide_banner', '-v', 'warning', $stats, '-nostdin', '-copyts', '-i', $SourceFile))
    foreach ($o in $outputs) {
        if ($o.From -ne 'encode') { continue }
        $o.TempFile = Join-Path $tempDir ('abr-' + [guid]::NewGuid().ToString('N') + '.mka')
        $enc.AddRange([string[]]@('-map', "0:a:$($o.SrcPos)", '-map_metadata', '-1', '-map_chapters', '-1',
            '-c:a', $o.Codec))
        if ($o.Kbps -gt 0) { $enc.AddRange([string[]]@('-b:a', "$($o.Kbps)k")) }
        if ($o.Ac -gt 0) { $enc.AddRange([string[]]@('-ac', "$($o.Ac)")) }
        $ea = @($o.EncArgs)
        if ($o.Codec -eq 'ac3' -and $script:DialNormGiven) {
            # -DialNorm: replaces the core's value (or ffmpeg's -31)
            $keep = New-Object System.Collections.Generic.List[string]
            for ($j = 0; $j -lt $ea.Count; $j++) { if ($ea[$j] -eq '-dialnorm') { $j++; continue }; $keep.Add([string]$ea[$j]) }
            $ea = @('-dialnorm', "$DialNorm") + $keep.ToArray()
        }
        if ($ea.Count) { $enc.AddRange([string[]]$ea) }
        if ($o.Codec -eq 'libopus') {
            # Opus surround only accepts the standard layouts, but Blu-ray audio is often
            # labelled "5.1(side)". channelmap relabels the same channels in the same order
            # (no remixing), and -mapping_family 1 selects Opus's surround mode.
            $srcCh = $audio[$o.SrcPos].Channels
            if ($srcCh -eq 6) { $enc.AddRange([string[]]@('-af', 'channelmap=channel_layout=5.1')) }
            elseif ($srcCh -eq 8) { $enc.AddRange([string[]]@('-af', 'channelmap=channel_layout=7.1')) }
            if ($srcCh -gt 2) { $enc.AddRange([string[]]@('-mapping_family', '1')) }
        }
        $enc.AddRange([string[]]@('-f', 'matroska', '-y', $o.TempFile))
    }
    if (@($outputs | Where-Object { $_.From -eq 'encode' }).Count -gt 0) { $encodeCmds.Add($enc.ToArray()) }

    # mkvmerge inputs: file 0 = encoded video, file 1 = source MKV (copied audio + chapters),
    # files 2+ = the temp encodes. --track-order puts everything in the planned order.
    $vid = $destMkvVideo[0].id
    $mk = [Collections.Generic.List[string]]::new()
    $tagsFile = Join-Path $tempDir ('abr-' + [guid]::NewGuid().ToString('N') + '.xml')
    $mk.AddRange([string[]]@('--output', $partialFile, '--title', $videoTitle, '--global-tags', $tagsFile))
    $mk.AddRange([string[]]@('--video-tracks', "$vid", '--no-audio', '--no-subtitles', '--no-chapters',
        '--no-global-tags', '--no-attachments', '--track-name', "${vid}:$videoTitle"))
    if ($videoDelayMs -ne 0) { $mk.AddRange([string[]]@('--sync', "${vid}:$videoDelayMs")) }
    $mk.Add($DestFile)

    $srcIds = @($outputs | Where-Object { $_.From -eq 'source' } | ForEach-Object { $audio[$_.SrcPos].MkvId })
    $mk.AddRange([string[]]@('--no-video', '--no-subtitles', '--no-global-tags', '--no-attachments'))
    if ($srcIds.Count -gt 0) { $mk.AddRange([string[]]@('--audio-tracks', ($srcIds -join ','))) } else { $mk.Add('--no-audio') }
    $order = [Collections.Generic.List[string]]::new()
    $order.Add("0:$vid")
    $fileNo = 2
    $trackOpts = @{}   # output index -> "file:track" for --track-order
    for ($i = 0; $i -lt $outputs.Count; $i++) {
        $o = $outputs[$i]
        if ($o.From -ne 'source') { continue }
        $tid = $audio[$o.SrcPos].MkvId
        $mk.AddRange([string[]]@('--language', "${tid}:$AudioLanguage", '--track-name', "${tid}:$($o.Title)",
            '--default-track-flag', "${tid}:$(if ($o.IsDefault) { 'yes' } else { 'no' })"))
        if ($o.IsCommentary) { $mk.AddRange([string[]]@('--commentary-flag', "${tid}:yes")) }
        if ($audioShiftMs -ne 0) { $mk.AddRange([string[]]@('--sync', "${tid}:$audioShiftMs")) }
        $trackOpts[$i] = "1:$tid"
    }
    $mk.Add($SourceFile)
    for ($i = 0; $i -lt $outputs.Count; $i++) {
        $o = $outputs[$i]
        if ($o.From -ne 'encode') { continue }
        $mk.AddRange([string[]]@('--no-chapters', '--no-global-tags', '--language', "0:$AudioLanguage",
            '--track-name', "0:$($o.Title)", '--default-track-flag', "0:$(if ($o.IsDefault) { 'yes' } else { 'no' })"))
        if ($audioShiftMs -ne 0) { $mk.AddRange([string[]]@('--sync', "0:$audioShiftMs")) }
        if ($o.KeepTag) {
            $o.TagsFile = Join-Path $tempDir ('abr-' + [guid]::NewGuid().ToString('N') + '.xml')
            $mk.AddRange([string[]]@('--tags', "0:$($o.TagsFile)"))
        }
        $mk.Add($o.TempFile)
        $trackOpts[$i] = "${fileNo}:0"
        $fileNo++
    }
    for ($i = 0; $i -lt $outputs.Count; $i++) { $order.Add($trackOpts[$i]) }
    $mk.AddRange([string[]]@('--track-order', ($order -join ',')))

    # ------------------------------------------------ report
    Write-Host "Metadata: $titleDesc"
    if ($droppedFrames -gt 0) {
        Write-Host ("Sync: the encode is missing the source's first {0} video frame(s) ({1:N3}s), dropped by the encoder" -f
            $droppedFrames, $droppedSecs) -ForegroundColor Yellow
    }
    if ($videoDelayMs -ne 0) {
        Write-Host ("Sync: encode's first frame is at {0:N3}s in the source's timeline and {1:N3}s in the encode; delaying the video by {2} ms (audio and subtitles keep the source's timing)" -f
            $srcVideoRef, $destVideoStart, $videoDelayMs) -ForegroundColor Yellow
    } elseif ($audioShiftMs -ne 0) {
        Write-Host ("Sync: encode's first frame is at {0:N3}s in the source's timeline and {1:N3}s in the encode; delaying all audio by {2} ms" -f
            $srcVideoRef, $destVideoStart, $audioShiftMs) -ForegroundColor Yellow
    } else {
        Write-Host ("Sync: video starts at {0:N3}s in both; no shift needed" -f $destVideoStart)
    }
    if ($currentLayout.Count -gt 0) {
        Write-Host "Encoded file's audio now: $($currentLayout -join ', ')  (will be replaced)"
    } else {
        Write-Host "Encoded file's audio now: none"
    }
    Write-Host 'Planned audio:'
    for ($i = 0; $i -lt $outputs.Count; $i++) {
        $o = $outputs[$i]
        $flag = ''
        if ($o.IsDefault) { $flag = '  [default]' }
        if ($o.IsCommentary) { $flag = '  [commentary]' }
        Write-Host ("  a:{0}  {1,-40} {2}{3}" -f $i, $o.Title, $o.Note, $flag)
    }
    foreach ($d in @($audio | Where-Object { $_.Pos -notin $usedPos })) {
        Write-Host "  dropped: $(Get-TrackDesc $d)" -ForegroundColor DarkGray
    }
    if ($Replace) {
        if ($destIsMp4) { Write-Host "Replaces: $DestFile  (with $finalFile)" } else { Write-Host "Replaces: $DestFile" }
    } else {
        Write-Host "Output:   $outFile"
    }
    Write-Host ''

    foreach ($enc in $encodeCmds) { Write-Host (Format-Command $script:ffmpeg $enc) -ForegroundColor Cyan }
    Write-Host (Format-Command $script:mkvmerge $mk.ToArray()) -ForegroundColor Cyan
    Write-Host ''
    $action = 'Rebuild audio with ffmpeg and mkvmerge'
    $what = 'remux'
    if ($destIsMp4) { $what += ' (MP4 migrated to MKV)' }

    if (-not $script:Cmdlet.ShouldProcess($DestFile, $action)) {
        if ($videoDelayMs -ne 0) { $what += " (video delayed $videoDelayMs ms; $droppedFrames dropped frame(s))" }
        elseif ($audioShiftMs -ne 0) { $what += " (audio delayed $audioShiftMs ms)" }
        return New-Result 'Planned' "${what}: $trackLabel; $titleDesc"
    }

    # ------------------------------------------------ run
    $mkWarnings = $false
    try {
        [IO.File]::WriteAllText($tagsFile, (Get-TagsXml $titleInfo), [Text.UTF8Encoding]::new($false))
        foreach ($o in $outputs) { if ($o.TagsFile) { [IO.File]::WriteAllText($o.TagsFile, (Get-KeepTagXml $o.KeepTag), [Text.UTF8Encoding]::new($false)) } }
        foreach ($enc in $encodeCmds) {
            if ($Plumbing) { Invoke-ToolLogged $script:ffmpeg $enc } else { & $script:ffmpeg @enc }
            if ($LASTEXITCODE -ne 0) { throw "ffmpeg failed with exit code $LASTEXITCODE" }
        }
        $mkArgs = $mk.ToArray()
        if ($Plumbing) { Invoke-ToolLogged $script:mkvmerge $mkArgs } else { & $script:mkvmerge @mkArgs }
        if ($LASTEXITCODE -ge 2) { throw "mkvmerge failed with exit code $LASTEXITCODE" }
        if ($LASTEXITCODE -eq 1) { $mkWarnings = $true }
    } finally {
        Remove-Item -LiteralPath $tagsFile -Force -ErrorAction SilentlyContinue
        foreach ($o in $outputs) {
            if ($o.TempFile) { Remove-Item -LiteralPath $o.TempFile -Force -ErrorAction SilentlyContinue }
            if ($o.TagsFile) { Remove-Item -LiteralPath $o.TagsFile -Force -ErrorAction SilentlyContinue }
        }
    }

    # ------------------------------------------------ verify
    $problems = [Collections.Generic.List[string]]::new()
    $notes = [Collections.Generic.List[string]]::new()
    if ($mkWarnings) { $notes.Add('mkvmerge reported warnings (see above)') }
    $outStreams = Get-Streams $partialFile
    $outVideo = @($outStreams | Where-Object { $_.codec_type -eq 'video' })
    $outAudio = @($outStreams | Where-Object { $_.codec_type -eq 'audio' })
    $outLayout = Get-AudioLayout $outStreams

    Write-Host "`nResult:"
    if ($outVideo.Count -gt 0) {
        $gotTitle = [string](Get-Field (Get-Field $outVideo[0] 'tags') 'title')
        Write-Host "  video track name: $gotTitle"
        if ($gotTitle -ne $videoTitle) { $notes.Add("video track name is '$gotTitle', expected '$videoTitle'") }
    }
    for ($i = 0; $i -lt $outAudio.Count; $i++) {
        $st = $outAudio[$i]
        $disp = Get-Field $st 'disposition'
        $gotName = [string](Get-Field (Get-Field $st 'tags') 'title')
        Write-Host ("  audio: {0,-7} {1,-4} default={2} commentary={3}  {4}" -f $st.codec_name,
            (Get-ChannelLabel ([int]$st.channels)), (Get-Field $disp 'default'), (Get-Field $disp 'comment'), $gotName)
        if ($i -lt $outputs.Count -and $gotName -ne $outputs[$i].Title) {
            $notes.Add("a:$i is named '$gotName', expected '$($outputs[$i].Title)'")
        }
    }
    if (($outLayout -join '|') -ne ($plannedLayout -join '|')) {
        $problems.Add("audio tracks are [$($outLayout -join ', ')], expected [$($plannedLayout -join ', ')]")
    }
    if ($outAudio.Count -gt 0 -and (ConvertTo-Number (Get-Field (Get-Field $outAudio[0] 'disposition') 'default')) -ne 1) {
        $problems.Add('a:0 is not flagged as the default track')
    }

    # Video compared with the original's: catches a remux that was cut short. (The video, not the
    # file: the remux now has the source's audio, which can run a few seconds past the video.)
    $oLen = 0.0; if ($outVideo.Count) { $oLen = Get-StreamSeconds $outVideo[0] }
    if ($oLen -le 0) { $oLen = ConvertTo-Number (Get-Field (Get-Format $partialFile) 'duration') }
    if ($vLen -gt 0 -and [Math]::Abs($vLen - $oLen) -gt 2) {
        $problems.Add(("the remux's video is {0} but the original's is {1}" -f (Format-Duration $oLen), (Format-Duration $vLen)))
    }
    # Sync: each audio track's start relative to the video must match the source's.
    $outVideoStart = 0.0
    if ($outVideo.Count -gt 0) { $outVideoStart = ConvertTo-Number (Get-Field $outVideo[0] 'start_time') }
    $syncBad = $false
    for ($i = 0; $i -lt [Math]::Min($outAudio.Count, $outputs.Count); $i++) {
        $srcTrack = $audio[$outputs[$i].SrcPos]
        $wantRel = $srcTrack.Start - $srcVideoRef
        $gotRel = (ConvertTo-Number (Get-Field $outAudio[$i] 'start_time')) - $outVideoStart
        $offMs = [int][Math]::Round(($gotRel - $wantRel) * 1000)
        # Audio shifted to before the file's 0 gets its start cut off, so it starts at ~0
        # whether or not it was shifted. Then the track's END is checked instead: the end
        # can't be cut, so it moves by exactly the shift.
        if (($wantRel + $outVideoStart) -lt 0 -and ($gotRel + $outVideoStart) -le 0.05) {
            $gotLenSync = Get-StreamSeconds $outAudio[$i]
            if ($gotLenSync -gt 0 -and $srcTrack.Seconds -gt 0) {
                $wantEnd = $wantRel + $srcTrack.Seconds
                $gotEnd = $gotRel + $gotLenSync
                $offMs = [int][Math]::Round(($gotEnd - $wantEnd) * 1000)
            } else {
                $offMs = 0
                $notes.Add("a:$i starts before the video, and its length is unknown, so its sync couldn't be verified")
            }
        }
        if ([Math]::Abs($offMs) -gt 50) {
            $problems.Add(("a:{0} ({1}) is out of sync by {2} ms (starts {3:N3}s after the video, source: {4:N3}s)" -f
                $i, $outputs[$i].Title, $offMs, $gotRel, $wantRel))
            $syncBad = $true
        }
    }
    if (-not $syncBad) { Write-Host '  sync: every audio track starts where it does in the source (within 50 ms)' -ForegroundColor Green }

    # Each audio track compared with its OWN source track (some discs have audio that
    # legitimately ends a few seconds before the picture).
    for ($i = 0; $i -lt [Math]::Min($outAudio.Count, $outputs.Count); $i++) {
        $gotLen = Get-StreamSeconds $outAudio[$i]
        $srcTrack = $audio[$outputs[$i].SrcPos]
        $cutSecs = [Math]::Max(0, -(($srcTrack.Start - $srcVideoRef) + $outVideoStart))
        if ($gotLen -gt 0 -and $srcTrack.Seconds -gt 0 -and [Math]::Abs($gotLen - ($srcTrack.Seconds - $cutSecs)) -gt 2) {
            $problems.Add(("a:{0} ({1}) is {2} but its source track (audio {3}) is {4}" -f
                $i, $outputs[$i].Title, (Format-Duration $gotLen), $outputs[$i].SrcPos, (Format-Duration $srcTrack.Seconds)))
        }
    }

    $outHasDv = ($outVideo.Count -gt 0) -and (Test-DolbyVision $outVideo[0])
    if ($outHasDv) {
        Write-Host '  Dolby Vision configuration record: present' -ForegroundColor Green
    } elseif ($destHasDv) {
        $problems.Add('the encoded video had Dolby Vision, but the output does not')
    } else {
        Write-Host '  Dolby Vision: none (not in the encoded video)'
    }

    foreach ($noteText in $notes) { Write-Warning $noteText }
    if ($problems.Count -gt 0) {
        throw "Verification failed ($($problems -join '; ')). Output left for inspection: $partialFile"
    }

    # ------------------------------------------------ replace the original
    if (-not $Replace) {
        Move-Item -LiteralPath $partialFile -Destination $outFile -Force
        Write-Host "  Verified; saved as $([IO.Path]::GetFileName($outFile)) for review." -ForegroundColor Green
    } else {
        Move-Item -LiteralPath $partialFile -Destination $finalFile -Force
        if ($destIsMp4) {
            Remove-Item -LiteralPath $DestFile -Force
            Write-Host "  Replaced: $([IO.Path]::GetFileName($finalFile)) written, old MP4 deleted." -ForegroundColor Green
        } else {
            Write-Host '  Original replaced.' -ForegroundColor Green
        }
    }

    if ($videoDelayMs -ne 0) { $what += " (video delayed $videoDelayMs ms; $droppedFrames dropped frame(s))" }
    elseif ($audioShiftMs -ne 0) { $what += " (audio delayed $audioShiftMs ms)" }
    $msg = "${what}: $trackLabel; $titleDesc"
    if ($notes.Count -gt 0) { $msg += "; NOTE: $($notes -join '; ')" }
    return New-Result 'Done' $msg
}

# ================================================================ main

$startTime = Get-Date
$logPath = $LogPath
if (-not $logPath) {
    $logPath = Join-Path ([Environment]::GetFolderPath('Desktop')) `
        ('Add-BluRayAudio {0:yyyy-MM-dd HHmmss}.log' -f $startTime)
}
$script:LogSaved = $false

# Writes the log (everything shown, then the summary). An existing log is added to.
function Save-Log {
    if ($script:LogSaved) { return }
    $script:LogSaved = $true
    try {
        $dirOfLog = [IO.Path]::GetDirectoryName($logPath)
        if ($dirOfLog -and -not [IO.Directory]::Exists($dirOfLog)) { [void][IO.Directory]::CreateDirectory($dirOfLog) }
        $sep = @()
        if ([IO.File]::Exists($logPath)) { $sep = @('', '') }
        [IO.File]::AppendAllLines($logPath, [string[]]($sep + $script:LogLines), [Text.UTF8Encoding]::new($false))
        if (-not $Plumbing) { Microsoft.PowerShell.Utility\Write-Host "`nLog saved to $logPath" }
    } catch {
        Write-Warning "Could not write the log to ${logPath}: $($_.Exception.Message)"
    }
}

# e.g. "Dolby Digital 5.1 (default) + TrueHD Atmos 7.1 (master) + 1 commentary"
function Get-AudioSummary($Tracks) {
    $parts = [Collections.Generic.List[string]]::new()
    foreach ($t in @($Tracks | Where-Object { $_.Role -eq 'default' })) { $parts.Add("$($t.Name) (default)") }
    foreach ($t in @($Tracks | Where-Object { $_.Role -eq 'master' })) { $parts.Add("$($t.Name) (master)") }
    $nc = @($Tracks | Where-Object { $_.Role -eq 'commentary' }).Count
    if ($nc -eq 1) { $parts.Add('1 commentary') } elseif ($nc -gt 1) { $parts.Add("$nc commentaries") }
    return ($parts -join ' + ')
}

# Output tracks read back from a finished file, when there is no plan (a reviewed .remux.mkv
# swapped in). Roles come from the default and commentary flags; the rest count as masters.
function Get-ProbedTracks([string]$File) {
    $list = @(Get-Streams $File | Where-Object { $_.codec_type -eq 'audio' })
    return @(for ($i = 0; $i -lt $list.Count; $i++) {
        $st = $list[$i]
        $disp = Get-Field $st 'disposition'
        $tags = Get-Field $st 'tags'
        $role = 'master'
        if ((ConvertTo-Number (Get-Field $disp 'default')) -eq 1) { $role = 'default' }
        elseif ((ConvertTo-Number (Get-Field $disp 'comment')) -eq 1) { $role = 'commentary' }
        $br = ConvertTo-Number (Get-Field $st 'bit_rate')
        if ($br -le 0) { $br = ConvertTo-Number (Get-Field $tags 'BPS') }
        $ch = [int](ConvertTo-Number (Get-Field $st 'channels'))
        [ordered]@{
            Track = $i; Role = $role; Name = "$(Get-FriendlyName ([string]$st.codec_name) ([string](Get-Field $st 'profile'))) $(Get-ChannelLabel $ch)"
            Codec = [string]$st.codec_name; Channels = $ch; Kbps = [int][Math]::Round($br / 1000)
            Title = [string](Get-Field $tags 'title'); Made = 'copied'; SourceTrack = -1; SourceName = ''
        }
    })
}

# -Plumbing: the one JSON line on stdout.
function Write-PlumbingResult([string]$Status, [string]$Message, [string]$Output = '') {
    $tracks = @($script:PlanTracks)
    if ($tracks.Count -eq 0 -and $Status -in 'Done', 'Skipped' -and $Output -and (Test-Path -LiteralPath $Output)) {
        try { $tracks = @(Get-ProbedTracks $Output) } catch { $tracks = @() }
    }
    $warn = [Collections.Generic.List[string]]::new()
    if ($script:SubShiftNote) { $warn.Add("SUBTITLES TO FIX: $($script:SubShiftNote)") }
    foreach ($w in $script:Warnings) { if ($w -ne $Message -and $w -notin $warn) { $warn.Add($w) } }
    $result = [ordered]@{
        Status = $Status; Message = $Message; Output = $Output
        Summary = (Get-AudioSummary $tracks); Tracks = $tracks; Dropped = @($script:PlanDropped)
        SyncMs = $script:PlanSyncMs; DroppedFrames = $script:PlanDroppedFrames
        VideoDelayMs = $script:PlanVideoDelayMs; AudioShiftMs = $script:PlanAudioShiftMs; SubtitleShiftMs = $script:PlanAudioShiftMs
        SubtitleShift = [string]$script:SubShiftNote
        NoLossless = [bool]$script:FlagNoLossless
        Warnings = @($warn); LogPath = $logPath
    }
    [Console]::Out.WriteLine(($result | ConvertTo-Json -Depth 6 -Compress))
}

$script:DialNormGiven = $PSBoundParameters.ContainsKey('DialNorm')
$script:PlanTracks = @()
$script:PlanDropped = @()
$script:PlanSyncMs = 0
$script:PlanVideoDelayMs = 0
$script:PlanAudioShiftMs = 0
$script:PlanDroppedFrames = 0
$script:SubShiftNote = ''
$script:FlagNoLossless = $false

# Anything that stops the script outside the per-title handling (a missing tool, bad
# arguments): still save the log and, with -Plumbing, report it as Failed.
trap {
    $msg = $_.Exception.Message
    $script:LogLines.Add("ERROR: $msg")
    if ($Plumbing) { Write-PlumbingResult 'Failed' $msg }
    Save-Log
    break
}

$script:ffmpeg = Get-Tool 'ffmpeg'
$script:ffprobe = Get-Tool 'ffprobe'
$script:FfprobeKnowsDtsX = Test-FfprobeKnowsDtsX
if (-not $script:FfprobeKnowsDtsX) { Write-Host "Note: ffprobe $($script:FfprobeVersion) can't tell DTS:X from DTS-HD MA (6.1 or later can), so DTS-HD MA masters are kept as they are." -ForegroundColor Yellow }
$script:mkvmerge = Get-Tool 'mkvmerge'

if (-not (Test-Path -LiteralPath $Source)) { throw "Source not found: $Source" }
if (-not (Test-Path -LiteralPath $Dest)) { throw "Dest not found: $Dest" }
$Source = (Resolve-Path -LiteralPath $Source).ProviderPath
$Dest = (Resolve-Path -LiteralPath $Dest).ProviderPath
$batch = Test-Path -LiteralPath $Source -PathType Container
if ($batch -ne (Test-Path -LiteralPath $Dest -PathType Container)) {
    throw '-Source and -Dest must both be files, or both be folders.'
}
# The same file (or folder) for both is fine: the audio is read from the file itself and the
# result is written as "<name>.remux.mkv" next to it (or replaces it with -Replace). Useful for a
# one-off fix of a finished file, e.g. dropping tracks with -PassthruMasters / -PassthruCommentaries.
$sameTree = ($Source.TrimEnd('\', '/') -eq $Dest.TrimEnd('\', '/'))

$pairs            = [Collections.Generic.List[object]]::new()
$done             = [Collections.Generic.List[string]]::new()
$planned          = [Collections.Generic.List[string]]::new()
$skipped          = [Collections.Generic.List[string]]::new()
$failed           = [Collections.Generic.List[string]]::new()
$skippedDirs      = [Collections.Generic.List[string]]::new()
$unmatched        = [Collections.Generic.List[string]]::new()
$noLosslessTitles = [Collections.Generic.List[string]]::new()
$stereoChecks     = [Collections.Generic.List[string]]::new()
$lengthChecks     = [Collections.Generic.List[string]]::new()
$subShifts        = [Collections.Generic.List[string]]::new()


# -PassthruCommentaries: not given = Auto (keep detected commentary); "None"; or track
# numbers ("2,3" may also arrive as one string). The overrides are single mode only.
$script:PassMode = 'Auto'
$script:PassList = @()
if ($PassthruCommentaries.Count -eq 1 -and $PassthruCommentaries[0] -eq 'Auto') {
    $script:PassMode = 'Auto'
} elseif ($PassthruCommentaries.Count -eq 1 -and $PassthruCommentaries[0] -eq 'None') {
    $script:PassMode = 'None'
} elseif ($PassthruCommentaries.Count -gt 0) {
    $script:PassMode = 'List'
    foreach ($entry in $PassthruCommentaries) {
        foreach ($part in ($entry -split ',')) {
            if (-not $part.Trim()) { continue }
            $num = 0
            if (-not [int]::TryParse($part.Trim(), [ref]$num)) {
                throw "-PassthruCommentaries: '$part' isn't a track number. Use numbers like 2,3, or None."
            }
            if ($num -in $script:PassList) { continue }
            $script:PassList += $num
        }
    }
}
if ($PassthruTitles.Count -gt 0) {
    if ($script:PassList.Count -eq 0) {
        throw '-PassthruTitles only works with track numbers in -PassthruCommentaries.'
    }
    if ($PassthruTitles.Count -ne $script:PassList.Count) {
        throw "-PassthruTitles has $($PassthruTitles.Count) title(s) but -PassthruCommentaries has $($script:PassList.Count) track(s); they must match 1:1."
    }
}

if ($Plumbing -and $batch) { throw '-Plumbing only works with single files.' }
if (-not $batch) {
    if ([IO.Path]::GetExtension($Dest) -notin @('.mkv', '.mp4')) { throw '-Dest must be an .mkv or .mp4 file.' }
    if ($DestFilter -ne '*') { throw '-DestFilter only works with folders.' }
    $pairs.Add([pscustomobject]@{ Source = $Source; Video = $Dest })
} else {
    if ($SourceTrack -ge 0) { throw '-SourceTrack only works with single files.' }
    if ($SourceStartFrames -ge 0) { throw '-SourceStartFrames only works with single files.' }
    if ($script:PassMode -ne 'Auto' -and $script:PassMode -ne 'None') {
        throw '-PassthruCommentaries with track numbers only works with single files. Folders keep detected commentary automatically (or none with -PassthruCommentaries None).'
    }

    $srcRoot = $Source.TrimEnd('\', '/')
    $dstRoot = $Dest.TrimEnd('\', '/')
    $filteredOut = 0

    # Each source MKV maps to one encoded file: same relative folder under Dest, same base
    # name, as .mkv (or else .mp4, an older encode to migrate).
    $mkvs = @(Get-ChildItem -LiteralPath $srcRoot -Recurse -File |
        Where-Object { $_.Extension -eq '.mkv' -and $_.Name -notlike '*.remux.mkv' })
    foreach ($group in ($mkvs | Group-Object DirectoryName | Sort-Object Name)) {
        $relDir = $group.Name.Substring($srcRoot.Length).TrimStart('\', '/')
        $mirrorDir = $dstRoot
        if ($relDir) { $mirrorDir = Join-Path $dstRoot $relDir }

        $matched = [Collections.Generic.List[object]]::new()
        $missing = [Collections.Generic.List[string]]::new()
        # The mirrored folder's encodes, for "<name> - <resolution>.mkv" (e.g. a title kept as
        # Dolby Vision 7: "<name> - 2160p.mkv" and "<name> - 1080p.mkv", both from "<name>.mkv").
        $dstMkvs = @()
        if (Test-Path -LiteralPath $mirrorDir -PathType Container) {
            $dstMkvs = @(Get-ChildItem -LiteralPath $mirrorDir -File -Filter '*.mkv' | Where-Object { $_.Name -notlike '*.remux.mkv' })
        }
        foreach ($mkv in ($group.Group | Sort-Object Name)) {
            $targets = @()
            foreach ($ext in @('.mkv', '.mp4')) {
                $candidate = Join-Path $mirrorDir ($mkv.BaseName + $ext)
                if (Test-Path -LiteralPath $candidate -PathType Leaf) { $targets += $candidate; break }
            }
            foreach ($d in $(if ($sameTree) { @() } else { $dstMkvs })) {   # (same folder: each file is its own pair)
                if ($d.BaseName.Length -gt $mkv.BaseName.Length -and $d.BaseName.StartsWith($mkv.BaseName + ' - ', [StringComparison]::Ordinal) -and
                    $d.BaseName.Substring($mkv.BaseName.Length) -match '^ - \d{3,4}p(\.[^.\s]+)*$') { $targets += $d.FullName }
            }
            if ($targets.Count) {
                $filtered = @($targets | Where-Object { [IO.Path]::GetFileName($_) -like $DestFilter })
                foreach ($tg in $filtered) { $matched.Add([pscustomobject]@{ Source = $mkv.FullName; Video = $tg }) }
                $filteredOut += $targets.Count - $filtered.Count
            } else {
                $missing.Add("$($mkv.FullName)`n      expected: $(Join-Path $mirrorDir ($mkv.BaseName + '.mkv'))")
            }
        }

        if ($matched.Count -eq 0 -and -not $missing.Count) { continue }   # all left out by -DestFilter
        if ($matched.Count -eq 0) {
            $why = 'mirrored folder exists, but none of the file names match'
            if (-not (Test-Path -LiteralPath $mirrorDir -PathType Container)) { $why = 'mirrored folder does not exist' }
            $skippedDirs.Add("$($group.Name)  ($($group.Count) MKV(s))`n      expected: $mirrorDir`n      $why")
        } else {
            foreach ($m in $matched) { $pairs.Add($m) }
            foreach ($m in $missing) { $unmatched.Add($m) }
        }
    }
    Write-Host ("Found {0} MKV(s): {1} encode(s) matched, {2} unmatched in partly matched folders, {3} folder(s) skipped{4}." -f
        $mkvs.Count, $pairs.Count, $unmatched.Count, $skippedDirs.Count,
        $(if ($DestFilter -ne '*') { "; -DestFilter '$DestFilter' left out $filteredOut other encode(s)" }))
}

for ($n = 0; $n -lt $pairs.Count; $n++) {
    $p = $pairs[$n]
    # Folders are mirrored, so the file name alone identifies each title.
    $name = [IO.Path]::GetFileName($p.Video)
    Write-Host ("`n==== [{0}/{1}] {2}" -f ($n + 1), $pairs.Count, $name) -ForegroundColor Yellow
    try {
        $script:FlagNoLossless = $false
        $script:StereoReport = ''
        $script:LengthReport = ''
        $script:SubShiftNote = ''
        $script:PlanTracks = @()
        $script:PlanDropped = @()
        $script:PlanSyncMs = 0
        $script:PlanVideoDelayMs = 0
        $script:PlanAudioShiftMs = 0
        $script:PlanDroppedFrames = 0
        $r = Invoke-AudioRebuild $p.Source $p.Video
        $lastResult = $r
        if ($script:FlagNoLossless) { $noLosslessTitles.Add("$name  ($($r.Status): $($r.Message))") }
        if ($script:StereoReport) { $stereoChecks.Add("$name`n      $($script:StereoReport)") }
        if ($script:LengthReport) { $lengthChecks.Add("$name`n      $($script:LengthReport)") }
        if ($script:SubShiftNote) { $subShifts.Add("$name`n      $($script:SubShiftNote)") }
        switch ($r.Status) {
            'Done'    { $done.Add("$name  ($($r.Message))") }
            'Planned' { $planned.Add("$name  ($($r.Message))") }
            'Skipped' { $skipped.Add("$name  ($($r.Message))"); Write-Host "Skipped: $($r.Message)" -ForegroundColor DarkGray }
        }
    } catch {
        $failed.Add("$name`n      $($_.Exception.Message)")
        $lastResult = New-Result 'Failed' $_.Exception.Message
        Write-Warning $_.Exception.Message
    }
}

# ================================================================ summary

$lines = [Collections.Generic.List[string]]::new()
$lines.Add("Add-BluRayAudio summary")
$lines.Add("Started:  $($startTime.ToString('yyyy-MM-dd HH:mm:ss'))")
$lines.Add("Finished: $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))")
if ($WhatIfPreference) { $lines.Add('Mode:     -WhatIf preview (nothing was written)') }
$lines.Add("Source: $Source")
$lines.Add("Dest:   $Dest")
$lines.Add(("Done: {0}   Planned (dry run): {1}   Skipped: {2}   Failed: {3}" -f
    $done.Count, $planned.Count, $skipped.Count, $failed.Count))

function Add-Section([string]$Title, $Items) {
    if ($Items.Count -eq 0) { return }
    $lines.Add('')
    $lines.Add("$Title ($($Items.Count)):")
    foreach ($item in $Items) { $lines.Add("  $item") }
}
Add-Section 'FAILED' $failed
Add-Section 'SUBTITLES TO FIX: audio was shifted to match the encode, so OCR''d subtitles from the source need the same shift' $subShifts
Add-Section 'Folders skipped: no mirrored encoded files' $skippedDirs
Add-Section 'MKVs without a mirrored encoded file (in otherwise matched folders)' $unmatched
Add-Section 'No lossless audio in the source (best lossy track used)' $noLosslessTitles
Add-Section 'Track comparison (lossy tracks vs the main track)' $stereoChecks
Add-Section 'Audio and video lengths differ in the source by more than 2 s (check playback)' $lengthChecks
Add-Section 'Skipped' $skipped
Add-Section 'Planned (dry run)' $planned
Add-Section 'Done' $done

Write-Host ''
Write-Host ('=' * 70)
foreach ($l in $lines) { Write-Host $l }

if ($Plumbing) {
    # Single file: where the audio ended up (the .remux.mkv for review without -Replace).
    $pv = $pairs[0].Video
    $outName = [IO.Path]::GetFileNameWithoutExtension($pv) + '.mkv'
    if (-not $Replace) { $outName = [IO.Path]::GetFileNameWithoutExtension($pv) + '.remux.mkv' }
    $outPath = Join-Path ([IO.Path]::GetDirectoryName($pv)) $outName
    if (-not $lastResult) { $lastResult = New-Result 'Failed' 'no result' }
    Save-Log
    Write-PlumbingResult $lastResult.Status $lastResult.Message $outPath
} else {
    Save-Log
}

if ($failed.Count -gt 0) { exit 1 }
