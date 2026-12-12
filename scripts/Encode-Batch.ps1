<#
.SYNOPSIS
    Encodes every Blu-ray/UHD source MKV under -Source with NVEncC, scores each encode against its source
    with compare_encode (VMAF, via WSL), and searches a ladder of quality settings for the encode
    that meets your quality bar at a size closest to -TargetPct of the source. Built for Windows
    PowerShell 5.1.

.DESCRIPTION
    For each .mkv found (recursively) under -Source, mirrored into -Dest. A source folder holding
    a file named DONE or SKIP (no extension; you add it: DONE once you've signed the folder off,
    SKIP to leave it out for now) is skipped entirely, sub-folders included (see -CompleteMarker).

      Dest\<same sub-folders>\
          <name>.mkv                   the finished encode, with audio (ladder mode, see below)
          <name>.en.srt                its subtitles (Convert-Subtitles): main, and if found
          <name>.en.forced.default.srt   forced (always marked default) and
          <name>.en.Commentary1.srt      commentary ("<name>.en.Commentary2.srt", ...: in track order,
                                       like the audio's "Commentary1", ...)
          <name>.mks                   every source subtitle track, unchanged (backup), until the folder is done
          subtitles.zip                all of the folder's subtitle backups, once every title in it is done
          _subtitles review\<name>\    every English track's .srt, when the subtitles need your review
          <name>.encode.log            everything that happened to this title, every run
          <name>.audio.log             Add-BluRayAudio's own log (every detail of the audio step)
          <name>.subtitles.log         Convert-Subtitles' own log (tracks, OCR, which track is which)
          <name>.crop.json             CropDetect's result (delete it to redo the crop)
          <name>.scan.json             progressive, telecined, pulled down or interlaced (see "Interlaced and
                                       telecined sources"; edit it to override)
          <name>.results.json          machine-readable variant results
          <name>.final.json            what was kept, and the finishing progress
          <name>.dovi.json             Dolby Vision 7 decision: converted (MEL), baked (FEL), or
                                       kept as profile 7 (see "Dolby Vision 7")
          <name> - 2160p.mkv           a title kept as Dolby Vision 7: the original video, with audio
          <name> - 1080p.mkv           ...and its 1080p SDR copy (searched and finished like any title;
                                       its files are named "<name> - 1080p.*")
          <variant name>\<name>.mkv    one folder per variant while a title is in progress
          <variant name>\<name>.vmaf.txt  (and kept afterwards in fixed mode / -KeepVariants)
          encode logs.zip              once every title in the folder is finished: this script's
                                       .log / .json / .csv / .md files there (the title files above,
                                       the _encode-batch files below). They're deleted, except
                                       _encode-batch_all.md, which you delete after looking it over.
                                       A later run reads finished titles from it; if the folder has
                                       a title to do again, its files are put back first.

      WorkDir (default: Dest)\<same sub-folders>\
          <name> - source.mkv          local copy of the source, until the title is finished
          <name> - p7 source.mkv       Dolby Vision 7 copy being checked / converted (for a baked
                                       title: its audio and subtitle source, until it's finished)
          <name> - p8.1.mkv            converted Dolby Vision 7 copy, until the title is finished
          <name> - bake\               a bake's working files (layers, RPU, script), while it runs
          <name> - baked.mkv           baked Dolby Vision 7 FEL (8.1, video only), until the title
                                       is finished
          <name> - 1080p ref.mkv       near-lossless 1080p SDR reference for a 1080p copy, until it's finished
          <name> - progressive.mkv     an interlaced or telecined title made progressive (near-lossless,
                                       video only): what its ladder encodes and is scored against,
                                       until the title is finished

      Dest\_encode-batch_<timestamp>.log                the whole run's log (every folder)
      <each folder with titles>\                         (a season, a movie and its editions)
          _encode-batch_<timestamp>.log                this run's log lines for that folder
                                                       (only folders where something happened)
          _encode-batch_all.md / .csv                  every title in that folder, from all runs; written
                                                       once every title in the folder is settled

    Two modes:
      Ladder (default): -Ladder is a list of rungs, weakest/smallest first (cqp28 aq8 ... cqp20
        aq8). Each title tries rungs one at a time, steering by the VMAF results so far (below),
        so most titles only need one to three encodes.
      Fixed: pass -Variants and every title gets exactly those encodes, no search.

    Ladder search, per title:
      - Start: the first title in a source folder starts with two rungs (one either side of the
        middle) so both encoder slots work on it. The other titles in that folder wait for its
        final pick, then all start from that one rung, in parallel. While they wait the slots take
        titles from other folders (e.g. other seasons when -Source is a show), or idle. If the first
        title finds no passing rung, the next one searches from scratch. Folders don't share picks.
      - Then, once every rung in flight is scored:
          some pass: one within -CloseEnoughPct points of -TargetPct -> finished;
                     smallest passer still above -TargetPct -> try the next smaller rung;
                     biggest passer below -TargetPct        -> try the next bigger rung;
                     passers either side of -TargetPct with untried rungs between them
                                                           -> try the middle one of those;
                     otherwise finished.
          none pass: passes the bar but over -MaxPct -> try smaller; fails the bar -> try bigger.
        A rung is never repeated, so the search always ends, at worst at an end of the ladder.
      - Margins: a step is skipped when it's very likely pointless: to a weaker rung from a passer
        that clears the bar by less than -SkipMarginPct (it would fail), or to a stronger rung from
        one within -SkipSizePct points of -MaxPct (it would be over the cap). Logged as KNOWN.
      - Folder memory: when the next step is a rung right next to the folder's pick, and the title
        that set the pick already tried it (and lost), it's skipped if this title's result at the
        pick is about the same (-SimilarPct, -SimilarVmaf). E.g. E01: cqp22 17%, cqp20 25% -> picks
        cqp22; E02 at cqp22 17.5% doesn't re-try cqp20. The skip is noted in the title's log.
        Not when that rung only just failed for the other title (every failing mean / p1 / min
        within -NearMissPct of its bar): a near miss there could pass here. The folder's pick and
        reference follow its most recently finished title, not just its first.

    Pass and suggestion (sizes are each variant's video stream as % of the source's video stream,
    measured by compare_encode, so audio tracks don't count on either side):
      - Pass = mean >= -MinMean, p1 >= -MinP1, min >= -MinMin, size <= -MaxPct (hard cap), and no
        VMAF alignment warning.
      - Suggested = the passing variant closest to -TargetPct, either direction (ties: smaller).
      - No passing variant = keep the original.
      - A note is added when the ladder itself was the limit: the pick is under -TargetPct at the
        strongest rung (add a lower-CQP rung) or over it at the weakest (add a higher-CQP rung).
        In fixed mode, a pick under -TargetPct gets the note "try a lower CQP / more AQ".

    Finishing a title (ladder mode, when a variant is suggested), one title at a time:
      1. Add-BluRayAudio -Source <source MKV> -Dest <suggested variant> -Replace adds the audio.
         It runs with -Plumbing: its details go to <name>.audio.log, and what it reports back
         (the audio tracks and their roles, the dropped tracks and why, any sync shift, warnings)
         goes into final.json, the title's .encode.log and the reports.
      2. Convert-Subtitles -Source <source MKV> -Dest <its folder> -Basename <final name> -OffsetMs <the audio's sync shift>
         backs up every subtitle track to <name>.mks and makes the .srt files (see "Subtitles").
         Its details go to <name>.subtitles.log; what it reports goes into final.json and the
         reports. If it fails, the title is still finished (listed under "SUBTITLES TO REVIEW").
      3. The suggested MKV moves up to Dest\<same sub-folders>\<name>.mkv.
      4. This title's other variants (and their VMAF files) are deleted. Variant folders left
         empty are removed once every title in the folder is done.
      When every title in a folder (e.g. a season) is done, its <name>.mks files are bundled into
      subtitles.zip there (stored, not compressed; added to it if it exists), so
      Jellyfin doesn't see them. Loose .mks files from earlier runs are bundled the same way.
      Progress is saved in <name>.final.json, so an interrupted finish resumes where it was,
      and a finished one is skipped on later runs (its pick still guides its folder).
      If the audio step fails, nothing is moved or deleted. Titles with no passing variant
      keep all their variants for review; after reviewing them, re-run with -UseSourceFallback
      to finish those titles with their source instead (the local copy, or a fresh copy of the
      source, goes through the same steps, and the failed encodes are deleted). For Dolby
      Vision 7 titles the converted "<name> - p8.1.mkv" is used. A baked Dolby Vision 7 title
      (FEL) with no passing variant is never finished this way: its variants, baked copy and
      profile 7 copy are all kept for a manual check, even with -UseSourceFallback. A Dolby Vision 7 title's
      p8.1 copy is deleted once it's finished. -NoAudio / -NoSubtitles / -KeepVariants skip
      steps 1 / 2 / 4. Fixed mode (-Variants) never does any of this.

    Subtitles (Convert-Subtitles, from the same local copy the audio is read from): each English
    subtitle track is OCR'd by Subtitle Edit's command line (seconv, PaddleOCR, your fix and
    replace rules), then sorted out: Default / Forced flags are trusted when set; otherwise a
    much shorter track is the forced one, tracks with the same text (e.g. SDH) are duplicates
    (the earliest kept), and of the tracks with different text the main one is the one that
    holds the forced lines, else the earliest (commentary is usually longer). The others are
    commentary. Every cue is shifted by the audio's sync shift, so they match the encode. When
    it can't tell, the best guess is written anyway, every track's .srt goes to
    "_subtitles review\<name>\", and the title is listed under "SUBTITLES TO REVIEW" at the top
    of the folder's _encode-batch_all.md (and in the run log). Each finished file gets its own
    subtitles, shifted by its own audio shift (a Dolby Vision 7 title and its 1080p copy are
    both OCR'd from their shared source).

    Work is a queue, not one thread per title:
      - Prep (one title at a time, no encoder slot used; up to -DoviThreads Dolby Vision 7 titles
        at once): probe with ffprobe (and mediainfo when
        installed); skip Dolby Vision other than 7 / 8.1 (and VC-1 with -SkipVC1 $true). For profile 7:
        see "Dolby Vision 7" below (Convert-DolbyVision.ps1). Then CropDetect -Plumbing for the crop.
      - Encodes (up to -Threads at once, GPU; Encode-Video.ps1 runs NVEncC): each free slot takes the next encode of the oldest
        title that has one ready, so an earlier title's next rung always goes first. A title waiting on VMAF to choose its next rung doesn't hold a
        slot; the slot moves on to another title. Up to -Threads + 2 searches from scratch are in
        progress at once; titles starting from their folder's pick aren't limited and are prepped
        one ahead, as is one title per folder that's waiting for its folder's pick.
      - VMAF (up to -VmafThreads at once, on the GPU: its video decoders and CUDA, through WSL):
        each finished encode is scored with compare_encode --full (exact crop) while the encoder
        slot moves on. The encodes decode on the CPU (-Decoder avsw), leaving the GPU's decoders
        to the scoring.

    Two variants of one title share its .encode.log; every line is prefixed with the variant name.

    Re-running is safe: finished variants (and their VMAF results) are reused, half-written encodes
    are redone, and a title whose search (or fixed variant list) is finished is skipped. In ladder
    mode, variant folders that aren't rungs (e.g. from an older fixed run) are left alone.

    Local copies (-LocalCopy; default on with -WorkDir, off without it): prep copies each source
    to WorkDir\...\<name> - source.mkv (next title's copy is made while the current ones encode).
    Without -WorkDir the sources are taken to be local already and are read in place (they're
    never modified); Dolby Vision 7 titles are copied either way, to be checked and converted.
    Everything reads the copy, and it's deleted when the title is finished (after the audio
    step), or right away if it ends without a suggested variant. An interrupted copy is redone;
    a complete one is reused.
    (Dolby Vision 7 titles use their converted "<name> - p8.1.mkv" or baked "<name> - baked.mkv"
    copy instead, made in -WorkDir, default Dest.)

    Disk space is checked before each title starts. Dest needs -MinFreeGB free (for the encodes);
    the work drive needs room for the local copy, or -MinFreeDoviGB for a Dolby Vision 7 title
    that still has to be downloaded and converted (one with its copy already there doesn't).
    With no -WorkDir, both come out of Dest. At most -MaxDoviTitles Dolby Vision 7 titles hold
    work files at once. When there isn't enough space, new titles wait until finished titles
    free some (copies, p8.1 / baked files and other variants are deleted); if nothing is left
    running to free any, the run stops starting titles. A Dolby Vision 7 title's conversion also
    waits for room after its inspect (about twice the copy's size; a bake, about 2.2 times + 20 GB),
    for the same reason.

    Dolby Vision 7: copy to -WorkDir -> dovi_convert inspect (on the copy; only used to tell an
    MEL from an FEL, as its Simple / Complex call isn't reliable) -> decide:
      - MEL (empty enhancement layer): convert to 8.1 with dovi_convert (convert --yes
        --include-simple --force --delete), then verify it's 8.1 ("<name> - p8.1.mkv"). Encoded
        like any HDR title, with its Dolby Vision 8.1 metadata.
      - SIMPLE / SAFE or COMPLEX FEL: baked into 8.1 ("<name> - baked.mkv", video only): the
        enhancement layer is applied to the base layer (felbaker in VapourSynth, via -VsPipe)
        and the whole picture encoded near-losslessly (NVEncC CQP 12) with the RPU converted to
        8.1 (-DoviTool, dovi_tool -m 2) and HDR10 MaxCLL from the RPU's L6. Then encoded and
        scored like any 8.1 title, against the baked file; the audio and subtitles come from the
        profile 7 copy, kept until the title is finished. The bake runs in prep (one title at a
        time) at about the speed of the GPU encode (~35-40 fps at 2160p), and needs about 2.2
        times the copy's size free in -WorkDir while it runs. Logged ("DOVI ..."), and noted in
        the reports. See Convert-DolbyVision.ps1 for the steps.
      - Anything else (NO L1 METADATA): kept as profile 7. The untouched
        copy gets the audio (and subtitles) only and becomes "<name> - 2160p.mkv"; a second
        title "<name> - 1080p" is added: a near-lossless 1080p SDR reference is made from the
        profile 7 video (cropped, tone-mapped, scaled to fit 1920x1080, in -WorkDir) and searched
        and finished like any title, ending as "<name> - 1080p.mkv" (with the default audio track
        only: the 2160p file has the masters and commentary). Logged ("KEEP P7 ..."), and
        noted in the reports. Its "% of source" is relative to that reference.
    The decision is saved in "<name>.dovi.json". A season stays one format: once a title in a
    folder is kept as profile 7, the folder's later Dolby Vision 7 titles are too (titles already
    finished, or already converted and in progress, stay 8.1; check the reports for those). And
    when a folder's first Dolby Vision 7 title is baked (an FEL), its later ones are baked without
    a dovi_convert inspect (it's slow). An MEL first, or an FEL later on, changes nothing.

    Interlaced and telecined sources (DVDs, 1080i discs; not checked for UHD, HDR, HEVC or AV1):
    prep samples the picture with ffmpeg's idet filter (8 points, 300 frames each) and saves the
    verdict in "<name>.scan.json" (a close call stays progressive, with a warning in the log to
    check it by eye). Encoded as stored, such a picture keeps two fields woven into
    every frame, which shows as combing on movement (the encode is marked progressive, so players
    don't deinterlace it), and VMAF can't see it (the source has the same woven frames). So it's
    first made progressive, near-losslessly (NVEncC CQP 12, video only) as "<name> -
    progressive.mkv" in -WorkDir, and the ladder encodes from and is scored against that:
      - Telecine (film spread over 29.97 interlaced frames, 3:2 pulldown): inverse telecine back
        to the film's 23.976 frames (--vpp-afs preset=24fps). Nothing is lost, and the encode is
        smaller (a fifth fewer frames, none combed).
      - Pulldown (23.976 progressive frames with every 5th repeated whole to fill 29.97, common for
        CG and animation): not combed, but it judders and wastes a frame in 5, so the repeats are
        dropped (--vpp-decimate cycle=5), leaving the 23.976 frames.
      - Interlaced (every field its own moment: video cameras, some TV and concert discs):
        deinterlaced to one frame per field (--vpp-yadif mode=bob): 59.94 or 50 fps.
    A soft-pulldown DVD (flagged to repeat fields, which most film DVDs are) decodes to whole film
    frames already and reads as progressive. The audio and subtitles still come from the source:
    Add-BluRayAudio syncs them across the change of frame rate. To override the verdict, edit
    Type (Progressive, Telecine, Pulldown, Interlaced) or FieldOrder (tff, bff) in the scan.json, and delete
    the progressive copy (and the variants) to have them made again. -UseSourceFallback and
    -UseSourceVideo finish such a title with its untouched source (still interlaced, and marked
    so: players deinterlace it).

.PARAMETER Ladder
    Rungs for the search, weakest/smallest first. Same keys as -Variants.

.PARAMETER Variants
    Fixed mode: one hashtable per encode, every title. Keys:
      Cqp        int   -> --cqp N
      Aq         int   -> --aq --aq-strength N   (omit or 0 -> --no-aq)
      AqTemporal bool  -> --aq-temporal
      Extra      string or string[] of extra NVEncC args (split on spaces if a string)
      Name       folder name (default built from the above, e.g. "cqp22 aq4")

.EXAMPLE
    .\Encode-Batch.ps1 -Source "S:\Sources\Shows\Show (2004) [tmdbid-12345]" -Dest "E:\Encodes"

.EXAMPLE
    .\Encode-Batch.ps1 -Source S:\Sources\Movies -Dest E:\Encodes `
        -Ladder @{Cqp=30;Aq=8}, @{Cqp=28;Aq=8}, @{Cqp=26;Aq=8}, @{Cqp=24;Aq=8}, @{Cqp=22;Aq=8}

.EXAMPLE
    .\Encode-Batch.ps1 -Source S:\Sources\Movies -Dest E:\Encodes -Threads 1 `
        -Variants @{Cqp=22;Aq=4}, @{Cqp=24;Aq=8}, @{Cqp=26;Aq=8}

.EXAMPLE
    .\Encode-Batch.ps1 -Source S:\Sources\Movies -Dest E:\Encodes -SkipVC1 $true
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Dest,

    # Ladder mode (default): rungs, weakest/smallest first.
    [hashtable[]]$Ladder = @(
        @{ Cqp = 28; Aq = 8 },
        @{ Cqp = 26; Aq = 8 },
        @{ Cqp = 24; Aq = 8 },
        @{ Cqp = 23; Aq = 8 },
        @{ Cqp = 22; Aq = 8 },
        @{ Cqp = 20; Aq = 8 },
        @{ Cqp = 18; Aq = 8 }
    ),

    # Fixed mode: give this to encode exactly these variants for every title (no search).
    [hashtable[]]$Variants,

    # Encoder slots: how many variants (of any titles) encode at once.
    [ValidateRange(1, 2)][int]$Threads = 2,

    # VMAF slots: how many compare_encode runs (in WSL) at once, alongside the encodes. Each one
    # decodes the source and the encode at the same time on the GPU's video decoders, which one
    # run already keeps busy, so a second run mostly just shares them.
    [ValidateRange(1, 4)][int]$VmafThreads = 1,

    # Skip VC-1 sources. Off by default now that compare_encode scores them reliably (it decodes
    # VC-1 on the CPU). -SkipVC1 $true to leave them out.
    [bool]$SkipVC1 = $false,

    [int]$MinFreeGB = 200,
    [int]$MinFreeDoviGB = 400,

    # Where the big working files go: local copies of sources ("<name> - source.mkv"), Dolby
    # Vision 7 copies and their converted "<name> - p8.1.mkv". Mirrors the folders under -Source.
    # Point it at another drive so these don't compete with the encodes for space; it can change
    # between runs (files left in the old place are just made again; ones in Dest are still found).
    # Default: Dest.
    [string]$WorkDir = '',

    # At most this many Dolby Vision 7 titles hold files in -WorkDir at once (downloading,
    # converting, or encoding from the converted copy). Others wait their turn.
    [ValidateRange(1, 4)][int]$MaxDoviTitles = 2,
    # How many Dolby Vision 7 preps (copy, inspect, convert or bake) may run at once. Prep is
    # otherwise one title at a time, and a bake holds it for an hour or more. With 2+, while
    # every running prep is a Dolby Vision 7 one, the next Dolby Vision 7 title is prepped
    # alongside (only those: other titles still prep one at a time), even one that would
    # otherwise wait for its folder's first pick. The disk checks are the same (-MinFreeDoviGB,
    # the wait for room to bake), and -MaxDoviTitles still caps the titles holding work files
    # (raised to -DoviThreads if it's lower).
    [ValidateRange(1, 4)][int]$DoviThreads = 1,

    # VMAF bar a variant must meet to pass.
    [double]$MinMean = 94,
    [double]$MinP1 = 80,
    [double]$MinMin = 75,

    # Size rules, as video stream % of the source's video stream (see .DESCRIPTION).
    [double]$MaxPct = 70,        # hard cap: bigger variants don't pass
    [double]$TargetPct = 20,     # the search aims here; the passer closest to it is suggested
    # A passer within this many points of -TargetPct ends the search: the rungs next to it (about
    # 1.4x / 0.7x its size per 2 CQP) would land further from -TargetPct, so they can't win. With
    # 20%: 17-23% stops. 0 turns it off.
    [double]$CloseEnoughPct = 3,

    # Top bar: a passing variant under -TargetPct that also meets ALL of these is good enough to
    # take the extra space savings. The search stops climbing toward -TargetPct, and the biggest
    # such variant is suggested (e.g. animation that compresses very well). -TopMean 101 turns it off.
    [double]$TopMean = 97,
    [double]$TopP1 = 85,
    [double]$TopMin = 80,

    # Folder memory: a later title skips a rung next to its folder's pick when the title that set
    # the pick already tried that rung and this title's result at the pick is about the same:
    # same pass/fail, size within SimilarPct points, and (stepping smaller) VMAF not better by
    # more than SimilarVmaf on mean/p1/min. 0 turns it off.
    [double]$SimilarPct = 3,
    [double]$SimilarVmaf = 1,
    # ...except when the other title's result at that rung only just failed: every metric it
    # missed (mean / p1 / min) within this % of its bar (e.g. 1: a 75 min bar, 74.25+). 0: always skip.
    [double]$NearMissPct = 1,

    # Don't try a rung that would very likely be pointless:
    #   SkipMarginPct: a passing rung's mean, p1 or min clears its bar by less than this % (e.g.
    #     1: a 93.5 mean bar needs 94.44), so the next weaker rung would very likely fail. Per 2
    #     CQP between the rungs (half for a rung 1 CQP away; rungs differing only in AQ are tried).
    #     1 is below the smallest 2-CQP drop seen so far (mean -1.4%, p1 -2.8%, min -4.2%), so it
    #     only skips rungs that even a small drop would fail.
    #   SkipSizePct: a rung is already within this many points of -MaxPct (e.g. 5 with a 70% cap:
    #     65% or more), so the next stronger rung would very likely be over the cap.
    # The skip is logged ("KNOWN ... skipped ..."). 0 turns either off.
    [double]$SkipMarginPct = 1,
    [double]$SkipSizePct = 5,

    # Ladder mode, once a title has a suggested variant: add the Blu-ray audio to it with
    # Add-BluRayAudio (-Replace), move it up to the mirrored folder (Dest\...\<name>.mkv), and
    # delete this title's other variants. -NoAudio skips the audio, -KeepVariants the deleting.
    # A SOURCE folder holding a file with one of these names is skipped entirely: its MKVs and
    # everything in its sub-folders (e.g. a whole series from one file in the series folder).
    # DONE = finished and signed off, SKIP = left out for now; they work the same, the names are
    # just for you. Only folders under -Source count. '' turns it off.
    [string[]]$CompleteMarker = @('DONE', 'SKIP'),

    [string]$AddBluRayAudio = (Join-Path $PSScriptRoot 'Add-BluRayAudio.ps1'),
    # The worker scripts: NVEncC encodes (Encode-Video) and Dolby Vision 7 handling: inspect,
    # convert or bake to 8.1 or keep as profile 7, and the 1080p SDR reference
    # (Convert-DolbyVision). Both need Encode-Batch.Common.ps1 next to them.
    [string]$EncodeVideo = (Join-Path $PSScriptRoot 'Encode-Video.ps1'),
    [string]$ConvertDolbyVision = (Join-Path $PSScriptRoot 'Convert-DolbyVision.ps1'),
    # For baking a Dolby Vision 7 FEL into 8.1: dovi_tool.exe, and VapourSynth's vspipe.exe (or a
    # portable install's vspipe.bat) with the ffms2 and felbaker plugins autoloaded. Full paths,
    # or names on PATH. Without them, Dolby Vision 7 titles are skipped.
    [string]$DoviTool = 'dovi_tool',
    [string]$VsPipe = 'vspipe',
    # Decoder threads per layer for a bake (ffms2; -1 = all logical CPUs). The base layer's decode
    # sets the bake's speed, so the default uses every core; lower it to leave the CPU some room
    # for the encodes and scoring running alongside.
    [ValidateRange(-1, 64)][int]$BakeThreads = -1,
    # -NoAudio: no audio step (you add it by hand later); the title's local copy of its source is
    # kept for that (not deleted at the end), and listed at the end of the run.
    [switch]$NoAudio,
    # Passed to Add-BluRayAudio: a new default track from the main track (AC-3 5.1 / AAC) instead
    # of copying the TrueHD's AC-3 core or an existing same mix (e.g. a core under 448 kbps).
    [switch]$NewDefaultTrack,
    # Passed to Add-BluRayAudio as -PassthruCommentaries None: no commentary detection, so no
    # commentary audio tracks are kept (for a series whose stereo tracks get mistaken for
    # commentary). Commentary subtitles are still made (Convert-Subtitles tells them apart by
    # their text, not the audio).
    [switch]$SkipCommentaries,
    [switch]$KeepVariants,

    # ...then .srt subtitles with Convert-Subtitles (OCR of the English tracks with seconv and
    # PaddleOCR, shifted like the audio; see "Subtitles"). -NoSubtitles skips it. -SeConv
    # is passed on to it ('' = its default: seconv on PATH; SeConv in the settings file's [All]
    # section sets both scripts). It uses the replace rules in SE_Replace_Rules.template, next
    # to it.
    [string]$ConvertSubtitles = (Join-Path $PSScriptRoot 'Convert-Subtitles.ps1'),
    [switch]$NoSubtitles,
    [string]$SeConv = '',

    # Ladder mode: a title where no variant passes is finished with its SOURCE instead (copied
    # into place, then audio, subtitles, move up, failed encodes deleted), rather than left
    # for review. Off by default: review the failures first, then re-run with this. It only acts
    # once variants were scored: a title whose encodes fail outright needs -UseSourceVideo.
    [switch]$UseSourceFallback,

    # Don't encode the video: each title keeps its source's video, and the rest of the pipeline
    # runs as usual on a copy of the source: subtitles OCR'd, the audio rebuilt (default track,
    # masters, commentaries; the source's other audio and subtitle tracks dropped), the result
    # moved up. E.g. for a source ffmpeg can't encode. Titles finished by an earlier run are
    # skipped as usual. Not for Dolby Vision 7 titles (skipped: run those without it).
    [switch]$UseSourceVideo,

    # Only (re)write the reports: for each Dest folder where every title is finished, write its
    # _encode-batch_all.md / .csv from the titles' saved results (loose, or in its "encode logs.zip")
    # and bundle its files into the zip, as at the end of a run. Nothing is encoded, copied or
    # unzipped, folders with a title not finished are left alone, and DONE / SKIP markers are
    # ignored (a signed-off folder gets its report too). E.g. for finished folders moved to a network drive:
    # -Source the Blu-ray tree, -Dest the mirrored tree they were moved to.
    [switch]$ReportsOnly,
    # With -ReportsOnly: a title not finished by Encode-Batch whose "<name>.mkv" is in its Dest
    # folder counts as finished by hand (e.g. one you encoded yourself after nothing passed): its
    # <name>.final.json is written (Variant "manual"), so the folder's report and zip can be made.
    # It's listed as "Finished by hand", with whatever variants were scored. Titles without that
    # file still hold the folder back.
    [switch]$MarkFinished,

    # Copy each source to -WorkDir (as "<name> - source.mkv") during prep, so the encodes, VMAF
    # scoring, CropDetect and Add-BluRayAudio all read it locally instead of from the network drive.
    # Deleted once the title is finished. Default: on with -WorkDir, off without it (the source
    # is taken to be local already and is read in place; it's never modified). Dolby Vision 7
    # titles are always copied either way (their copy is converted). Set it to override.
    [bool]$LocalCopy = $true,

    [string]$NVEncC = (Join-Path $env:APPDATA 'NVEnc\NVEncC64.exe'),
    [string]$CropDetect = (Join-Path $PSScriptRoot 'CropDetect.ps1'),
    # Which of CropDetect's crops to encode with: Strict (default) = solid black bars only, on
    # every side that has them; Suggested = also soft (darkened) edges, only beside black bars;
    # Full = also all soft edges. All three are saved in <name>.crop.json, so switching needs no
    # rescan. A crop.json you edited by hand is always used as is.
    [ValidateSet('Strict', 'Suggested', 'Full')][string]$CropMode = 'Strict',
    # How NVEncC decodes the source. avsw (default) = on the CPU, leaving the GPU's video decoder
    # to compare_encode, which decodes two streams per score on it; avhw = on the GPU's decoder.
    [ValidateSet('avhw', 'avsw')][string]$Decoder = 'avsw',

    # WSL side. Commands must be on PATH for a login shell (bash -l), or give full paths.
    [string]$WslDistro,
    [string]$WslMountRoot = '/mnt',
    [string]$CompareEncodeCmd = 'compare_encode',
    [string]$DoviConvertCmd = 'dovi_convert',
    # When a drive's files aren't visible in WSL (network drives' mounts there drop from time
    # to time), it's mounted again as root: wsl -u root mount -t drvfs X: /mnt/x. To run your
    # own command instead (as your user, e.g. a script that mounts your shares), give it here.
    [string]$RemountCmd = '',

    # Encode only; don't run compare_encode.
    [switch]$SkipVmaf
)

# Defaults from the settings file (encode-settings.ini) for parameters not given, and paths
# as typed or tab-completed: Shared.ps1, next to this script.
if (-not [IO.File]::Exists((Join-Path $PSScriptRoot 'Shared.ps1'))) { throw "Shared.ps1 not found next to this script ($PSScriptRoot); keep the scripts together." }
. (Join-Path $PSScriptRoot 'Shared.ps1')
$script:SettingsUsed = @(Get-ScriptSettings $MyInvocation.MyCommand $PSBoundParameters)
foreach ($setting in $script:SettingsUsed) { Set-Variable -Name $setting.Name -Value $setting.Value -WhatIf:$false }

$ErrorActionPreference = 'Stop'
$started = Get-Date
$runId = $started.ToString('yyyyMMdd_HHmmss')

# Programs started from here (ffprobe, wsl, NVEncC, ...) run in PowerShell's current folder; if that
# folder no longer exists (e.g. deleted after an earlier run) Windows refuses with "The directory
# name is invalid". Work from the temp folder in that case (your location is restored at the end).
$script:PushedLocation = $false
$cwdNow = ''; try { $cwdNow = (Get-Location).ProviderPath } catch { }
if (-not $cwdNow -or -not [IO.Directory]::Exists($cwdNow)) {
    Push-Location -LiteralPath ([IO.Path]::GetTempPath())
    $script:PushedLocation = $true
    Write-Host "Note: the current folder '$cwdNow' doesn't exist any more; working from $([IO.Path]::GetTempPath()) instead." -ForegroundColor Yellow
}

# =====================================================================================
# Helpers shared by the orchestrator and the worker jobs (jobs are separate processes,
# so these are passed in as text and dot-sourced there): the general ones from
# Encode-Batch.Common.ps1 (shared with Encode-Video.ps1 and Convert-DolbyVision.ps1), plus
# Encode-Batch's own below. Put together as $Helpers further down.
# =====================================================================================
$BatchHelpers = {
    # The crop to use from a crop.json (CropDetect -Plumbing): its top level is the crop in use,
    # Mode says which kind it is, and Crops holds all three (Strict: black bars only; Suggested:
    # plus soft edges beside black bars; Full: plus all soft edges). A different -CropMode
    # switches to that one and rewrites the file. A top level that matches none of them was
    # edited by hand and is always kept, as is a crop.json from an older CropDetect (no Crops).
    function Select-CropMode {
        param($Crop, [string]$Mode, [string]$Path)
        if (-not $Crop -or -not $Crop.PSObject.Properties['Crops'] -or -not $Crop.Crops) { return $Crop }
        $want = $Crop.Crops.PSObject.Properties[$Mode]
        if (-not $want) { return $Crop }
        $want = $want.Value
        $keys = 'Width', 'Height', 'Left', 'Top', 'Right', 'Bottom'
        $same = { param($a, $b) -not @($keys | Where-Object { [int]$a.$_ -ne [int]$b.$_ }).Count }
        $cur = [string]$Crop.Mode
        $curBox = $(if ($cur -and $Crop.Crops.PSObject.Properties[$cur]) { $Crop.Crops.$cur } else { $null })
        if ($curBox -and -not (& $same $Crop $curBox)) {
            Write-Log "Crop: $([IO.Path]::GetFileName($Path)) was edited by hand; using it as is (-CropMode $Mode not applied)"
            return $Crop
        }
        if ($cur -eq $Mode) { return $Crop }
        foreach ($k in $keys) { $Crop.$k = [int]$want.$k }
        $Crop | Add-Member -NotePropertyName Mode -NotePropertyValue $Mode -Force
        try { [IO.File]::WriteAllText($Path, ($Crop | ConvertTo-Json -Compress -Depth 4), $script:Utf8) } catch { }
        $Crop
    }

    # Frames shown before a file's first keyframe (from its first 300 packets): a source cut
    # mid-sequence (e.g. an episode taken out of one long stream on the disc) starts with frames
    # that need the previous scene to decode. Decoders, and so the encoder, throw them away, so
    # the encode starts that much later in the source's picture. Returns Frames and Seconds.
    function Get-LeadingFrames {
        param([string]$Path)
        $res = [pscustomobject]@{ Frames = 0; Seconds = 0.0 }
        try {
            $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            $rate = "$(& ffprobe -v error -select_streams v:0 -show_entries stream=r_frame_rate -of csv=p=0 $Path 2>$null)".Trim()
            $rows = @(& ffprobe -v error -select_streams v:0 -read_intervals '%+#300' -show_entries packet=pts_time,flags -of csv=p=0 $Path 2>$null)
            $ErrorActionPreference = $eap
            $fd = 1001.0 / 24000
            if ($rate -match '^(\d+)/(\d+)$' -and [double]$Matches[1] -gt 0) { $fd = [double]$Matches[2] / [double]$Matches[1] }
            $inv = [Globalization.CultureInfo]::InvariantCulture
            $pts = New-Object System.Collections.Generic.List[double]
            $k = -1; $kp = 0.0
            foreach ($r in $rows) {
                $p = "$r".Split(',')
                $t = 0.0
                if ($p.Count -lt 2 -or -not [double]::TryParse($p[0], [Globalization.NumberStyles]::Float, $inv, [ref]$t)) { continue }
                $pts.Add($t)
                if ($k -lt 0 -and $p[1].Contains('K')) { $k = $pts.Count - 1; $kp = $t }
            }
            if ($k -gt 0) {
                $n = @($pts | Where-Object { $_ -lt $kp - $fd / 4 }).Count
                $res.Frames = $n; $res.Seconds = [Math]::Round($n * $fd, 3)
            }
        } catch { }
        $res
    }

    # -SourceGB: the original's video stream (GB of 10^9 bytes), when compare_encode's "original"
    # isn't it (a Dolby Vision 7 title scored against its 8.1 copy); Pct is measured against it.
    function Read-VmafResult {
        param([string[]]$Lines, [double]$SourceGB = 0)
        $r = [ordered]@{ Mean = $null; P1 = $null; Min = $null; VideoGB = $null; SourceGB = $null; RefGB = $null; Pct = $null; Mbps = $null; Model = ''; Warning = $false; StartFrame = $null }
        foreach ($l in $Lines) {
            if ($l -match '^\s*pooled\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)') {
                $r.Mean = [double]$Matches[1]; $r.P1 = [double]$Matches[2]; $r.Min = [double]$Matches[3]
            } elseif ($l -match '^Sizes.*?original ([\d.]+) GB, encode ([\d.]+) GB \((\d+)% of original\), encode avg ([\d.]+) Mbps') {
                $r.SourceGB = [double]$Matches[1]; $r.VideoGB = [double]$Matches[2]; $r.Pct = [double]$Matches[3]; $r.Mbps = [double]$Matches[4]
                # compare_encode rounds to a whole percent; recompute to 0.1 so close variants still order.
                if ($r.SourceGB -gt 0) { $r.Pct = [Math]::Round($r.VideoGB / $r.SourceGB * 100, 1) }
            } elseif ($l -match '^VMAF model: (\S+)') {
                $r.Model = $Matches[1]
            } elseif ($l -match "^Start: the encode's first frame is the original's frame (-?\d+)") {
                $r.StartFrame = [int]$Matches[1]
            } elseif ($l -match 'WARNING: (alignment differs|no shift|durations differ|the best shift .* search limit|the whole-file score has)') {
                $r.Warning = $true
            }
        }
        if ($null -ne $r.P1 -and $r.P1 -le 0) { $r.Warning = $true }
        if ($SourceGB -gt 0 -and $null -ne $r.VideoGB) {
            $r.RefGB = $r.SourceGB; $r.SourceGB = [Math]::Round($SourceGB, 2)
            $r.Pct = [Math]::Round($r.VideoGB / $SourceGB * 100, 1)
        }
        [pscustomobject]$r
    }

    # Pass = mean/p1/min at or above the bar, at most MaxPct of the source (video stream vs video
    # stream), and no VMAF alignment warning.
    function Get-VariantClass {
        param($Row, [double]$MinMean, [double]$MinP1, [double]$MinMin, [double]$MaxPct)
        if ($Row.Status -ne 'Done' -or $null -eq $Row.Mean -or $null -eq $Row.VideoGB -or $Row.Warning) { return 'error' }
        $q = $Row.Mean -ge $MinMean -and $Row.P1 -ge $MinP1 -and $Row.Min -ge $MinMin
        $over = $null -ne $Row.Pct -and $Row.Pct -gt $MaxPct
        if ($q -and -not $over) { 'pass' } elseif ($q) { 'overcap' } elseif ($over) { 'fail+overcap' } else { 'fail' }
    }

    # Marks Pass / OverCap / Dominated / Suggested (and clears Hint) on variant rows, in place.
    # Suggested = the passing variant whose size is closest to TargetPct of the source, either
    # direction; ties go to the smaller file. Returns its name, or $null when nothing passes.
    # Top bar: also passes TopMean/TopP1/TopMin while under TargetPct. If any variant does, the
    # biggest of those is suggested instead (take the savings rather than climb to TargetPct).
    function Test-TopBar {
        param($Row, [double]$TargetPct, [double]$TopMean, [double]$TopP1, [double]$TopMin)
        $null -ne $Row.Pct -and $Row.Pct -le $TargetPct -and $Row.Mean -ge $TopMean -and $Row.P1 -ge $TopP1 -and $Row.Min -ge $TopMin
    }

    function Set-Suggestion {
        param($Rows, [double]$MinMean, [double]$MinP1, [double]$MinMin, [double]$MaxPct = 65, [double]$TargetPct = 20,
            [double]$TopMean = 1000, [double]$TopP1 = 1000, [double]$TopMin = 1000)
        foreach ($r in $Rows) {
            foreach ($k in 'Pass', 'OverCap', 'Dominated', 'Suggested', 'Top') {
                if ($r.PSObject.Properties[$k]) { $r.$k = $false } else { $r | Add-Member -NotePropertyName $k -NotePropertyValue $false }
            }
            if ($r.PSObject.Properties['Hint']) { $r.Hint = '' } else { $r | Add-Member -NotePropertyName Hint -NotePropertyValue '' }
            if ($r.PSObject.Properties['Why']) { $r.Why = '' } else { $r | Add-Member -NotePropertyName Why -NotePropertyValue '' }
        }
        $scored = @($Rows | Where-Object { (Get-VariantClass $_ $MinMean $MinP1 $MinMin $MaxPct) -ne 'error' })
        foreach ($r in $scored) {
            $c = Get-VariantClass $r $MinMean $MinP1 $MinMin $MaxPct
            $r.Pass = $c -eq 'pass'
            $r.OverCap = $c -like '*overcap'
            $why = @()
            if ($r.Mean -lt $MinMean) { $why += 'mean {0:0.00} < {1}' -f $r.Mean, $MinMean }
            if ($r.P1 -lt $MinP1) { $why += 'p1 {0:0.00} < {1}' -f $r.P1, $MinP1 }
            if ($r.Min -lt $MinMin) { $why += 'min {0:0.00} < {1}' -f $r.Min, $MinMin }
            if ($r.OverCap) { $why += '{0:0.#}% > {1}% cap' -f $r.Pct, $MaxPct }
            $r.Why = $why -join ', '
            foreach ($o in $scored) {
                if ($o -eq $r) { continue }
                $noWorse = $o.VideoGB -le $r.VideoGB -and $o.Mean -ge $r.Mean -and $o.P1 -ge $r.P1 -and $o.Min -ge $r.Min
                $better = $o.VideoGB -lt $r.VideoGB -or $o.Mean -gt $r.Mean -or $o.P1 -gt $r.P1 -or $o.Min -gt $r.Min
                if ($noWorse -and $better) { $r.Dominated = $true; break }
            }
        }
        $passers = @($scored | Where-Object { $_.Pass })
        if (-not $passers.Count) { return $null }
        $top = @($passers | Where-Object { Test-TopBar $_ $TargetPct $TopMean $TopP1 $TopMin })
        foreach ($r in $top) { $r.Top = $true }
        if ($top.Count) {
            $pick = @($top | Sort-Object @{ Expression = { $_.Pct }; Descending = $true }, VideoGB)[0]
            $pick.Suggested = $true
            return $pick.Name
        }
        $pick = @($passers | Sort-Object @{ Expression = { if ($null -eq $_.Pct) { 1e9 } else { [Math]::Abs($_.Pct - $TargetPct) } } }, VideoGB)[0]
        $pick.Suggested = $true
        return $pick.Name
    }

    # For a title where nothing passed (call after Set-Suggestion): the nearest miss, i.e. the
    # highest-mean variant under the size cap (or the smallest one if all are over it), and why.
    function Get-ClosestMiss {
        param($Rows)
        $scored = @($Rows | Where-Object { $_.PSObject.Properties['Why'] -and $_.Why })
        if (-not $scored.Count) { return '' }
        $under = @($scored | Where-Object { -not $_.OverCap })
        $r = if ($under.Count) { @($under | Sort-Object Mean -Descending)[0] } else { @($scored | Sort-Object VideoGB)[0] }
        '{0} {1:0.00}/{2:0.00}/{3:0.00} at {4:0.#}% ({5})' -f $r.Name, $r.Mean, $r.P1, $r.Min, $r.Pct, $r.Why
    }

    # One step of the ladder search. Rungs are indexed weakest/smallest (0) to strongest/biggest.
    # $Tried maps rung index -> finished row, or $null while it's queued / encoding / scoring.
    # Returns the rung to encode next, -1 to wait for the ones in flight, or -2 when finished.
    #   - Start rungs first (all at once, so both encoder slots can take one).
    #   - Some pass: finished if one is within CloseEnoughPct points of TargetPct. Else if the
    #     smallest passer is still above TargetPct, try the next smaller rung; if the biggest
    #     passer is below TargetPct, try the next bigger untried one (past stronger rungs that
    #     failed the bar, not past one over the cap), unless a passer under TargetPct
    #     meets the top bar (TopMean/TopP1/TopMin). If passers sit on both sides of TargetPct with
    #     untried rungs between them, try the middle one of those. Otherwise finished.
    #   - None pass: passes the bar but over the cap -> try smaller; fails the bar -> try bigger.
    #   - Never repeats a rung, so it always ends (at worst at an end of the ladder).
    #   - $Skip: rungs to treat as already answered (see Get-KnownRungReason); never proposed.
    function Get-LadderNext {
        param([hashtable]$Tried, [int]$Count, [int[]]$Start, [double]$MinMean, [double]$MinP1, [double]$MinMin,
            [double]$MaxPct = 65, [double]$TargetPct = 20, [hashtable]$Skip = @{},
            [double]$TopMean = 1000, [double]$TopP1 = 1000, [double]$TopMin = 1000, [double]$CloseEnoughPct = 0)
        foreach ($i in @($Start)) { if ($i -ge 0 -and $i -lt $Count -and -not $Tried.ContainsKey($i) -and -not $Skip.ContainsKey($i)) { return $i } }
        foreach ($k in @($Tried.Keys)) { if ($null -eq $Tried[$k]) { return -1 } }
        $ok = @(); $overcap = @(); $fail = @()
        foreach ($k in @($Tried.Keys)) {
            switch (Get-VariantClass $Tried[$k] $MinMean $MinP1 $MinMin $MaxPct) {
                'pass' { $ok += [int]$k } 'overcap' { $overcap += [int]$k } 'fail' { $fail += [int]$k }
            }
        }
        $open = { param([int]$i) $i -ge 0 -and $i -lt $Count -and -not $Tried.ContainsKey($i) -and -not $Skip.ContainsKey($i) }
        if ($ok.Count) {
            $lo = [int]($ok | Measure-Object -Minimum).Minimum
            $hi = [int]($ok | Measure-Object -Maximum).Maximum
            $loPct = $Tried[$lo].Pct; $hiPct = $Tried[$hi].Pct
            # A passer this close to TargetPct: a neighbouring rung (about 1.4x the size, or 0.7x)
            # would land further away, so it can't win.
            if ($CloseEnoughPct -gt 0 -and @($ok | Where-Object { $null -ne $Tried[$_].Pct -and [Math]::Abs($Tried[$_].Pct - $TargetPct) -le $CloseEnoughPct }).Count) { return -2 }
            if (($null -eq $loPct -or $loPct -gt $TargetPct) -and (& $open ($lo - 1))) { return $lo - 1 }
            # Under TargetPct but over the top bar: good enough, don't climb for size.
            $topHit = @($ok | Where-Object { Test-TopBar $Tried[$_] $TargetPct $TopMean $TopP1 $TopMin }).Count
            # Stepping up goes past a stronger rung that failed the bar (it happens: e.g. cqp22 aq4's
            # min under cqp24 aq8's), to the next untried one; it stops at a rung over the size cap
            # (or one ruled out by the skip rules).
            if ($null -ne $hiPct -and $hiPct -lt $TargetPct -and -not $topHit) {
                for ($i = $hi + 1; $i -lt $Count; $i++) {
                    if ($Skip.ContainsKey($i)) { break }
                    if (-not $Tried.ContainsKey($i)) { return $i }
                    $c = Get-VariantClass $Tried[$i] $MinMean $MinP1 $MinMin $MaxPct
                    if ($c -eq 'overcap' -or $c -eq 'fail+overcap') { break }
                }
            }
            # Passers either side of TargetPct with untried rungs between them (e.g. start rungs
            # 11.9% and 25.7% with one between): one in between will very likely pass too, at a
            # size between theirs, so try it. The middle one first.
            if (-not $topHit) {
                $below = @($ok | Where-Object { $null -ne $Tried[$_].Pct -and $Tried[$_].Pct -lt $TargetPct })
                $above = @($ok | Where-Object { $null -ne $Tried[$_].Pct -and $Tried[$_].Pct -gt $TargetPct })
                if ($below.Count -and $above.Count) {
                    $b = [int]($below | Measure-Object -Maximum).Maximum; $a = [int]($above | Measure-Object -Minimum).Minimum
                    $mid = ($a + $b) / 2.0
                    $between = @(for ($i = $b + 1; $i -lt $a; $i++) { if (& $open $i) { $i } }) | Sort-Object { [Math]::Abs($_ - $mid) }, { $_ }
                    if (@($between).Count) { return [int]@($between)[0] }
                }
            }
            return -2
        }
        if ($overcap.Count) { $i = [int]($overcap | Measure-Object -Minimum).Minimum - 1; if (& $open $i) { return $i } }
        if ($fail.Count) { $i = [int]($fail | Measure-Object -Maximum).Maximum + 1; if (& $open $i) { return $i } }
        -2
    }

    # Whether the next rung is very likely pointless, judged from its neighbour's result:
    #   - stepping to a weaker rung from a passer whose mean, p1 or min clears the bar by less than
    #     $QualityPct % (e.g. 1: a 93.5 mean bar needs 94.44): the weaker one would fail.
    #     Scaled by how far apart the two rungs' CQPs are, per 2 CQP (so 1% for a rung 1 CQP away,
    #     0 for rungs that only differ in AQ); unscaled when a rung has no CQP.
    #   - stepping to a stronger (bigger) rung from one within $SizePct points of the size cap
    #     (e.g. 5 with a 70% cap: 65% or more): the stronger one would be over the cap.
    # Returns the reason to skip, or ''. $Cqps: each rung's CQP (NaN if none).
    function Get-MarginSkipReason {
        param([hashtable]$Tried, [int]$Rung, [string[]]$Names, [double[]]$Cqps, [double]$MinMean, [double]$MinP1, [double]$MinMin,
            [double]$MaxPct, [double]$QualityPct = 1, [double]$SizePct = 5)
        $doneKeys = @($Tried.Keys | Where-Object { $null -ne $Tried[$_] } | ForEach-Object { [int]$_ })
        $upper = @($doneKeys | Where-Object { $_ -gt $Rung } | Sort-Object | Select-Object -First 1)
        $lower = @($doneKeys | Where-Object { $_ -lt $Rung } | Sort-Object -Descending | Select-Object -First 1)
        if ($QualityPct -gt 0 -and $upper.Count) {
            $u = $Tried[$upper[0]]
            if ((Get-VariantClass $u $MinMean $MinP1 $MinMin $MaxPct) -eq 'pass') {
                $need = $QualityPct
                if ($Cqps -and $Rung -lt $Cqps.Count -and $upper[0] -lt $Cqps.Count -and -not [double]::IsNaN($Cqps[$Rung]) -and -not [double]::IsNaN($Cqps[$upper[0]])) {
                    $need = $QualityPct * [Math]::Abs($Cqps[$Rung] - $Cqps[$upper[0]]) / 2
                }
                if ($need -gt 0) {
                    foreach ($m in @(@('Mean', $MinMean, 'mean'), @('P1', $MinP1, 'p1'), @('Min', $MinMin, 'min'))) {
                        $bar = [double]$m[1]
                        if ($bar -le 0) { continue }
                        $have = ([double]$u.($m[0]) / $bar - 1) * 100
                        if ($have -lt $need) {
                            return ("skipped {0}: {1}'s {2} {3:0.00} clears the {4} bar by only {5:0.0}% (under {6:0.#}%), so {0} would very likely fail" -f
                                $Names[$Rung], $Names[$upper[0]], $m[2], [double]$u.($m[0]), $bar, $have, $need)
                        }
                    }
                }
            }
        }
        if ($SizePct -gt 0 -and $lower.Count) {
            $l = $Tried[$lower[0]]
            if ($null -ne $l.Pct -and $l.Pct -ge $MaxPct - $SizePct -and $l.Pct -lt $MaxPct -and (Get-VariantClass $l $MinMean $MinP1 $MinMin $MaxPct) -ne 'error') {
                return ("skipped {0}: {1} is already {2:0.#}% of the source (within {3:0.#} points of the {4:0.#}% cap), so {0} would very likely be over it" -f
                    $Names[$Rung], $Names[$lower[0]], $l.Pct, $SizePct, $MaxPct)
            }
        }
        ''
    }

    # Whether rung $Rung can be skipped for a title because its folder's reference title already
    # answered it. $Ref = @{ Name; Pick (rung it chose); Rows (rung -> row it encoded) }.
    # Only for a neighbour of the reference's pick: the reference tried both and chose its pick, so
    # if this title's result at that pick is about the same (same pass/fail, size within
    # SimilarPct points, and when stepping smaller, quality not better by more than SimilarVmaf),
    # the neighbour would very likely lose again. Returns the reason, or '' to encode it.
    function Get-KnownRungReason {
        param($Ref, [hashtable]$Tried, [int]$Rung, [string[]]$Names, [double]$MinMean, [double]$MinP1, [double]$MinMin,
            [double]$MaxPct = 65, [double]$SimilarPct = 3, [double]$SimilarVmaf = 1, [double]$NearMissPct = 1)
        if ($SimilarPct -le 0 -or -not $Ref -or [Math]::Abs($Rung - $Ref.Pick) -ne 1) { return '' }
        $p = [int]$Ref.Pick
        $mine = $Tried[$p]; $theirs = $Ref.Rows[$p]; $theirsN = $Ref.Rows[$Rung]
        if (-not $mine -or -not $theirs -or -not $theirsN) { return '' }
        $cm = Get-VariantClass $mine $MinMean $MinP1 $MinMin $MaxPct
        if ($cm -eq 'error' -or $cm -ne (Get-VariantClass $theirs $MinMean $MinP1 $MinMin $MaxPct)) { return '' }
        if ((Get-VariantClass $theirsN $MinMean $MinP1 $MinMin $MaxPct) -eq 'error') { return '' }
        if ($null -eq $mine.Pct -or $null -eq $theirs.Pct -or [Math]::Abs($mine.Pct - $theirs.Pct) -gt $SimilarPct) { return '' }
        if ($Rung -lt $p) {
            foreach ($k in 'Mean', 'P1', 'Min') { if ($mine.$k -gt $theirs.$k + $SimilarVmaf) { return '' } }
            # Their weaker rung only just failed on quality (and fit the size cap): could pass here.
            if ($NearMissPct -gt 0 -and $null -ne $theirsN.Pct -and $theirsN.Pct -le $MaxPct) {
                $missed = @(foreach ($m in @(@('Mean', $MinMean), @('P1', $MinP1), @('Min', $MinMin))) {
                    $bar = [double]$m[1]
                    if ($bar -gt 0 -and [double]$theirsN.($m[0]) -lt $bar) { ($bar - [double]$theirsN.($m[0])) / $bar * 100 } })
                if ($missed.Count -and -not @($missed | Where-Object { $_ -gt $NearMissPct }).Count) { return '' }
            }
        }
        $nTheirs = if ($null -ne $theirsN.Pct) { '{0:0.#}%' -f $theirsN.Pct } else { 'n/a' }
        "skipped {0}: {1} was {2:0.#}% at {3} (this title {4:0.#}%) and its {0} ({5}, {6:0.00}/{7:0.00}/{8:0.00}) lost to {3}" -f `
            $Names[$Rung], $Ref.Name, $theirs.Pct, $Names[$p], $mine.Pct, $nTheirs, $theirsN.Mean, $theirsN.P1, $theirsN.Min
    }

    function Format-VariantTable {
        param($Rows)
        $out = @('| Variant | Mean | p1 | Min | Video GB | % src | Mbps | Notes |', '|---|---|---|---|---|---|---|---|')
        foreach ($r in $Rows) {
            $notes = @()
            if ($r.Suggested) { $notes += '**suggested**' }
            if ($r.Pass -and -not $r.Suggested) { $notes += 'passes' }
            if ($r.PSObject.Properties['Top'] -and $r.Top) { $notes += 'top bar' }
            if ($r.PSObject.Properties['Hint'] -and $r.Hint) { $notes += $r.Hint }
            if ($r.PSObject.Properties['Why'] -and $r.Why) { $notes += $r.Why }
            elseif ($r.PSObject.Properties['OverCap'] -and $r.OverCap) { $notes += 'over the size cap' }
            if ($r.Dominated) { $notes += 'dominated' }
            if ($r.Warning) { $notes += 'VMAF alignment warning' }
            if ($null -ne $r.Mbps -and $r.Mbps -gt 40) { $notes += 'avg > 40 Mbps (HEVC L5.1 Main limit)' }
            if ($r.Status -ne 'Done') { $notes += $r.Status }
            if ($r.Error) { $notes += $r.Error }
            $f = { param($v, $fmt) if ($null -eq $v) { '-' } else { $fmt -f $v } }
            $name = if ($r.Suggested) { "**$($r.Name)**" } else { $r.Name }
            $out += '| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} |' -f $name,
                (& $f $r.Mean '{0:0.00}'), (& $f $r.P1 '{0:0.00}'), (& $f $r.Min '{0:0.00}'),
                (& $f $r.VideoGB '{0:0.00}'), (& $f $r.Pct '{0:0.#}%'), (& $f $r.Mbps '{0:0.0}'), ($notes -join ', ')
        }
        $out
    }
}

# =====================================================================================
# Workers. Each runs in its own job process; config arrives (and the result leaves) as JSON,
# because job serialization only keeps one level of nesting and would turn argument arrays
# into the string "System.Object[]".
#   Prep worker:    one per title, one at a time. Local copy, Dolby Vision 7 (Convert-DolbyVision.ps1)
#                   + crop detection (CropDetect.ps1).
#   Variant worker: one per (title, variant), up to -Threads at once. Encode (Encode-Video.ps1) + VMAF.
# The worker scripts run inside the job (with -Plumbing), logging to the title's log.
# =====================================================================================
$WorkerHeader = {
    param([string]$CfgJson)
    # 'Continue', not 'Stop': in Windows PowerShell, 2>&1 on a native program (ffprobe, and the
    # ffmpeg calls inside CropDetect) raises terminating errors under 'Stop'. Failures that must
    # stop the job are checked explicitly or use -ErrorAction Stop.
    $ErrorActionPreference = 'Continue'
    $ProgressPreference = 'SilentlyContinue'
    $Cfg = $CfgJson | ConvertFrom-Json
    $env:PATH = $Cfg.EnvPath
    try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }   # no console in a job; best effort
    . ([scriptblock]::Create($Cfg.Helpers))
    $script:LogPath = $Cfg.LogPath
    $script:StatusFile = $Cfg.StatusFile
    $t0 = Get-Date
    $base = $Cfg.BaseName
    $titleDir = $Cfg.TitleDir
    $workDir = if ($Cfg.PSObject.Properties['WorkDir'] -and $Cfg.WorkDir) { [string]$Cfg.WorkDir } else { $titleDir }
    # A working file: in the work folder, or in Dest where earlier runs put it; the work folder if neither.
    function Get-WorkFile([string]$suffix) {
        $w = Join-Path $workDir "$base$suffix"
        if ([IO.File]::Exists($w)) { return $w }
        $d = Join-Path $titleDir "$base$suffix"
        if ([IO.File]::Exists($d)) { return $d }
        $w
    }
    $tmp = $Cfg.TempDir
    $wsl = $Cfg.Wsl
    # Runs one of the worker scripts (Encode-Video, Convert-DolbyVision) in this job, with
    # -Plumbing: it logs to the title's log and reports back one line of JSON.
    function Invoke-WorkerScript([string]$Path, [hashtable]$Params) {
        $Params.Plumbing = $true
        $out = @(& $Path @Params)
        $json = @($out | ForEach-Object { [string]$_ } | Where-Object { $_.TrimStart().StartsWith('{') } | Select-Object -Last 1)
        if (-not $json.Count) { throw "$([IO.Path]::GetFileName($Path)) reported nothing back." }
        $json[0] | ConvertFrom-Json
    }
    # Its log and status settings: this job's.
    function Get-WorkerScriptCommon([hashtable]$Status) {
        @{ LogPath = [string]$Cfg.LogPath; LogPrefix = $script:LogPrefix; StatusFile = [string]$Cfg.StatusFile; Status = $Status; TempDir = [string]$tmp }
    }
}

$PrepBody = {
    $status = @{ Step = 'preparing'; Variant = ''; Index = 0; Count = 0 }
    function Step([string]$name) {
        $status.Step = $name; $status.Remove('Pct'); $status.Remove('Detail')
        Set-Status $status
    }
    function Done([string]$st, [string]$reason, $workSrc = $null, $isDv81 = $false, $crop = $null, $localCopy = $null) {
        if ($reason) { Write-Log "PREP: $st - $reason" } else { Write-Log "PREP: $st" }
        [pscustomobject]@{ Status = $st; Reason = $reason; WorkSrc = $workSrc; IsDv81 = [bool]$isDv81; Crop = $crop; LocalCopy = $localCopy
                           Seconds = [int]((Get-Date) - $t0).TotalSeconds }
    }

    # 1080p SDR copy of a title kept as Dolby Vision 7 (the main loop adds these titles). Makes a
    # near-lossless 1080p SDR reference from the profile 7 video (its base layer: cropped, tone-mapped
    # from HDR, scaled to fit 1920x1080), which the ladder then encodes from and scores against.
    function Invoke-DerivedPrep {
        $refPath = Join-Path $workDir "$($Cfg.ParentBase) - 1080p ref.mkv"
        $parentCrop = Join-Path $titleDir "$($Cfg.ParentBase).crop.json"
        $myCrop = Join-Path $titleDir "$base.crop.json"
        $src = @($Cfg.RefSources | Where-Object { $_ -and [IO.File]::Exists($_) } | Select-Object -First 1)
        $crop = $null
        if ([IO.File]::Exists($parentCrop)) { try { $crop = [IO.File]::ReadAllText($parentCrop) | ConvertFrom-Json } catch { } }
        if (-not $crop -and $src.Count) {
            Step 'CropDetect'
            $cdArgs = @{ Source = $src[0]; Plumbing = $true }
            if ($Cfg.PSObject.Properties['CropHw'] -and $Cfg.CropHw) { $cdArgs.HwDecode = $true }
            Write-Log "> CropDetect -Source `"$($src[0])`" -Plumbing$(if ($cdArgs.HwDecode) { ' -HwDecode' })"
            $cdOut = & $Cfg.CropDetect @cdArgs 6>&1 3>&1
            foreach ($o in $cdOut) {
                $txt = if ($o -is [System.Management.Automation.InformationRecord]) { [string]$o.MessageData } else { [string]$o }
                if ($txt -match '^\s*\{.*"Width".*\}\s*$') { $crop = $txt | ConvertFrom-Json; [IO.File]::WriteAllText($parentCrop, $txt.Trim(), $script:Utf8) }
                elseif ($txt.Trim() -and $txt.Trim() -notmatch '^[.x]+$') { Write-LogRaw "    $($txt.TrimEnd())" }
            }
        }
        if (-not $crop) { return (Done 'Failed' 'no crop for the 1080p copy (CropDetect failed, or no profile 7 video left to read).') }
        $crop = Select-CropMode $crop $Cfg.CropMode $parentCrop
        # Fit the cropped picture in 1920x1080, even dimensions.
        $cw = [int]$crop.Width; $ch = [int]$crop.Height
        $scale = [Math]::Min([double]1, [Math]::Min(1920.0 / $cw, 1080.0 / $ch))
        $w = [int](2 * [Math]::Round($cw * $scale / 2)); $h = [int](2 * [Math]::Round($ch * $scale / 2))
        if (-not [IO.File]::Exists($refPath) -and -not $src.Count) { return (Done 'Failed' 'the profile 7 video to make the 1080p copy from is gone (local copy, finished 2160p file and source all missing).') }
        # Made (or reused) by Convert-DolbyVision -SdrReference.
        $peak = 1000
        if ($Cfg.SourcePeak -gt 0) { $peak = [int]$Cfg.SourcePeak }
        $p = Get-WorkerScriptCommon $status
        $p.SdrReference = $true; $p.Source = $(if ($src.Count) { $src[0] } else { '' }); $p.Output = $refPath; $p.Width = $w; $p.Height = $h; $p.SourcePeak = $peak; $p.NVEncC = [string]$Cfg.NVEncC
        $p.Crop = '{0},{1},{2},{3}' -f $crop.Left, $crop.Top, $crop.Right, $crop.Bottom
        $dv = Invoke-WorkerScript $Cfg.ConvertDoVi $p
        if ($dv.Status -ne 'Done') { return (Done 'Failed' $dv.Message) }
        # For the reports: the original picture, its crop, and the final 1080p size.
        $show = [ordered]@{ SourceWidth = $crop.SourceWidth; SourceHeight = $crop.SourceHeight; Width = $w; Height = $h
                            Left = $crop.Left; Top = $crop.Top; Right = $crop.Right; Bottom = $crop.Bottom; Scaled = $true }
        [IO.File]::WriteAllText($myCrop, ($show | ConvertTo-Json -Compress), $script:Utf8)
        # The encodes take the reference as is (already cropped and scaled).
        $none = [pscustomobject]@{ Left = 0; Top = 0; Right = 0; Bottom = 0; Width = $w; Height = $h; SourceWidth = $w; SourceHeight = $h }
        $ready = Done 'Ready' '' $refPath $false $none $null
        $ready | Add-Member -NotePropertyName RefWidth -NotePropertyValue $w
        $ready | Add-Member -NotePropertyName RefHeight -NotePropertyValue $h
        $ready
    }

    function Invoke-Prep {
      try {
        Write-LogRaw ''
        Write-LogRaw ('=' * 100)
        Write-Log "Encode-Batch run $($Cfg.RunId): $($Cfg.SourceFile)"
        Write-Log ("Source: {0} {1}x{2} {3} fps, {4}, HDR={5}, Dolby Vision={6}" -f $Cfg.Info.Codec, $Cfg.Info.Width, $Cfg.Info.Height, $Cfg.Info.Fps, [TimeSpan]::FromSeconds([int]$Cfg.Info.Duration), $Cfg.Info.Hdr, $Cfg.Info.Dv)
        Write-Log "  ($($Cfg.Info.DvDetail))"
        $lead = Get-LeadingFrames $Cfg.SourceFile
        if ($lead.Frames -gt 0) {
            Write-Log ("  Starts mid-sequence: {0} frame(s) ({1} s) before its first keyframe can't be decoded, so the encodes start that much later in the picture. Expected; the audio step puts the picture back in place (video delayed), and VMAF lines up from the first decodable frame." -f $lead.Frames, $lead.Seconds)
        }
        if ($Cfg.Info.Hdr) { Write-Log ("  HDR: {0}  master-display {1}  max-cll {2}  HDR10+ {3}" -f (@($Cfg.Info.ColorArgs) -join ' '), $(if ($Cfg.Info.MasterDisplay) { $Cfg.Info.MasterDisplay } else { 'none' }), $(if ($Cfg.Info.MaxCll) { $Cfg.Info.MaxCll } else { 'none' }), $Cfg.Info.Hdr10Plus) }

        if ($Cfg.PSObject.Properties['Derived'] -and $Cfg.Derived) { return (Invoke-DerivedPrep) }

        $workSrc = $Cfg.SourceFile
        $isDv81 = ($Cfg.Info.Dv -eq 'P8.1')
        $localCopy = $null
        $baked = $false
        $progFps = ''

        # ---------------------------------------------------------------- local copy
        if ($Cfg.LocalCopy -and $Cfg.Info.Dv -ne 'P7') {
            [void][IO.Directory]::CreateDirectory($workDir)
            $lc = Get-WorkFile ' - source.mkv'
            $srcLen = (New-Object IO.FileInfo $Cfg.SourceFile).Length
            if ([IO.File]::Exists($lc) -and (New-Object IO.FileInfo $lc).Length -eq $srcLen) {
                Write-Log "Reusing local copy $lc"
                $workSrc = $lc; $localCopy = $lc
            } else {
                $free = Get-FreeGB $workDir
                $needGB = [Math]::Round($srcLen / 1GB, 1)
                if ($free - $needGB -lt 10) {
                    Write-Log "Not enough space for a local copy ($needGB GB, $free GB free): reading the source from its original location."
                } else {
                    Step 'copying source'
                    Write-Log ("Copying source to {0} ({1} GB, {2} GB free)" -f $lc, $needGB, $free)
                    $c0 = Get-Date
                    Copy-FileWithProgress -Src $Cfg.SourceFile -Dst $lc -StatusBase $status
                    $secs = [Math]::Max([double]1, ((Get-Date) - $c0).TotalSeconds)
                    Write-Log ("Copied in {0} ({1:N0} MB/s)" -f [TimeSpan]::FromSeconds([int]$secs), ($srcLen / 1MB / $secs))
                    $workSrc = $lc; $localCopy = $lc
                }
            }
        }

        # ---------------------------------------------------------------- Dolby Vision profile 7
        # Convert-DolbyVision.ps1: copy to the work folder -> inspect the copy -> decide:
        #   MEL                         -> convert to 8.1 (dovi_convert)
        #   SIMPLE / COMPLEX FEL        -> bake to 8.1 ("<name> - baked.mkv", video only; the copy
        #                                  stays for the audio and subtitles)
        #   NO L1 (or anything else)    -> keep as profile 7 (status 'KeepP7'): the main loop
        #                                  finishes the copy as "<name> - 2160p.mkv" (audio
        #                                  only) and adds a 1080p SDR title for it
        # The decision is saved as "<name>.dovi.json" in Dest. Once any title in a folder is kept as
        # profile 7, the folder's later profile 7 titles follow (a season stays one format); ones
        # already finished as 8.1 are left alone. When the folder's first title was baked (an FEL),
        # the later ones are baked too, without an inspect.
        if ($Cfg.Info.Dv -eq 'P7') {
            $p = Get-WorkerScriptCommon $status
            $p.Source = [string]$Cfg.SourceFile; $p.WorkDir = $workDir; $p.DecisionDir = $titleDir; $p.Basename = $base
            $p.DoviTool = [string]$Cfg.DoviTool; $p.VsPipe = [string]$Cfg.VsPipe; $p.NVEncC = [string]$Cfg.NVEncC; $p.BakeThreads = [int]$Cfg.BakeThreads
            $p.WslDistro = [string]$wsl.Distro; $p.WslMountRoot = [string]$wsl.MountRoot; $p.DoviConvertCmd = [string]$wsl.DoviConvertCmd; $p.RemountCmd = [string]$wsl.RemountCmd
            $dv = Invoke-WorkerScript $Cfg.ConvertDoVi $p
            switch ($dv.Status) {
                'Converted' { $workSrc = $dv.WorkSrc; $isDv81 = $true; $doviNote = [string]$dv.Note; $baked = [bool]$dv.Baked }
                'KeepP7'    { $r0 = Done 'KeepP7' $dv.Message; $r0 | Add-Member -NotePropertyName P7Copy -NotePropertyValue $dv.P7Copy; return $r0 }
                default     { return (Done 'Failed' $dv.Message) }
            }
        }

        # ---------------------------------------------------------------- interlaced / telecined
        # Encoded as stored, an interlaced or telecined picture keeps its two fields woven into
        # each frame and shows combing on every movement (players deinterlace only video marked
        # interlaced, and the encode is marked progressive). So such a title is first made
        # progressive, once ("<name> - progressive.mkv", video only, near-lossless), and the ladder
        # encodes from and is scored against that; the audio and subtitles still come from the source.
        # Pulled-down titles aren't combed, but carry a repeated frame in every 5: same treatment.
        #   Telecine   (film at 23.976 spread over 29.97 interlaced frames, 3:2): inverse telecine
        #              back to the film frames, 23.976 (NVEncC --vpp-afs preset=24fps)
        #   Pulldown   (23.976 progressive frames, every 5th repeated whole to make 29.97: CG and
        #              animation): the repeats dropped, 23.976 (NVEncC --vpp-decimate cycle=5)
        #   Interlaced (every field a moment of its own: video cameras, some TV): deinterlaced to one
        #              frame per field, 59.94 / 50 (NVEncC --vpp-yadif mode=bob)
        # The check (Get-ScanType) is cached as "<name>.scan.json": edit its Type (Progressive,
        # Telecine, Pulldown, Interlaced) or FieldOrder (tff, bff) to override it, and delete the
        # progressive file to have it made again. UHD, HDR, HEVC and AV1 sources are never interlaced.
        if ($Cfg.Info.Dv -ne 'P7' -and -not $Cfg.Info.Hdr -and [int]$Cfg.Info.Height -le 1088 -and @('hevc', 'av1') -notcontains [string]$Cfg.Info.Codec) {
            $scanFile = Join-Path $titleDir "$base.scan.json"
            $scan = $null
            if ([IO.File]::Exists($scanFile)) {
                try { $scan = [IO.File]::ReadAllText($scanFile) | ConvertFrom-Json; Write-Log "Reusing the scan type from $scanFile" } catch { $scan = $null }
            }
            if (-not $scan) {
                Step 'checking for interlacing'
                $scan = Get-ScanType -Path $workSrc -Duration ([double]$Cfg.Info.Duration)
                [IO.File]::WriteAllText($scanFile, ($scan | ConvertTo-Json -Compress), $script:Utf8)
            }
            $scanType = [string]$scan.Type
            $fieldOrder = [string]$scan.FieldOrder
            if (@('Progressive', 'Telecine', 'Pulldown', 'Interlaced') -notcontains $scanType) { return (Done 'Failed' "$scanFile has Type '$scanType'; it must be Progressive, Telecine, Pulldown or Interlaced.") }
            if (@('tff', 'bff') -notcontains $fieldOrder) { return (Done 'Failed' "$scanFile has FieldOrder '$fieldOrder'; it must be tff or bff.") }
            Write-Log ("Scan type: {0}{1} ({2})" -f $scanType, $(if ($scanType -eq 'Telecine' -or $scanType -eq 'Interlaced') { ", $fieldOrder first" } else { '' }), $(if ($scan.PSObject.Properties['Detail']) { $scan.Detail } else { 'set by hand' }))
            if ($scanType -eq 'Progressive' -and $scan.PSObject.Properties['Close'] -and $scan.Close) {
                Write-Log "  WARNING: a close call: some of the samples look telecined, pulled down or interlaced, too few to act on. Step through a pan in the source (mpv: . key): a repeated frame in every 5, or combing, means it isn't progressive; set Type in $scanFile and run it again."
            }
            if ($scanType -ne 'Progressive') {
                [void][IO.Directory]::CreateDirectory($workDir)
                $progFile = Get-WorkFile ' - progressive.mkv'
                if ([IO.File]::Exists($progFile)) {
                    Write-Log "Reusing the progressive copy $progFile"
                } else {
                    $srcGB = [Math]::Round((New-Object IO.FileInfo $workSrc).Length / 1GB, 1)
                    $free = Get-FreeGB $workDir
                    # Near-lossless is bigger than a disc's stream: allow about 3 times the source.
                    if ($free - 3 * $srcGB -lt 10) { return (Done 'Failed' ("not enough space to make the progressive copy (about {0} GB needed, {1} GB free in {2})." -f (3 * $srcGB), $free, $workDir)) }
                    $partial = Join-Path $workDir "$base - progressive.partial.mkv"
                    if ([IO.File]::Exists($partial)) { Remove-Item -LiteralPath $partial -Force }
                    $filter = switch ($scanType) {
                        'Telecine' { @('--interlace', $fieldOrder, '--vpp-afs', 'preset=24fps') }
                        'Pulldown' { @('--vpp-decimate', 'cycle=5') }
                        default    { @('--interlace', $fieldOrder, '--vpp-yadif', 'mode=bob') }
                    }
                    $dec = $(if ($Cfg.PSObject.Properties['Decoder'] -and $Cfg.Decoder) { [string]$Cfg.Decoder } else { 'avsw' })
                    $a = @("--$dec", '--device', '0', '-i', $workSrc) + $filter
                    if ($Cfg.Info.PSObject.Properties['Sar'] -and $Cfg.Info.Sar) { $a += @('--sar', [string]$Cfg.Info.Sar) }
                    $a += @('--video-metadata', 'clear', '--metadata', 'clear', '--chapter-copy', '-c', 'hevc', '--profile', 'main10', '--output-depth', '10',
                            '--cqp', '12', '--preset', 'P7', '--colormatrix', 'auto', '--transfer', 'auto', '--colorprim', 'auto', '--chromaloc', 'auto', '--colorrange', 'auto',
                            '--avsync', 'cfr', '-o', $partial)
                    $what = switch ($scanType) {
                        'Telecine' { 'inverse telecine to the film frames' }
                        'Pulldown' { 'the repeated frames dropped' }
                        default    { 'deinterlaced, one frame per field' }
                    }
                    Step $(switch ($scanType) { 'Telecine' { 'inverse telecine' } 'Pulldown' { 'dropping repeated frames' } default { 'deinterlacing' } })
                    Write-Log ("Making the progressive copy ({0}): {1}" -f $what, $progFile)
                    $p0 = Get-Date
                    $r = Invoke-Logged -Exe ([string]$Cfg.NVEncC) -ArgList $a -TempDir $tmp -StatusBase $status
                    if ($r.ExitCode -ne 0 -or -not [IO.File]::Exists($partial) -or (Get-Item -LiteralPath $partial).Length -eq 0) {
                        return (Done 'Failed' "NVEncC failed making the progressive copy (exit $($r.ExitCode)).")
                    }
                    Move-Item -LiteralPath $partial -Destination $progFile -Force -ErrorAction Stop
                    # Measured again below (an earlier copy's, e.g. before scan.json was edited, no longer applies).
                    foreach ($k in 'Fps', 'StartOffsetFrames') { [void]$scan.PSObject.Properties.Remove($k) }
                    Write-Log ("Progressive copy made in {0}: {1} GB" -f [TimeSpan]::FromSeconds([int]((Get-Date) - $p0).TotalSeconds), [Math]::Round((New-Object IO.FileInfo $progFile).Length / 1GB, 1))
                }
                # Its frame rate, for compare_encode (which takes the rate as given) and the audio
                # step: its frame count over its length, snapped to a standard rate (NVEncC's MKVs
                # label 23.976 as 24). Measured once (it reads the whole file) and saved in scan.json.
                if (-not ($scan.PSObject.Properties['Fps'] -and [string]$scan.Fps -match '^\d+/\d+$')) {
                    Step 'measuring the progressive copy'
                    $pj = $null
                    try { $pj = (& ffprobe -v error -select_streams v:0 -count_packets -show_entries 'stream=nb_read_packets:format=duration' -of json $progFile 2>$null) -join "`n" | ConvertFrom-Json } catch { }
                    $pn = 0.0; $pd = 0.0
                    if ($pj) {
                        [void][double]::TryParse([string]@($pj.streams)[0].nb_read_packets, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$pn)
                        [void][double]::TryParse([string]$pj.format.duration, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$pd)
                    }
                    if ($pn -le 0 -or $pd -le 0) { return (Done 'Failed' "couldn't count the progressive copy's frames ($progFile); delete it to have it made again.") }
                    $rate = $pn / $pd
                    $fps = '{0}/1000' -f [int][Math]::Round($rate * 1000)
                    foreach ($std in '24000/1001', '24/1', '25/1', '30000/1001', '30/1', '50/1', '60000/1001', '60/1') {
                        $sp = $std.Split('/'); if ([Math]::Abs($rate / ([double]$sp[0] / [double]$sp[1]) - 1) -lt 0.002) { $fps = $std; break }
                    }
                    $scan | Add-Member -NotePropertyName Fps -NotePropertyValue $fps -Force
                    # Undecodable leading frames (see "Starts mid-sequence" above) aren't in the
                    # progressive copy either, so compare_encode can't see them: the audio step is
                    # told how many of its frames they make (the finish reads it from scan.json).
                    if ($lead.Frames -gt 0) {
                        $offset = [int][Math]::Round($lead.Seconds * $rate)
                        $scan | Add-Member -NotePropertyName StartOffsetFrames -NotePropertyValue $offset -Force
                        Write-Log "  The source's $($lead.Frames) undecodable leading frame(s) are $offset of the progressive copy's: added to where the encode starts, for the audio."
                    }
                    [IO.File]::WriteAllText($scanFile, ($scan | ConvertTo-Json -Compress), $script:Utf8)
                }
                Write-Log "  Progressive copy: $($scan.Fps) fps"
                # Inverse telecine and dropping the repeats both leave the film's 23.976 frames.
                if (($scanType -eq 'Telecine' -or $scanType -eq 'Pulldown') -and @('24000/1001', '24/1') -notcontains [string]$scan.Fps) {
                    return (Done 'Failed' ("the progressive copy runs at {0} fps, not the film's 23.976: NVEncC didn't remove a frame in 5. Check {1} and the Type in {2}; delete the copy to have it made again." -f $scan.Fps, $progFile, $scanFile))
                }
                $progFps = [string]$scan.Fps
                $workSrc = $progFile
            }
        }

        # ---------------------------------------------------------------- crop
        # Cached per title so a rerun doesn't rescan the whole film. Delete <name>.crop.json to redo.
        $cropFile = Join-Path $titleDir "$base.crop.json"
        $crop = $null
        if ([IO.File]::Exists($cropFile)) {
            try { $crop = [IO.File]::ReadAllText($cropFile) | ConvertFrom-Json; Write-Log "Reusing crop from $cropFile" } catch { $crop = $null }
        }
        if (-not $crop) {
            Step 'CropDetect'
            $cdArgs = @{ Source = $workSrc; Plumbing = $true }
            if ($Cfg.Info.Width -ge 3800) { $cdArgs.HwDecode = $true }
            Write-Log "> CropDetect -Source `"$workSrc`" -Plumbing$(if ($cdArgs.HwDecode) { ' -HwDecode' })"
            $cdOut = & $Cfg.CropDetect @cdArgs 6>&1 3>&1
            foreach ($o in $cdOut) {
                $txt = if ($o -is [System.Management.Automation.InformationRecord]) { [string]$o.MessageData } else { [string]$o }
                if ($txt -match '^\s*\{.*"Width".*\}\s*$') { $crop = $txt | ConvertFrom-Json; [IO.File]::WriteAllText($cropFile, $txt.Trim(), $script:Utf8) }
                elseif ($txt.Trim() -and $txt.Trim() -notmatch '^[.x]+$') { Write-LogRaw "    $($txt.TrimEnd())" }
            }
        }
        if (-not $crop) { return (Done 'Failed' 'CropDetect did not return a crop.') }
        $crop = Select-CropMode $crop $Cfg.CropMode $cropFile
        Write-Log ("Crop: {0}x{1} (L{2} T{3} R{4} B{5}) from {6}x{7}, {8}" -f $crop.Width, $crop.Height, $crop.Left, $crop.Top, $crop.Right, $crop.Bottom, $crop.SourceWidth, $crop.SourceHeight,
            $(if ($crop.PSObject.Properties['Mode'] -and $crop.Mode) { "$($crop.Mode) crop" } else { 'crop from an older CropDetect (delete the crop.json to redo it)' }))
        $ready = Done 'Ready' '' $workSrc $isDv81 $crop $localCopy
        # A progressive copy's frame rate (compare_encode is told it instead of the source's).
        if ($progFps) { $ready | Add-Member -NotePropertyName Fps -NotePropertyValue $progFps }
        if ($Cfg.Info.Dv -eq 'P7' -and $doviNote) { $ready | Add-Member -NotePropertyName DoviNote -NotePropertyValue $doviNote }
        # A baked title is encoded with the baked file's own HDR10 values (MaxCLL from the RPU).
        if ($baked) {
            $ready | Add-Member -NotePropertyName Baked -NotePropertyValue $true
            $ready | Add-Member -NotePropertyName EncodeInfo -NotePropertyValue (Get-SourceInfo $workSrc)
        }
        return $ready
      } catch {
        Write-Log "ERROR: $($_.Exception.Message)"
        Write-LogRaw ($_.ScriptStackTrace)
        return (Done 'Failed' $_.Exception.Message)
      }
    }

    $final = @(Invoke-Prep) | Where-Object { $_ -and $_.PSObject.Properties['WorkSrc'] } | Select-Object -Last 1
    'EB_RESULT:' + ($final | ConvertTo-Json -Depth 6 -Compress)
}

# Shared setup for the encode and VMAF workers of one variant.
$VariantCommon = {
    $v = $Cfg.Variant
    $script:LogPrefix = "[$($v.Name)] "
    $status = @{ Step = 'starting'; Variant = $v.Name; Index = $Cfg.Index; Count = $Cfg.Count }
    function Step([string]$name) {
        $status.Step = $name; $status.Remove('Pct'); $status.Remove('Detail')
        Set-Status $status
    }
    $crop = $Cfg.Crop
    $workSrc = $Cfg.WorkSrc
    $hasCrop = ($crop.Left + $crop.Top + $crop.Right + $crop.Bottom) -gt 0
    $refCrop = '{0}:{1}:{2}:{3}' -f $crop.Width, $crop.Height, $crop.Left, $crop.Top
    $vdir = Join-Path $titleDir $v.Name
    $final = Join-Path $vdir "$base.mkv"
    $vmafFile = Join-Path $vdir "$base.vmaf.txt"
    $row = [pscustomobject][ordered]@{
        Name = $v.Name; Status = 'Failed'; Error = ''; File = $final; EncodeSec = $null
        Mean = $null; P1 = $null; Min = $null; VideoGB = $null; Pct = $null; Mbps = $null
        Model = ''; Warning = $false; Pass = $false; OverCap = $false; Dominated = $false; Suggested = $false; Hint = ''
        StartFrame = $null
    }
}

# Encoder slot: NVEncC only. Returns Status 'Encoded' (or 'Done' with -SkipVmaf) or 'Failed'.
$EncodeBody = {
    function Invoke-Encode {
      try {
        Write-Log "---- $($Cfg.Label): $($v.Name) - encode"
        $p = Get-WorkerScriptCommon $status
        $p.Source = $workSrc; $p.Output = $final; $p.EncoderArgs = @($v.Args); $p.Decoder = [string]$Cfg.Decoder
        $p.Crop = '{0},{1},{2},{3}' -f $crop.Left, $crop.Top, $crop.Right, $crop.Bottom
        $p.SourceInfo = $Cfg.Info; $p.DolbyVision = [bool]$Cfg.IsDv81; $p.NVEncC = [string]$Cfg.NVEncC; $p.VmafFile = $vmafFile
        $e = Invoke-WorkerScript $Cfg.EncodeVideo $p
        $row.EncodeSec = $e.EncodeSec
        if ($e.Status -eq 'Failed') { $row.Error = [string]$e.Error; return }
        $row.Status = $(if ($Cfg.SkipVmaf) { 'Done' } else { 'Encoded' })
      } catch {
        $row.Error = $_.Exception.Message
        Write-Log "ERROR: $($_.Exception.Message)"
        Write-LogRaw ($_.ScriptStackTrace)
      }
    }
    [void](Invoke-Encode)
    'EB_RESULT:' + ($row | ConvertTo-Json -Depth 4 -Compress)
}

# VMAF slot: compare_encode --full in WSL (GPU decode and libvmaf_cuda) on a finished encode.
$VmafBody = {
    function Invoke-Vmaf {
      try {
        Write-Log "---- $($Cfg.Label): $($v.Name) - VMAF"
        if (-not [IO.File]::Exists($final)) { $row.Error = "encode not found: $final"; Write-Log "VMAF FAILED: $($row.Error)"; return }
        $lines = $null
        if ([IO.File]::Exists($vmafFile)) {
            $prev = [IO.File]::ReadAllLines($vmafFile)
            if ((Read-VmafResult $prev).Mean) { $lines = $prev; Write-Log "VMAF result already exists, reusing: $vmafFile" }
        }
        if (-not $lines) {
            Step 'VMAF (compare_encode --full)'
            $srcW = ConvertTo-WslPath $workSrc $wsl.MountRoot
            $encW = ConvertTo-WslPath $final $wsl.MountRoot
            $workW = "/tmp/encode-batch_$([guid]::NewGuid().ToString('N').Substring(0, 8))"
            # The reference's frame rate: the source's, or a progressive copy's (prep measured it).
            $vmafFps = $(if ($Cfg.PSObject.Properties['Fps'] -and $Cfg.Fps) { [string]$Cfg.Fps } else { [string]$Cfg.Info.Fps })
            $body = "cd /tmp && WORK={0} REF_CROP={1} FPS={2} {3} --full {4} {5}; rc=`$?; rm -rf {0}; exit `$rc" -f `
                (ConvertTo-BashQuoted $workW), (ConvertTo-BashQuoted $refCrop), (ConvertTo-BashQuoted $vmafFps),
                $wsl.CompareEncodeCmd, (ConvertTo-BashQuoted $srcW), (ConvertTo-BashQuoted $encW)
            $r = Invoke-Wsl -Wsl $wsl -TempDir $tmp -NeedPaths @($srcW, $encW) -StatusBase $status -Body $body
            $lines = $r.Lines
            [IO.File]::WriteAllLines($vmafFile, $lines, $script:Utf8)
            if ($r.ExitCode -ne 0) { $row.Error = "compare_encode exit $($r.ExitCode)" }
        }
        # A Dolby Vision 7 title is scored against its 8.1 copy: its size is measured against the
        # original's video stream instead (a bake is far bigger, a converted MEL smaller).
        $srcGB = 0.0
        if ($Cfg.SizeRef) {
            $srcGB = Get-SourceVideoGB $Cfg.SizeRef $Cfg.SizeCache $wsl $tmp
            if ($srcGB -le 0) { Write-Log "WARNING: couldn't measure the original's video stream ($($Cfg.SizeRef)); % of source is against the copy VMAF compares with (8.1 or progressive), which can be far off." }
        }
        $vm = Read-VmafResult $lines $srcGB
        if ($srcGB -gt 0 -and $null -ne $vm.RefGB) {
            Write-Log ("% of source: against the original profile 7 video stream, {0:N2} GB (not the {1:N2} GB 8.1 copy VMAF compares against)" -f $srcGB, $vm.RefGB)
        }
        foreach ($k in 'Mean', 'P1', 'Min', 'VideoGB', 'Pct', 'Mbps', 'Model', 'Warning', 'StartFrame') { $row | Add-Member -NotePropertyName $k -NotePropertyValue $vm.$k -Force }
        if ($null -eq $row.Mean) {
            if (-not $row.Error) { $row.Error = 'no VMAF score in output' }
            Write-Log "VMAF FAILED: $($row.Error)"
            return
        }
        $row.Status = 'Done'
        Write-Log ("VMAF mean {0:0.00} p1 {1:0.00} min {2:0.00}, video {3} GB ({4}% of source), {5} Mbps{6}" -f `
            $row.Mean, $row.P1, $row.Min, $row.VideoGB, $row.Pct, $row.Mbps, $(if ($row.Warning) { '  [alignment warning]' }))
      } catch {
        $row.Error = $_.Exception.Message
        Write-Log "ERROR: $($_.Exception.Message)"
        Write-LogRaw ($_.ScriptStackTrace)
      }
    }
    [void](Invoke-Vmaf)
    'EB_RESULT:' + ($row | ConvertTo-Json -Depth 4 -Compress)
}

# Finish a title: audio into the suggested variant, move it up, delete the other variants.
# Progress is kept in <name>.final.json (Cfg.Doc) so an interrupted finish resumes safely.
$FinalizeBody = {
    $script:LogPrefix = '[finish] '
    $status = @{ Step = 'finishing'; Variant = $Cfg.Doc.Variant; Index = 0; Count = 0 }
    $doc = $Cfg.Doc
    $res = [ordered]@{ Status = 'Failed'; Error = ''; Final = $doc.Final; FreedGB = 0; Deleted = 0; Audio = ''; AudioWarnings = @(); Subtitles = ''; SubtitlesReview = $false; KeptForAudio = '' }
    function Save-Doc([string]$state) {
        $doc.State = $state
        [IO.File]::WriteAllText($Cfg.FinalJson, ($doc | ConvertTo-Json -Depth 6), $script:Utf8)
    }
    # Audio and subtitles come from a local copy when there is one (the source's local copy, or a
    # Dolby Vision title's converted 8.1 / untouched 7 copy, which keep every audio and subtitle
    # track); the (often network) source otherwise.
    function Get-ReadSource {
        if ($doc.PSObject.Properties['SelfSource'] -and $doc.SelfSource -and [IO.File]::Exists($doc.Winner)) { return $doc.Winner }
        if ($doc.LocalCopy -and [IO.File]::Exists($doc.LocalCopy)) { return $doc.LocalCopy }
        if ($doc.PSObject.Properties['AudioSource'] -and $doc.AudioSource -and [IO.File]::Exists($doc.AudioSource)) { return $doc.AudioSource }
        return $doc.Source
    }
    function Invoke-Finalize {
      try {
        Write-Log "---- Finishing: $($doc.Variant) -> $($doc.Final)"
        $winner = $doc.Winner
        $winnerDir = [IO.Path]::GetDirectoryName($winner)
        if ($doc.PSObject.Properties['FromSource'] -and $doc.FromSource -and -not [IO.File]::Exists($winner) -and -not [IO.File]::Exists($doc.Final)) {
            [void][IO.Directory]::CreateDirectory($winnerDir)
            $status.Step = 'putting the source in place'; Set-Status $status
            if ($doc.PSObject.Properties['LinkFrom'] -and $doc.LinkFrom -and [IO.File]::Exists($doc.LinkFrom)) {
                # Kept as Dolby Vision 7: a hard link to the untouched local copy (same folder, no copying).
                try {
                    [void](New-Item -ItemType HardLink -Path $winner -Target $doc.LinkFrom -ErrorAction Stop)
                    Write-Log "Kept as Dolby Vision 7: $([IO.Path]::GetFileName($winner)) linked to the local copy $($doc.LinkFrom)"
                } catch {
                    Write-Log "Couldn't link to the local copy ($($_.Exception.Message)); copying it instead"
                    Copy-FileWithProgress -Src $doc.LinkFrom -Dst $winner -StatusBase $status
                }
            } elseif ($doc.SourceVideo -and [IO.File]::Exists($doc.SourceVideo)) {
                Write-Log "No variant passed: using the Dolby Vision 8.1 copy (converted or baked) $($doc.SourceVideo)"
                Copy-FileWithProgress -Src $doc.SourceVideo -Dst $winner -StatusBase $status
            } elseif ($doc.LocalCopy -and [IO.File]::Exists($doc.LocalCopy)) {
                if ($doc.PSObject.Properties['KeepP7'] -and $doc.KeepP7) { Write-Log "Kept as Dolby Vision 7: the untouched local copy becomes $([IO.Path]::GetFileName($doc.Final))" }
                else { Write-Log "No variant passed: using the local copy of the source"; $doc | Add-Member -NotePropertyName SelfSource -NotePropertyValue $true -Force }
                Move-Item -LiteralPath $doc.LocalCopy -Destination $winner -ErrorAction Stop
                $doc.LocalCopy = ''
            } else {
                Write-Log "No variant passed: copying the source from $($doc.Source)"
                Copy-FileWithProgress -Src $doc.Source -Dst $winner -StatusBase $status
                $doc | Add-Member -NotePropertyName SelfSource -NotePropertyValue $true -Force
            }
            Save-Doc 'source in place'
        }
        # Subtitles (Convert-Subtitles). Normally after the audio (they follow its shift); first
        # when the file is its own source (see $selfSource below), while it still has its subtitles.
        function Invoke-SubtitleStep {
            # Subtitles: .srt files next to where the video goes, shifted like the audio (Convert-Subtitles).
            # Every finished file gets its own (a Dolby Vision 7 title and its 1080p copy are each
            # OCR'd from their shared source, each shifted by its own audio shift).
            if (-not $Cfg.NoSubtitles -and -not ($doc.PSObject.Properties['SubsDone'] -and $doc.SubsDone)) {
                $status.Step = 'subtitles (Convert-Subtitles)'; Set-Status $status
                $offset = 0
                # The shift the AUDIO got (subtitles follow the audio). A video delay needs none.
                if ($doc.PSObject.Properties['Audio'] -and $doc.Audio) {
                    if ($doc.Audio.PSObject.Properties['SubtitleShiftMs']) { $offset = [int]$doc.Audio.SubtitleShiftMs }
                    elseif ($doc.Audio.PSObject.Properties['SyncMs'] -and $doc.Audio.SyncMs) { $offset = [int]$doc.Audio.SyncMs }
                }
                $subLog = Join-Path $titleDir "$base.subtitles.log"
                $subSrc = Get-ReadSource
                $subDir = [IO.Path]::GetDirectoryName($doc.Final)
                $subBase = [IO.Path]::GetFileNameWithoutExtension($doc.Final)
                $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Cfg.ConvertSubs, '-Source', $subSrc, '-Dest', $subDir, '-Basename', $subBase,
                       '-OffsetMs', "$offset", '-LogPath', $subLog, '-Plumbing', '-WorkDir', $tmp)
                if ($Cfg.SeConv) { $a += @('-SeConv', $Cfg.SeConv) }
                Write-Log "> Convert-Subtitles -Source `"$subSrc`" -Dest `"$subDir`" -Basename `"$subBase`" -OffsetMs $offset -LogPath `"$subLog`" -Plumbing"
                $sub = $null
                try { $r = Invoke-Logged -Exe $Cfg.Exe -ArgList $a -TempDir $tmp -StatusBase $status -ProgressPattern '^\x00$' -Quiet }
                catch { $r = [pscustomobject]@{ ExitCode = -1; Lines = @("couldn't run Convert-Subtitles: $($_.Exception.Message)") } }
                foreach ($l in $r.Lines) {
                    if ($l.TrimStart().StartsWith('{')) { try { $sub = $l | ConvertFrom-Json } catch { Write-LogRaw "    $l" } }
                    else { Write-LogRaw "    $l" }
                }
                if ($r.ExitCode -ne 0 -or -not $sub -or $sub.Status -eq 'Failed') {
                    # The finish goes on (the video and audio are fine); the title is listed under
                    # "Subtitles to review". The .mks backup (if it got that far) or the source can be
                    # run through Convert-Subtitles by hand.
                    $why = $(if ($sub -and $sub.Message) { $sub.Message } else { "exit $($r.ExitCode)" })
                    if (-not $sub) { $sub = [pscustomobject]@{ Status = 'Failed'; Message = $why; OffsetMs = $offset; Outputs = @(); Tracks = @(); Review = $true; ReviewReason = ''; ReviewDir = ''; Warnings = @(); BackupMks = '' } }
                    $sub.Status = 'Failed'; $sub.Review = $true
                    $sub.ReviewReason = "Convert-Subtitles failed: $why (see $([IO.Path]::GetFileName($subLog)))"
                    Write-Log "SUBTITLES FAILED: $why (see $subLog); finishing without them"
                }
                $doc | Add-Member -NotePropertyName Subtitles -NotePropertyValue $sub -Force
                $outs = @($sub.Outputs | Where-Object { $_ } | ForEach-Object { "$($_.Role) ($(if ($_.Track -ge 0) { "track $($_.Track), " })$($_.Cues) cues)" })
                Write-Log ("Subtitles ({0}): {1}{2}" -f $sub.Status, $(if ($outs) { $outs -join ', ' } else { $sub.Message }),
                    $(if ($offset) { ", shifted $offset ms" }))
                foreach ($st in @($sub.Tracks)) { if ($st -and $st.Role -notin 'main', 'forced', 'commentary') { Write-Log "  track $($st.Id)$(if ($st.Name) { " '$($st.Name)'" }) $($st.Language): $($st.Role) - $($st.Reason)" } }
                foreach ($w in @($sub.Warnings)) { if ($w) { Write-Log "  WARNING: $w" } }
                if ($sub.Review) { Write-Log "  SUBTITLES TO REVIEW: $($sub.ReviewReason)$(if ($sub.ReviewDir) { " (every track: $($sub.ReviewDir))" })" }
                $doc | Add-Member -NotePropertyName SubsDone -NotePropertyValue $true -Force
                Save-Doc 'subtitles added'
            }
            if ($doc.PSObject.Properties['Subtitles'] -and $doc.Subtitles) {
                $res.Subtitles = [string]$doc.Subtitles.Status
                $res.SubtitlesReview = [bool]$doc.Subtitles.Review
            }
        }
        # No variant passed and the source was copied (or moved) here untouched: it is its own
        # audio and subtitle source (read here, not from the network again). Subtitles first, while it
        # still has its subtitle tracks (the audio remux has none); its audio needs no shift.
        $selfSource = [bool]($doc.PSObject.Properties['SelfSource'] -and $doc.SelfSource)
        if ($selfSource) { Invoke-SubtitleStep }
        if (-not $Cfg.NoAudio -and -not $doc.AudioDone) {
            if (-not [IO.File]::Exists($winner)) { $res.Error = "suggested encode not found: $winner"; Write-Log "FINISH FAILED: $($res.Error)"; return }
            $status.Step = 'adding audio (Add-BluRayAudio)'; Set-Status $status
            $audioSrc = Get-ReadSource
            # Where the encode starts in the source, as compare_encode measured it (when the VMAF
            # reference is the audio source: not for a 1080p copy, scored against its reference).
            $startArgs = @()
            if (-not ($doc.PSObject.Properties['FromSource'] -and $doc.FromSource) -and -not $Cfg.IsDerived) {
                $wrow = @($doc.Variants | Where-Object { $_ -and $_.Name -eq $doc.Variant } | Select-Object -First 1)
                if ($wrow.Count -and $wrow[0].PSObject.Properties['StartFrame'] -and $null -ne $wrow[0].StartFrame -and [int]$wrow[0].StartFrame -ge 0) {
                    $sf = [int]$wrow[0].StartFrame
                    # Encoded from a progressive copy (interlaced / telecined source): that measured
                    # where the encode starts in the copy, which itself starts after the source's
                    # undecodable leading frames, if any (prep saved how many of its frames they make).
                    $scanFile = Join-Path $titleDir "$base.scan.json"
                    if ([IO.File]::Exists($scanFile)) {
                        $sj = $null; try { $sj = [IO.File]::ReadAllText($scanFile) | ConvertFrom-Json } catch { }
                        if ($sj -and [string]$sj.Type -ne 'Progressive' -and $sj.PSObject.Properties['StartOffsetFrames']) { $sf += [int]$sj.StartOffsetFrames }
                    }
                    $startArgs = @('-SourceStartFrames', "$sf")
                }
            }
            # -Plumbing: its details go to <name>.audio.log, and it reports back one line of JSON
            # (tracks, what was dropped, sync shift, warnings), kept in final.json.
            $audioLog = Join-Path $titleDir "$base.audio.log"
            # A 1080p copy (of a title kept as Dolby Vision 7) gets the default track only: its
            # 2160p file next to it has the masters and commentary.
            if ($Cfg.IsDerived) { $startArgs += @('-PassthruMasters', 'None', '-PassthruCommentaries', 'None') }
            elseif ($Cfg.PSObject.Properties['SkipCommentaries'] -and $Cfg.SkipCommentaries) { $startArgs += @('-PassthruCommentaries', 'None') }
            if ($Cfg.PSObject.Properties['NewDefaultTrack'] -and $Cfg.NewDefaultTrack) { $startArgs += '-NewDefaultTrack' }
            $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Cfg.AddAudio, '-Source', $audioSrc, '-Dest', $winner, '-Replace',
                   '-LogPath', $audioLog, '-Plumbing') + $startArgs
            Write-Log "> Add-BluRayAudio -Source `"$audioSrc`" -Dest `"$winner`" -Replace -LogPath `"$audioLog`" -Plumbing $($startArgs -join ' ')"
            $r = Invoke-Logged -Exe $Cfg.Exe -ArgList $a -TempDir $tmp -StatusBase $status -ProgressPattern '^\x00$' -Quiet
            $info = $null
            foreach ($l in $r.Lines) {
                if ($l.TrimStart().StartsWith('{')) { try { $info = $l | ConvertFrom-Json } catch { Write-LogRaw "    $l" } }
                else { Write-LogRaw "    $l" }
            }
            if ($info) { $doc | Add-Member -NotePropertyName Audio -NotePropertyValue $info -Force }
            if ($r.ExitCode -ne 0) {
                $why = "exit $($r.ExitCode)"
                if ($info -and $info.Status -eq 'Failed') { $why = $info.Message }
                $res.Error = "Add-BluRayAudio failed: $why (see $audioLog)"
                Write-Log "FINISH FAILED: $($res.Error); nothing moved or deleted"
                if ($info) { Save-Doc $doc.State }
                return
            }
            $n = @(& ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 $winner 2>$null | Where-Object { "$_".Trim() }).Count
            if ($n -lt 1) { $res.Error = 'no audio track in the result'; Write-Log "FINISH FAILED: $($res.Error); nothing moved or deleted"; return }
            if ($info) {
                Write-Log "Audio ($($info.Status)): $($info.Summary)"
                foreach ($d in @($info.Dropped)) { if ($d) { Write-Log "  dropped: audio $($d.SourceTrack) $($d.Name)$(if ($d.Title) { " '$($d.Title)'" }) - $($d.Reason)" } }
                foreach ($w in @($info.Warnings)) { if ($w -and $w -notlike 'SUBTITLES TO FIX:*') { Write-Log "  WARNING: $w" } }
                if ($info.PSObject.Properties['VideoDelayMs'] -and $info.VideoDelayMs) { Write-Log "  the encode's picture was $($info.VideoDelayMs) ms early ($($info.DroppedFrames) undecodable frame(s) at the source's start); video delayed to match, audio and subtitles untouched" }
                elseif ($info.PSObject.Properties['AudioShiftMs'] -and $info.AudioShiftMs) { Write-Log "  audio delayed $($info.AudioShiftMs) ms to match the encode (the subtitles get the same shift)" }
                elseif (-not $info.PSObject.Properties['AudioShiftMs'] -and $info.SyncMs) { Write-Log "  audio shifted $($info.SyncMs) ms to match the encode (the subtitles get the same shift)" }
            } else {
                Write-Log "Audio added: $n track(s) (no details reported; see $audioLog)"
            }
            $doc.AudioDone = $true
            Save-Doc 'audio added'
        }
        if ($doc.PSObject.Properties['Audio'] -and $doc.Audio) {
            $res.Audio = [string]$doc.Audio.Summary
            $res.AudioWarnings = @($doc.Audio.Warnings | Where-Object { $_ })
        }
        if (-not $selfSource) { Invoke-SubtitleStep }
        # Move up to the mirrored folder.
        $status.Step = 'moving into place'; Set-Status $status
        if ([IO.File]::Exists($winner)) {
            if ([IO.File]::Exists($doc.Final)) { $res.Error = "$($doc.Final) already exists; not overwriting it"; Write-Log "FINISH FAILED: $($res.Error)"; return }
            if ([IO.Path]::GetPathRoot($winner) -ne [IO.Path]::GetPathRoot($doc.Final)) {
                Copy-FileWithProgress -Src $winner -Dst $doc.Final -StatusBase $status   # another drive: with progress
                Remove-Item -LiteralPath $winner -Force -ErrorAction Stop
            } else {
                Move-Item -LiteralPath $winner -Destination $doc.Final -ErrorAction Stop
            }
            Write-Log "Moved to $($doc.Final)"
        } elseif (-not [IO.File]::Exists($doc.Final)) {
            $res.Error = "neither $winner nor $($doc.Final) exists"; Write-Log "FINISH FAILED: $($res.Error)"; return
        }
        Save-Doc 'moved'
        if ([IO.Path]::GetFileName($winnerDir) -eq '_2160p' -and [IO.Directory]::Exists($winnerDir) -and -not @([IO.Directory]::GetFileSystemEntries($winnerDir)).Count) {
            Remove-Item -LiteralPath $winnerDir -Force -ErrorAction SilentlyContinue
        }
        # Delete this title's files in every variant folder (the other encodes, VMAF results,
        # leftovers), then any variant folder left empty.
        if (-not $Cfg.KeepVariants) {
            $status.Step = 'deleting the other variants'; Set-Status $status
            $bytes = 0L; $count = 0
            foreach ($d in @($Cfg.VariantDirs)) {
                if (-not [IO.Directory]::Exists($d)) { continue }
                foreach ($f in @([IO.Directory]::GetFiles($d))) {
                    $name = [IO.Path]::GetFileName($f)
                    if (-not $name.StartsWith("$base.", [StringComparison]::OrdinalIgnoreCase)) { continue }
                    $bytes += (New-Object IO.FileInfo $f).Length
                    Remove-Item -LiteralPath $f -Force -ErrorAction Stop
                    $count++
                }
                # (empty variant folders are removed when the whole folder is done: another
                # title in it may be about to encode into this one)
            }
            $res.Deleted = $count
            $res.FreedGB = [Math]::Round($bytes / 1GB, 2)
            Write-Log ("Deleted {0} file(s) from the other variants, {1} GB freed" -f $count, $res.FreedGB)
        }
        Save-Doc 'done'
        # -NoAudio: the local copy the audio would have come from is kept for adding it by hand
        # (nothing to keep when the finished file is itself the untouched source).
        $keepForAudio = ''
        if ($Cfg.NoAudio -and -not ($doc.PSObject.Properties['SelfSource'] -and $doc.SelfSource)) {
            $rs = Get-ReadSource
            if ($rs -and $rs -ne $doc.Source -and [IO.File]::Exists($rs)) {
                $keepForAudio = $rs
                Write-Log "-NoAudio: keeping $rs for adding the audio by hand (Add-BluRayAudio -Source it -Dest the finished file); delete it after"
                $res.KeptForAudio = $rs
            }
        }
        if ($doc.PSObject.Properties['WorkFiles']) {
            foreach ($wf in @($doc.WorkFiles)) {
                if (-not $wf -or -not [IO.File]::Exists($wf)) { continue }
                if ($wf -eq $keepForAudio) { continue }
                # A title kept as profile 7 and its 1080p copy share the local profile 7 copy (both read
                # their audio from it): whichever finishes last deletes it.
                if ($doc.PSObject.Properties['SharedFinalJson'] -and $doc.SharedFinalJson -and $wf -like '* - p7 source.mkv') {
                    $pd = $null; try { $pd = [IO.File]::ReadAllText($doc.SharedFinalJson) | ConvertFrom-Json } catch { }
                    if (-not ($pd -and $pd.State -eq 'done')) { Write-Log "Keeping $wf (shared with $([IO.Path]::GetFileName($doc.SharedFinalJson) -replace '\.final\.json$', ''), not finished yet)"; continue }
                }
                $gb = [Math]::Round((New-Object IO.FileInfo $wf).Length / 1GB, 1)
                Remove-Item -LiteralPath $wf -Force -ErrorAction SilentlyContinue
                if (-not [IO.File]::Exists($wf)) { Write-Log "Deleted $wf, $gb GB"; $res.FreedGB = [Math]::Round($res.FreedGB + $gb, 2) }
            }
        }
        if ($doc.LocalCopy -and [IO.File]::Exists($doc.LocalCopy) -and $doc.LocalCopy -ne $keepForAudio) {
            $gb = [Math]::Round((New-Object IO.FileInfo $doc.LocalCopy).Length / 1GB, 1)
            Remove-Item -LiteralPath $doc.LocalCopy -Force -ErrorAction SilentlyContinue
            if (-not [IO.File]::Exists($doc.LocalCopy)) { Write-Log "Local copy deleted: $($doc.LocalCopy), $gb GB"; $res.FreedGB = [Math]::Round($res.FreedGB + $gb, 2) }
        }
        $res.Status = 'Done'
      } catch {
        $res.Error = $_.Exception.Message
        Write-Log "FINISH FAILED: $($_.Exception.Message)"
        Write-LogRaw ($_.ScriptStackTrace)
      }
    }
    [void](Invoke-Finalize)
    'EB_RESULT:' + ([pscustomobject]$res | ConvertTo-Json -Depth 4 -Compress)
}

$PrepWorker = [scriptblock]::Create($WorkerHeader.ToString() + "`n" + $PrepBody.ToString())
$EncodeWorker = [scriptblock]::Create($WorkerHeader.ToString() + "`n" + $VariantCommon.ToString() + "`n" + $EncodeBody.ToString())
$VmafWorker = [scriptblock]::Create($WorkerHeader.ToString() + "`n" + $VariantCommon.ToString() + "`n" + $VmafBody.ToString())
$FinalizeWorker = [scriptblock]::Create($WorkerHeader.ToString() + "`n" + $FinalizeBody.ToString())

$commonPath = Join-Path $PSScriptRoot 'Encode-Batch.Common.ps1'
if (-not [IO.File]::Exists($commonPath)) { throw "Encode-Batch.Common.ps1 not found next to Encode-Batch.ps1 ($commonPath). It holds the helpers Encode-Batch, Encode-Video and Convert-DolbyVision share; keep the scripts together." }
$Helpers = [scriptblock]::Create([IO.File]::ReadAllText($commonPath) + "`n" + $BatchHelpers.ToString())

# =====================================================================================
# Orchestrator
# =====================================================================================
. $Helpers

# A path as typed or tab-completed -> full path (Shared.ps1).
function Resolve-UserPath([string]$Path) { Resolve-InputPath $Path }
# A program: a path, or a command on PATH -> its full path; '' if not found.
function Resolve-Program([string]$name) {
    if (-not $name) { return '' }
    $f = Resolve-UserPath $name
    if ([IO.File]::Exists($f)) { return $f }
    $c = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    ''
}

$srcPath = Resolve-UserPath $Source
$sep = [IO.Path]::DirectorySeparatorChar
$dstRoot = (Resolve-UserPath $Dest).TrimEnd('\', '/')
$workRoot = if ($WorkDir) { (Resolve-UserPath $WorkDir).TrimEnd('\', '/') } else { $dstRoot }
# No -WorkDir: the sources are already local, so they're read in place instead of copied
# (Dolby Vision 7 still gets its own copy, to convert). -LocalCopy given explicitly wins.
if (-not $PSBoundParameters.ContainsKey('LocalCopy')) { $LocalCopy = [bool]$WorkDir }
if (-not ([IO.File]::Exists($srcPath) -or [IO.Directory]::Exists($srcPath))) { throw "Source not found: $srcPath" }
[void][IO.Directory]::CreateDirectory($dstRoot)

# One run per Dest at a time: two runs would copy, encode and delete the same files.
$lockPath = Join-Path $dstRoot '_encode-batch.lock'
if ([IO.File]::Exists($lockPath)) {
    $other = $null
    try { $other = [IO.File]::ReadAllText($lockPath) | ConvertFrom-Json } catch { }
    $p = if ($other -and $other.Pid) { Get-Process -Id ([int]$other.Pid) -ErrorAction SilentlyContinue } else { $null }
    if ($p -and $p.Id -ne $PID -and $p.ProcessName -match '^(powershell|pwsh)$' -and
        ([Math]::Abs(($p.StartTime - [datetime]$other.Started).TotalSeconds) -lt 5)) {
        throw "Another Encode-Batch is already running on $dstRoot (PID $($other.Pid), started $($other.Started)). Stop it first, or delete $lockPath if that's wrong."
    }
}

$script:LogPath = Join-Path $dstRoot "_encode-batch_$runId.log"
$script:EchoLog = $true
# Under Dest (not %TEMP%, which can be an 8.3 short path WSL can't resolve). Holds the small
# bash scripts handed to WSL, redirected tool output and the per-slot status files.
$tempDir = Join-Path (Join-Path $dstRoot '_encode-batch_tmp') $runId
[void][IO.Directory]::CreateDirectory($tempDir)

# ---------------------------------------------------------------- variants
$invalid = [IO.Path]::GetInvalidFileNameChars()
function ConvertTo-VariantSpec($v) {
    $argList = @()
    $name = ''
    if ($v.ContainsKey('Cqp')) { $argList += @('--cqp', [string]$v.Cqp); $name = "cqp$($v.Cqp)" }
    if ($v.ContainsKey('Aq') -and [int]$v.Aq -gt 0) {
        $argList += @('--aq', '--aq-strength', [string]$v.Aq); $name += " aq$($v.Aq)"
    } elseif (-not ($v.ContainsKey('AqTemporal') -and $v.AqTemporal)) {
        $argList += '--no-aq'
    }
    if ($v.ContainsKey('AqTemporal') -and $v.AqTemporal) { $argList += '--aq-temporal'; $name += ' aqt' }
    if ($v.ContainsKey('Extra') -and $v.Extra) {
        if ($v.Extra -is [string]) { $argList += @($v.Extra -split '\s+' | Where-Object { $_ }) } else { $argList += @($v.Extra) }
        $name += ' extra'
    }
    if ($v.ContainsKey('Name') -and $v.Name) { $name = [string]$v.Name }
    $name = $name.Trim()
    if (-not $v.ContainsKey('Cqp') -and -not ($v.ContainsKey('Extra') -and $v.Extra)) { throw "Variant needs Cqp (or a rate control in Extra): $(($v.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; ')" }
    if (-not $name -or $name.IndexOfAny($invalid) -ge 0) { throw "Variant name '$name' isn't a valid folder name; set Name." }
    @{ Name = $name; Args = $argList; Cqp = $(if ($v.ContainsKey('Cqp')) { [double]$v.Cqp } else { [double]::NaN }) }
}
$fixedMode = $null -ne $Variants -and $Variants.Count -gt 0
$specs = @()
foreach ($v in $(if ($fixedMode) { $Variants } else { $Ladder })) {
    $spec = ConvertTo-VariantSpec $v
    if (@($specs | Where-Object { $_.Name -eq $spec.Name }).Count) { throw "Two variants are both named '$($spec.Name)'; give one a Name." }
    $specs += $spec
}
if (-not $specs.Count) { throw 'No variants: -Ladder is empty.' }
if (-not $fixedMode -and $SkipVmaf) { throw 'The ladder search needs VMAF scores. Use -Variants (fixed mode) with -SkipVmaf.' }
if ($UseSourceVideo -and $fixedMode) { throw '-UseSourceVideo skips encoding; it can''t be used with -Variants.' }

# ---------------------------------------------------------------- preflight
Write-Log "Encode-Batch $runId" 'Cyan'
if ($env:ENCODE_SETTINGS) {
    Write-Log "Settings: $env:ENCODE_SETTINGS$(if (-not $script:SettingsUsed.Count) { ' (nothing in it for Encode-Batch)' })"
    foreach ($setting in $script:SettingsUsed) { Write-Log "  -$($setting.Name) $(@($setting.Value) -join ', ')" }
}
Write-Log "Source: $srcPath"
Write-Log "Dest:   $dstRoot ($(Get-FreeGB $dstRoot) GB free)"
if ($workRoot -ne $dstRoot) {
    [void][IO.Directory]::CreateDirectory($workRoot)
    Write-Log "Work:   $workRoot ($(Get-FreeGB $workRoot) GB free): local copies and Dolby Vision 7 conversions"
}
if ($LocalCopy) { Write-Log "Local copies: on (each source is copied to the work folder during prep)" }
else { Write-Log "Local copies: off (sources are read in place; Dolby Vision 7 titles are still copied to convert)" }
if ($fixedMode) { Write-Log "Mode: fixed variants" } else { Write-Log "Mode: ladder search, target $TargetPct% of the source, cap $MaxPct% (rungs weakest first)" }
$ri = 0
foreach ($s in $specs) { Write-Log ("{0} '{1}': {2}" -f $(if ($fixedMode) { 'Variant' } else { "Rung $ri" }), $s.Name, ($s.Args -join ' ')); $ri++ }
Write-Log "Bar: mean >= $MinMean, p1 >= $MinP1, min >= $MinMin, video <= $MaxPct% of the source's; top bar (under $TargetPct%, good enough): mean >= $TopMean, p1 >= $TopP1, min >= $TopMin$(if ($CloseEnoughPct -gt 0) { "; a passer within $CloseEnoughPct points of $TargetPct% ends the search" })"

Write-Log ("Slots: {0} encode (GPU){1}" -f $Threads, $(if ($SkipVmaf) { ', VMAF off' } else { ", $VmafThreads VMAF (GPU)" }))
if ($DoviThreads -gt 1) {
    if ($MaxDoviTitles -lt $DoviThreads) { $MaxDoviTitles = $DoviThreads }
    Write-Log "Dolby Vision 7: up to $DoviThreads preps (copy / inspect / convert / bake) at once; at most $MaxDoviTitles titles holding work files (-MaxDoviTitles)"
}

foreach ($tool in 'ffprobe', 'ffmpeg') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "$tool not found on PATH (needed for probing and CropDetect)." }
}
if (-not (Get-Command mediainfo -ErrorAction SilentlyContinue)) {
    Write-Log 'mediainfo not on PATH: Dolby Vision detection will rely on ffprobe alone.' 'Yellow'
}
if (-not [IO.File]::Exists($NVEncC)) { throw "NVEncC not found: $NVEncC" }
$CropDetect = Resolve-UserPath $CropDetect
if (-not [IO.File]::Exists($CropDetect)) { throw "CropDetect.ps1 not found: $CropDetect (pass -CropDetect)." }
if (-not (Select-String -LiteralPath $CropDetect -Pattern '\$Plumbing' -Quiet)) { throw "$CropDetect has no -Plumbing switch; use the updated CropDetect.ps1." }
# Catch a damaged copy (e.g. a stray character from copy/paste) now, not once per title.
$parseErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($CropDetect, [ref]$null, [ref]$parseErrors)
if ($parseErrors) {
    $pe = $parseErrors[0]
    throw ("{0} has a syntax error at line {1}, char {2}: {3}`n    {4}" -f $CropDetect, $pe.Extent.StartLineNumber, $pe.Extent.StartColumnNumber, $pe.Message, $pe.Extent.StartScriptPosition.Line.Trim())
}
# The worker scripts (and the helpers they share), checked the same way.
$EncodeVideo = Resolve-UserPath $EncodeVideo
$ConvertDolbyVision = Resolve-UserPath $ConvertDolbyVision
foreach ($ws in @(@($EncodeVideo, '-EncodeVideo'), @($ConvertDolbyVision, '-ConvertDolbyVision'), @($commonPath, ''))) {
    if (-not [IO.File]::Exists($ws[0])) { throw "$([IO.Path]::GetFileName($ws[0])) not found: $($ws[0])$(if ($ws[1]) { " (pass $($ws[1]))" })." }
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($ws[0], [ref]$null, [ref]$parseErrors)
    if ($parseErrors) {
        $pe = $parseErrors[0]
        throw ("{0} has a syntax error at line {1}, char {2}: {3}`n    {4}" -f $ws[0], $pe.Extent.StartLineNumber, $pe.Extent.StartColumnNumber, $pe.Message, $pe.Extent.StartScriptPosition.Line.Trim())
    }
}


$finishing = -not $fixedMode -and -not ($NoAudio -and $KeepVariants)
if (-not $fixedMode -and -not $NoAudio) {
    $AddBluRayAudio = Resolve-UserPath $AddBluRayAudio
    if (-not [IO.File]::Exists($AddBluRayAudio)) { throw "Add-BluRayAudio.ps1 not found: $AddBluRayAudio (pass -AddBluRayAudio, or -NoAudio)." }
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($AddBluRayAudio, [ref]$null, [ref]$parseErrors)
    if ($parseErrors) { throw ("{0} has a syntax error at line {1}: {2}" -f $AddBluRayAudio, $parseErrors[0].Extent.StartLineNumber, $parseErrors[0].Message) }
    if (-not (Get-Command mkvmerge -ErrorAction SilentlyContinue)) { throw 'mkvmerge not on PATH (Add-BluRayAudio needs it): add "C:\Program Files\MKVToolNix" to PATH, or use -NoAudio.' }
}
if (-not $finishing) { $NoSubtitles = [switch]$true }
if ($finishing -and -not $NoSubtitles) {
    $ConvertSubtitles = Resolve-UserPath $ConvertSubtitles
    if (-not [IO.File]::Exists($ConvertSubtitles)) { throw "Convert-Subtitles.ps1 not found: $ConvertSubtitles (pass -ConvertSubtitles, or -NoSubtitles)." }
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($ConvertSubtitles, [ref]$null, [ref]$parseErrors)
    if ($parseErrors) { throw ("{0} has a syntax error at line {1}: {2}" -f $ConvertSubtitles, $parseErrors[0].Extent.StartLineNumber, $parseErrors[0].Message) }
    $seconvExe = Resolve-Program $(if ($SeConv) { $SeConv } else { 'seconv' })
    if (-not $seconvExe) { throw "seconv not found: '$(if ($SeConv) { $SeConv } else { 'seconv' })' (Subtitle Edit's command line; pass -SeConv or set SeConv in the settings file, or use -NoSubtitles)." }
    $SeConv = $seconvExe
    $subRules = Join-Path ([IO.Path]::GetDirectoryName($ConvertSubtitles)) 'SE_Replace_Rules.template'
    if (-not [IO.File]::Exists($subRules)) { Write-Log "Subtitles: no multiple replace rules ($subRules not found; it belongs next to Convert-Subtitles.ps1); converting without them" 'Yellow' }
    $mkvx = Get-Command mkvextract -ErrorAction SilentlyContinue
    if (-not $mkvx -and -not [IO.File]::Exists((Join-Path "$env:ProgramFiles" 'MKVToolNix\mkvextract.exe'))) { throw 'mkvextract not found (Convert-Subtitles needs MKVToolNix): add "C:\Program Files\MKVToolNix" to PATH, or use -NoSubtitles.' }
    if (-not (Get-Command mkvmerge -ErrorAction SilentlyContinue) -and -not [IO.File]::Exists((Join-Path "$env:ProgramFiles" 'MKVToolNix\mkvmerge.exe'))) { throw 'mkvmerge not found (Convert-Subtitles needs MKVToolNix): add "C:\Program Files\MKVToolNix" to PATH, or use -NoSubtitles.' }
    if (-not (Get-Command paddleocr -ErrorAction SilentlyContinue)) { Write-Log 'paddleocr is not on PATH: seconv''s OCR of Blu-ray subtitles will probably fail (the titles are then listed under SUBTITLES TO REVIEW; or use -NoSubtitles)' 'Yellow' }
}
Write-Log "Crop: $CropMode ($(switch ($CropMode) { 'Strict' { 'solid black bars only' } 'Suggested' { 'black bars, plus soft edges beside them' } 'Full' { 'black bars and all soft edges' } }); a hand-edited <name>.crop.json is used as is)"
if (-not $fixedMode) {
    Write-Log ("Finishing: {0}" -f $(if (-not $finishing) { 'off (-NoAudio -KeepVariants)' } else {
        (@($(if (-not $NoAudio) { "audio with $AddBluRayAudio$(if ($SkipCommentaries) { ' (no commentary tracks: -SkipCommentaries)' })" }), $(if (-not $NoSubtitles) { "subtitles with $ConvertSubtitles" }),
           'move the pick up to the mirrored folder', $(if (-not $KeepVariants) { 'delete the other variants' })) | Where-Object { $_ }) -join ', ' }))
}

$wsl = @{ Distro = $WslDistro; MountRoot = $WslMountRoot; CompareEncodeCmd = $CompareEncodeCmd; DoviConvertCmd = $DoviConvertCmd; RemountCmd = $RemountCmd }
$doviAvailable = $false
$checkBody = @(
    "for c in $(ConvertTo-BashQuoted ($CompareEncodeCmd -split ' ')[0]) $(ConvertTo-BashQuoted ($DoviConvertCmd -split ' ')[0])$(if ($RemountCmd) { ' ' + (ConvertTo-BashQuoted ($RemountCmd -split ' ')[0]) }); do"
    '  if p=$(command -v "$c"); then echo "FOUND $c $p"; else echo "MISSING $c"; fi'
    'done'
) -join "`n"
$chk = Invoke-Wsl -Wsl $wsl -TempDir $tempDir -Body $checkBody -Quiet
foreach ($l in $chk.Lines) { Write-Log "WSL: $l" }
$found = @($chk.Lines | Where-Object { $_ -match '^FOUND ' } | ForEach-Object { ($_ -split ' ')[1] })
if (-not $SkipVmaf -and $found -notcontains ($CompareEncodeCmd -split ' ')[0]) {
    throw "compare_encode isn't reachable from a WSL login shell ('$CompareEncodeCmd'). If it's an alias, pass the script's full path with -CompareEncodeCmd, or use -SkipVmaf."
}
$doviAvailable = $found -contains ($DoviConvertCmd -split ' ')[0]

# Network drives' mounts in WSL drop from time to time. Check now (mounting them again if
# needed), while you're still at the keyboard, rather than finding out from a log in the morning.
function Test-WslSees([string[]]$Paths) {
    $body = (@($Paths | ForEach-Object { 'if [ -e {0} ]; then echo "OK {1}"; else echo "MISSING {1}"; fi' -f (ConvertTo-BashQuoted (ConvertTo-WslPath $_ $WslMountRoot)), $_ })) -join "`n"
    @((Invoke-Wsl -Wsl $wsl -TempDir $tempDir -Body $body -Quiet).Lines | Where-Object { $_ -like 'MISSING *' } | ForEach-Object { $_.Substring(8) })
}
$mustSee = @($srcPath, $dstRoot)
$missing = Test-WslSees $mustSee
if ($missing.Count) {
    Write-Log "WSL can't see $($missing -join ', '); mounting $(if ($RemountCmd) { "with $RemountCmd" } else { 'the drive(s) again' })"
    foreach ($l in (Mount-WslDrives -Paths @($missing | ForEach-Object { ConvertTo-WslPath $_ $WslMountRoot }) -Wsl $wsl -TempDir $tempDir -Quiet)) { Write-Log "  $l" }
    $missing = Test-WslSees $mustSee
}
$deadline = (Get-Date).AddSeconds(90)
while ($missing.Count -and (Get-Date) -lt $deadline) {
    $bar = '!' * 78
    Write-Host ''
    Write-Host $bar -ForegroundColor Red
    Write-Host '  WSL CAN''T SEE THESE PATHS (and mounting them again didn''t help):' -ForegroundColor Red
    foreach ($m in $missing) { Write-Host "    $m" -ForegroundColor Yellow }
    Write-Host '  VMAF scoring and Dolby Vision conversion run inside WSL and will fail.' -ForegroundColor Red
    Write-Host '  Fix it in WSL now (e.g. sudo mount -t drvfs X: /mnt/x), then press Enter to check again.' -ForegroundColor Red
    Write-Host '  Ctrl+C cancels. Continuing anyway in 90 s.' -ForegroundColor Red
    Write-Host $bar -ForegroundColor Red
    $pressed = $false
    while (-not $pressed -and (Get-Date) -lt $deadline) {
        try { if ([Console]::KeyAvailable) { $k = [Console]::ReadKey($true); if ($k.Key -eq 'Enter') { $pressed = $true } } } catch { }
        Start-Sleep -Milliseconds 200
    }
    $missing = Test-WslSees $mustSee
    if (-not $missing.Count) { Write-Log 'WSL can see Source and Dest now.' 'Green' }
}
if ($missing.Count) { Write-Log "WARNING: WSL still can't see: $($missing -join ', '). Continuing; each WSL step will try mounting again once." 'Red' }
else { Write-Log 'WSL can see Source and Dest.' }
# Dolby Vision 7 needs dovi_convert (WSL; inspect, and converting an MEL), and for baking an FEL
# dovi_tool, mkvmerge and vspipe with the ffms2 and felbaker plugins (checked here with a
# one-frame script, so a missing plugin shows now rather than after a title's copy and inspect).
$doviMissing = @()
if (-not $doviAvailable) { $doviMissing += 'dovi_convert (WSL)' }
$dt = Resolve-Program $DoviTool
if ($dt) { $DoviTool = $dt } else { $doviMissing += "dovi_tool ('$DoviTool'; pass -DoviTool or set DoviTool in the settings file)" }
if (-not (Get-Command mkvmerge -ErrorAction SilentlyContinue) -and -not [IO.File]::Exists((Join-Path "$env:ProgramFiles" 'MKVToolNix\mkvmerge.exe'))) { $doviMissing += 'mkvmerge (MKVToolNix)' }
$vp = Resolve-Program $VsPipe
if (-not $vp) { $doviMissing += "vspipe ('$VsPipe'; pass -VsPipe or set VsPipe in the settings file)" }
else {
    $VsPipe = $vp
    $chkVpy = Join-Path $tempDir 'plugin-check.vpy'
    [IO.File]::WriteAllText($chkVpy, (@(
        'import vapoursynth as vs'
        'core = vs.core'
        "missing = [n for n in ('ffms2', 'fel') if not hasattr(core, n)]"
        "if missing: raise vs.Error('plugin(s) not loaded: ' + ', '.join(missing))"
        'core.std.BlankClip(length=1).set_output()'
    ) -join "`n") + "`n", $script:Utf8)
    $vsCall = $(if ((Test-IsWindows) -and $VsPipe -match '\.(bat|cmd)$') { 'call ' } else { '' }) + (Format-ShellArg $VsPipe)
    $vr = Invoke-ShellLines -Lines @("$vsCall --info $(Format-ShellArg $chkVpy)") -WorkingDir ([IO.Path]::GetDirectoryName($VsPipe)) -TempDir $tempDir -Quiet
    Remove-Item -LiteralPath $chkVpy -Force -ErrorAction SilentlyContinue
    if ($vr.ExitCode -ne 0) {
        foreach ($l in $vr.Lines) { Write-Log "vspipe: $l" }
        $doviMissing += 'VapourSynth with the ffms2 and felbaker plugins (vspipe --info failed, see above; autoloaded plugins go in VapourSynth''s plugins folder)'
    }
}
$doviMissing = $doviMissing -join ', '
if ($doviMissing) { Write-Log "Dolby Vision 7 titles will be skipped: missing $doviMissing." 'Yellow' }
else { Write-Log "Dolby Vision 7: dovi_convert (WSL), dovi_tool $DoviTool, vspipe $VsPipe (ffms2, felbaker)" }
if ($RemountCmd -and $found -notcontains ($RemountCmd -split ' ')[0]) { Write-Log "-RemountCmd '$RemountCmd' isn't reachable from WSL; dropped mounts can't be repaired automatically." 'Yellow' }

# ---------------------------------------------------------------- find sources
if ([IO.File]::Exists($srcPath)) {
    $srcRoot = [IO.Path]::GetDirectoryName($srcPath)
    $files = @(Get-Item -LiteralPath $srcPath)
} else {
    $srcRoot = $srcPath.TrimEnd('\', '/')
    $files = @(Get-ChildItem -LiteralPath $srcRoot -Recurse -File -Filter '*.mkv' | Where-Object {
        $_.Extension -eq '.mkv' -and
        -not $_.FullName.StartsWith($dstRoot + $sep, [StringComparison]::OrdinalIgnoreCase) -and
        -not $_.FullName.StartsWith($workRoot + $sep, [StringComparison]::OrdinalIgnoreCase) -and
        $_.Name -notmatch ' - p7 source\.mkv$| - p8\.1\.mkv$| - baked\.mkv$| - source\.mkv$| - progressive\.mkv$|\.partial\.mkv$'
    } | Sort-Object FullName)
}
Write-Log "Found $($files.Count) .mkv file(s)." 'Cyan'
# Folders you've signed off (DONE) or put aside (SKIP): a marker file in a source folder skips
# every MKV in that folder and in all its sub-folders. Markers above -Source don't count.
$markers = @($CompleteMarker | Where-Object { $_ })
if ($markers.Count -and -not $ReportsOnly) {
    $markedBy = @{}   # folder -> the marker file that covers it ('' = none)
    $findMarker = {
        param([string]$Dir)
        if ($markedBy.ContainsKey($Dir)) { return $markedBy[$Dir] }
        $hit = ''
        foreach ($m in $markers) { $p = Join-Path $Dir $m; if ([IO.File]::Exists($p)) { $hit = $p; break } }
        if (-not $hit) {
            $up = [IO.Path]::GetDirectoryName($Dir)
            if ($up -and $Dir.TrimEnd('\', '/').Length -gt $srcRoot.TrimEnd('\', '/').Length -and $up.StartsWith($srcRoot.TrimEnd('\', '/'), [StringComparison]::OrdinalIgnoreCase)) { $hit = & $findMarker $up }
        }
        $markedBy[$Dir] = $hit
        $hit
    }
    $keep = New-Object System.Collections.Generic.List[object]
    $skippedBy = [ordered]@{}
    foreach ($f in $files) {
        $hit = & $findMarker $f.DirectoryName
        if ($hit) { if (-not $skippedBy.Contains($hit)) { $skippedBy[$hit] = 0 }; $skippedBy[$hit]++ }
        else { $keep.Add($f) }
    }
    foreach ($hit in $skippedBy.Keys) {
        $d = [IO.Path]::GetDirectoryName($hit)
        $relDir = $d.Substring([Math]::Min($srcRoot.Length, $d.Length)).TrimStart('\', '/')
        Write-Log ("{0,-5} {1}: {2} found, {3} .mkv file(s) skipped (sub-folders included)" -f [IO.Path]::GetFileName($hit).ToUpper(), $(if ($relDir) { $relDir } else { '.' }), $hit, $skippedBy[$hit]) 'DarkGray'
    }
    if ($keep.Count -ne $files.Count) {
        $files = @($keep.ToArray())
        Write-Log "$($files.Count) .mkv file(s) left to look at." 'Cyan'
    }
}
if (-not $files.Count) {
    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    $tmpParent = Split-Path -Parent $tempDir
    if ([IO.Directory]::Exists($tmpParent) -and -not @([IO.Directory]::GetFileSystemEntries($tmpParent)).Count) { Remove-Item -LiteralPath $tmpParent -Force -ErrorAction SilentlyContinue }
    return
}

$titleList = New-Object System.Collections.Generic.List[object]
foreach ($f in $files) {
    $rel = $f.DirectoryName.Substring([Math]::Min($srcRoot.Length, $f.DirectoryName.Length)).TrimStart('\', '/')
    $titleDir = if ($rel) { Join-Path $dstRoot $rel } else { $dstRoot }
    $base = [IO.Path]::GetFileNameWithoutExtension($f.Name)
    $titleList.Add([pscustomobject]@{
        File = $f.FullName; Rel = $(if ($rel) { Join-Path $rel $f.Name } else { $f.Name })
        TitleDir = $titleDir; Base = $base; LogPath = (Join-Path $titleDir "$base.encode.log")
        WorkDir = $(if ($rel) { Join-Path $workRoot $rel } else { $workRoot })
        Folder = $f.DirectoryName   # titles in the same source folder share ladder starting points
        Order = $titleList.Count
        State = 'queued'          # queued -> prepping -> ready -> done | skipped | failed
        Info = $null; Prep = $null; Tasks = @(); Start = $null; Reason = ''; StartRungs = $null; WaitingOn = ''; Seeded = $false; Skipped = @{}; SkipLogged = @()
        Finalize = ''; FinalDoc = $null; FinalJson = (Join-Path $titleDir "$base.final.json"); Resolved = ''
        IsDerived = $false; ParentBase = ''; HoldFor = $null; RefSources = @(); SourcePeak = 0
    })
}

# ---------------------------------------------------------------- run
$results = New-Object System.Collections.Generic.List[object]
$skipped = New-Object System.Collections.Generic.List[object]
$finished = New-Object System.Collections.Generic.List[object]
$doviNotes = New-Object System.Collections.Generic.List[object]
$running = @{}                       # job id -> info
$slots = New-Object object[] $Threads
$vmafSlots = New-Object object[] $VmafThreads
$stopDispatch = $false
$script:spaceWaitLogged = ''
$prepStatusFile = Join-Path $tempDir 'prep.json'
$folderSeed = @{}                    # source folder -> rung index the last finished title there picked
$folderRef = @{}                     # source folder -> @{ Name; Pick; Rows } (see Set-FolderMemory)
$specNames = @($specs | ForEach-Object { $_.Name })
$specCqps = [double[]]@($specs | ForEach-Object { if ($_.ContainsKey('Cqp')) { [double]$_.Cqp } else { [double]::NaN } })

# A title kept as Dolby Vision 7 gets a 1080p SDR copy: its own title "<name> - 1080p", right after
# it in the list, made from the profile 7 video (the local copy, else the finished 2160p file, else
# the source) and searched/finished like any other. Its parent's finish (which moves the local
# copy away) waits until the 1080p reference exists (HoldFor).
function Add-DerivedTitle($t) {
    $dBase = "$($t.Base) - 1080p"
    $have = @($titleList | Where-Object { $_.IsDerived -and $_.Base -eq $dBase -and $_.TitleDir -eq $t.TitleDir })
    if ($have.Count) { $t.HoldFor = $have[0]; return $have[0] }
    $peak = 0
    if ($t.Info -and $t.Info.MaxCll) { [void][int]::TryParse(([string]$t.Info.MaxCll -split ',')[0], [ref]$peak) }
    $d = [pscustomobject]@{
        File = $t.File; Rel = ($t.Rel -replace '\.mkv$', ' - 1080p.mkv'); TitleDir = $t.TitleDir; Base = $dBase
        LogPath = (Join-Path $t.TitleDir "$dBase.encode.log"); WorkDir = $t.WorkDir
        Folder = "$($t.Folder)|1080p"   # 1080p copies share ladder starting points only with each other
        Order = $t.Order + 0.5; State = 'queued'
        Info = $null; Prep = $null; Tasks = @(); Start = $null; Reason = ''; StartRungs = $null; WaitingOn = ''; Seeded = $false; Skipped = @{}; SkipLogged = @()
        Finalize = ''; FinalDoc = $null; FinalJson = (Join-Path $t.TitleDir "$dBase.final.json"); Resolved = ''
        IsDerived = $true; ParentBase = $t.Base; HoldFor = $null; CropHw = $false
        RefSources = @((Get-WorkFile $t ' - p7 source.mkv'), (Join-Path $t.TitleDir "$($t.Base) - 2160p.mkv"), $t.File)
        SourcePeak = $peak
    }
    $titleList.Insert($titleList.IndexOf($t) + 1, $d)
    $t.HoldFor = $d
    $d
}

$maxActive = $Threads + 2            # searches from scratch prepped or in progress at once (fixed mode: titles)

function New-Row($spec, [string]$file) {
    [pscustomobject][ordered]@{
        Name = $spec.Name; Status = 'Failed'; Error = ''; File = $file; EncodeSec = $null
        Mean = $null; P1 = $null; Min = $null; VideoGB = $null; Pct = $null; Mbps = $null
        Model = ''; Warning = $false; Pass = $false; OverCap = $false; Dominated = $false; Suggested = $false; Hint = ''
        StartFrame = $null
    }
}

# Whether a title is encoded from a progressive copy (an interlaced or telecined source; prep's
# "<name>.scan.json" says so).
function Test-ProgressiveCopy($t) {
    if ($t.IsDerived) { return $false }
    $sf = Join-Path $t.TitleDir "$($t.Base).scan.json"
    if (-not [IO.File]::Exists($sf)) { return $false }
    try { return (@('Telecine', 'Pulldown', 'Interlaced') -contains [string]([IO.File]::ReadAllText($sf) | ConvertFrom-Json).Type) } catch { return $false }
}

# The original's video stream size (GB of 10^9 bytes, see Get-SourceVideoGB), to measure the
# encodes against when VMAF's reference isn't the original: a Dolby Vision 7 title's 8.1 copy, or
# an interlaced / telecined title's progressive copy (near-lossless, far bigger). 0 for every
# other title, measured against compare_encode's original. Cached in "<name>.source-size.json".
function Get-TitleSourceGB($t) {
    if ($t.IsDerived) { return 0.0 }
    if (-not $t.Info) { try { $t.Info = Get-SourceInfo $t.File } catch { return 0.0 } }
    if ($t.Info.Dv -ne 'P7' -and -not (Test-ProgressiveCopy $t)) { return 0.0 }
    Get-SourceVideoGB $t.File (Join-Path $t.TitleDir "$($t.Base).source-size.json") $wsl $tempDir
}

# A variant is finished when its encode exists and (unless -SkipVmaf) its .vmaf.txt has a score.
# Returns the row for a finished variant, or $null.
function Get-FinishedRow($t, $spec) {
    $vdir = Join-Path $t.TitleDir $spec.Name
    $file = Join-Path $vdir "$($t.Base).mkv"
    if (-not [IO.File]::Exists($file)) { return $null }
    $row = New-Row $spec $file
    if ($SkipVmaf) { $row.Status = 'Done'; return $row }
    $vf = Join-Path $vdir "$($t.Base).vmaf.txt"
    if (-not [IO.File]::Exists($vf)) { return $null }
    $vm = Read-VmafResult ([IO.File]::ReadAllLines($vf)) (Get-TitleSourceGB $t)
    if ($null -eq $vm.Mean) { return $null }
    foreach ($k in 'Mean', 'P1', 'Min', 'VideoGB', 'Pct', 'Mbps', 'Model', 'Warning', 'StartFrame') { $row | Add-Member -NotePropertyName $k -NotePropertyValue $vm.$k -Force }
    $row.Status = 'Done'
    $row
}

# ---- subtitle bundles: subtitles.zip once every title of the folder is done
$zipDirs = @{}                       # Dest folders with subtitle backups waiting to be bundled
$reportedEarly = @{}                 # Dest folders whose report was written (and logs bundled) as soon as they finished

function Get-LooseSubtitles([string]$Dir) {
    if (-not [IO.Directory]::Exists($Dir)) { return @() }
    @([IO.Directory]::GetFiles($Dir, '*.mks') | Where-Object { [IO.Path]::GetExtension($_) -eq '.mks' })
}

function Test-FolderDone([string]$Dir) {
    foreach ($o in $titleList) {
        if ($o.TitleDir -ne $Dir) { continue }
        if ($o.State -eq 'queued' -or $o.State -eq 'prepping' -or $o.State -eq 'ready') { return $false }
        if ($o.Finalize -eq 'pending' -or $o.Finalize -eq 'running') { return $false }
    }
    $true
}

# Adds the folder's loose .mks files to subtitles.zip (stored, no compression),
# keeping what's already in it, then deletes the loose files once the zip is verified.
function Compress-FolderSubtitles([string]$Dir) {
    $loose = @(Get-LooseSubtitles $Dir)
    if (-not $loose.Count) { return }
    $zip = Join-Path $Dir 'subtitles.zip'
    $part = "$zip.partial"
    try {
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        $stored = [IO.Compression.CompressionLevel]::NoCompression
        $new = @{}; foreach ($f in $loose) { $new[[IO.Path]::GetFileName($f)] = $true }
        Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
        $outFs = New-Object IO.FileStream($part, [IO.FileMode]::CreateNew)
        $out = New-Object IO.Compression.ZipArchive($outFs, [IO.Compression.ZipArchiveMode]::Create)
        try {
            if ([IO.File]::Exists($zip)) {   # carry over what's already bundled (streamed, not in memory)
                $in = [IO.Compression.ZipFile]::OpenRead($zip)
                try {
                    foreach ($e in $in.Entries) {
                        if ($new.ContainsKey($e.FullName)) { continue }
                        $ne = $out.CreateEntry($e.FullName, $stored); $ne.LastWriteTime = $e.LastWriteTime
                        $src = $e.Open(); $dst = $ne.Open()
                        try { $src.CopyTo($dst) } finally { $dst.Dispose(); $src.Dispose() }
                    }
                } finally { $in.Dispose() }
            }
            foreach ($f in $loose) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($out, $f, [IO.Path]::GetFileName($f), $stored) }
        } finally { $out.Dispose(); $outFs.Dispose() }
        $chk = [IO.Compression.ZipFile]::OpenRead($part)
        try {
            foreach ($f in $loose) {
                $e = $chk.GetEntry([IO.Path]::GetFileName($f))
                if (-not $e -or $e.Length -ne (New-Object IO.FileInfo $f).Length) { throw "verification failed for $([IO.Path]::GetFileName($f))" }
            }
            $total = $chk.Entries.Count
        } finally { $chk.Dispose() }
        Move-Item -LiteralPath $part -Destination $zip -Force -ErrorAction Stop
        foreach ($f in $loose) { Remove-Item -LiteralPath $f -Force -ErrorAction Stop }
        Write-Log ("ZIP   {0}: {1} subtitle backup(s) added to {2} ({3} in total)" -f $Dir, $loose.Count, (Split-Path -Leaf $zip), $total) 'Cyan'
    } catch {
        Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
        Write-Log "Couldn't bundle the subtitle backups in ${Dir}: $($_.Exception.Message) (loose .mks files kept)" 'Yellow'
    }
}

# ---- "encode logs.zip": a finished folder's logs, json, csv and md files, bundled
$logsZipName = 'encode logs.zip'
$logsZipCache = @{}                  # folder -> @{ entry name -> text } read from its logs zip

# A title file's text: from disk, or else from its folder's "encode logs.zip". $null if neither.
function Read-TitleText([string]$Path) {
    if ([IO.File]::Exists($Path)) { try { return [IO.File]::ReadAllText($Path) } catch { return $null } }
    $dir = [IO.Path]::GetDirectoryName($Path)
    if (-not $logsZipCache.ContainsKey($dir)) {
        $h = @{}
        $zip = Join-Path $dir $logsZipName
        if ([IO.File]::Exists($zip)) {
            try {
                Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
                $in = [IO.Compression.ZipFile]::OpenRead($zip)
                try {
                    foreach ($e in $in.Entries) {
                        if ($e.FullName -notlike '*.json') { continue }
                        $sr = New-Object IO.StreamReader($e.Open(), [Text.Encoding]::UTF8)
                        try { $h[$e.FullName] = $sr.ReadToEnd() } finally { $sr.Dispose() }
                    }
                } finally { $in.Dispose() }
            } catch { }
        }
        $logsZipCache[$dir] = $h
    }
    $name = [IO.Path]::GetFileName($Path)
    if ($logsZipCache[$dir].ContainsKey($name)) { return $logsZipCache[$dir][$name] }
    $null
}

# Once every title in a folder is finished: its .log, .json, .csv and .md files (this script's:
# "_encode-batch*" and "<title>.*") go into "encode logs.zip" (added to it if it exists), and
# are deleted once the zip is verified, except _encode-batch_all.md (in the zip too; delete it
# yourself after looking it over). Returns nothing; problems are logged and the files kept.
function Compress-FolderLogs([string]$Dir, $Titles, [string[]]$Except = @()) {
    $bases = @($Titles | ForEach-Object { "$($_.Base)." })
    $files = @([IO.Directory]::GetFiles($Dir) | Where-Object {
        $n = [IO.Path]::GetFileName($_)
        if ($Except -contains $n) { return $false }
        $ext = [IO.Path]::GetExtension($n).ToLowerInvariant()
        if ($ext -ne '.log' -and $ext -ne '.json' -and $ext -ne '.csv' -and $ext -ne '.md') { $false }
        elseif ($n.StartsWith('_encode-batch', [StringComparison]::OrdinalIgnoreCase)) { $true }
        else { @($bases | Where-Object { $n.StartsWith($_, [StringComparison]::Ordinal) }).Count -gt 0 }
    })
    $keep = '_encode-batch_all.md'
    if (-not @($files | Where-Object { [IO.Path]::GetFileName($_) -ne $keep }).Count) { return }
    $zip = Join-Path $Dir $logsZipName
    $part = "$zip.partial"
    Write-Log ("LOGS  {0}: bundling {1} file(s) into {2} (keeping {3} for you to look over)" -f $Dir, $files.Count, $logsZipName, $keep) 'Cyan'
    try {
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        $level = [IO.Compression.CompressionLevel]::Optimal
        $new = @{}; foreach ($f in $files) { $new[[IO.Path]::GetFileName($f)] = $true }
        $appended = @{}
        Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
        $outFs = New-Object IO.FileStream($part, [IO.FileMode]::CreateNew)
        $out = New-Object IO.Compression.ZipArchive($outFs, [IO.Compression.ZipArchiveMode]::Create)
        try {
            if ([IO.File]::Exists($zip)) {   # keep what's already in it (older files, other runs)
                $in = [IO.Compression.ZipFile]::OpenRead($zip)
                try {
                    foreach ($e in $in.Entries) {
                        # A log written to again since it was bundled (e.g. the folder was bundled as
                        # soon as it finished, then this run added to it): the bundled part, then the
                        # new lines. Other files: the loose one replaces it.
                        $append = $new.ContainsKey($e.FullName) -and $e.FullName -like '*.log'
                        if ($new.ContainsKey($e.FullName) -and -not $append) { continue }
                        $ne = $out.CreateEntry($e.FullName, $level); $ne.LastWriteTime = $e.LastWriteTime
                        $src = $e.Open(); $dst = $ne.Open()
                        try {
                            $src.CopyTo($dst)
                            if ($append) {
                                $f = Join-Path $Dir $e.FullName
                                $ls = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
                                try { $ls.CopyTo($dst) } finally { $ls.Dispose() }
                                $appended[$e.FullName] = $true
                            }
                        } finally { $dst.Dispose(); $src.Dispose() }
                    }
                } finally { $in.Dispose() }
            }
            foreach ($f in $files) {
                if ($appended.ContainsKey([IO.Path]::GetFileName($f))) { continue }
                # (shared read: the run log may still be open for writing)
                $ne = $out.CreateEntry([IO.Path]::GetFileName($f), $level); $ne.LastWriteTime = [IO.File]::GetLastWriteTime($f)
                $src = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
                $dst = $ne.Open()
                try { $src.CopyTo($dst) } finally { $dst.Dispose(); $src.Dispose() }
            }
        } finally { $out.Dispose(); $outFs.Dispose() }
        $chk = [IO.Compression.ZipFile]::OpenRead($part)
        try {
            foreach ($f in $files) {
                $e = $chk.GetEntry([IO.Path]::GetFileName($f))
                if (-not $e -or $e.Length -lt (New-Object IO.FileInfo $f).Length) { throw "verification failed for $([IO.Path]::GetFileName($f))" }
            }
        } finally { $chk.Dispose() }
        Move-Item -LiteralPath $part -Destination $zip -Force -ErrorAction Stop
        $logsZipCache.Remove($Dir)
        foreach ($f in $files) { if ([IO.Path]::GetFileName($f) -ne $keep) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } }
    } catch {
        Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
        Write-Log "Couldn't bundle the logs in ${Dir}: $($_.Exception.Message) (files kept)" 'Yellow'
    }
}

# Once nothing in the folder is in progress: bundle its subtitle backups (and, once every title in
# it is finished, its logs) and remove the variant folders (rungs, _source) that finishing left empty.
function Invoke-SubtitleBundles {
    foreach ($d in @($zipDirs.Keys)) {
        if (-not (Test-FolderDone $d)) { continue }
        $zipDirs.Remove($d)
        Compress-FolderSubtitles $d
        # Every title in it finished: its logs, json, csv and md go into "encode logs.zip" now, not
        # at the end of the run (so a finished folder can be moved off the drive), with the folder's
        # report and its lines of this run's log so far.
        if (-not $fixedMode -and -not $KeepVariants) {
            $grpTitles = @($titleList | Where-Object { $_.TitleDir -eq $d })
            $open = @($grpTitles | Where-Object { $fd = Read-JsonFile $_.FinalJson; -not ($fd -and $fd.State -eq 'done') })
            if ($grpTitles.Count -and -not $open.Count) {
                # The folder's report first, so it's there (and in the zip) even if the folder is
                # moved off the drive before the run ends.
                try { Write-BatchReport $d $grpTitles $true; $reportedEarly[$d] = $true } catch { Write-Log "Couldn't write the folder report for ${d}: $($_.Exception.Message)" 'Yellow' }
                # ...and its lines of this run's log so far (up to its last title finishing).
                try {
                    $groupsNow = @(Get-ReportGroups)
                    $me = @($groupsNow | Where-Object { $_.Dir -eq $d } | Select-Object -First 1)
                    if ($me.Count) { Write-FolderRunLog $me[0] @($titleList | ForEach-Object { $_.Rel }) @($groupsNow | ForEach-Object { $_.Dir }) }
                } catch { Write-Log "Couldn't write the run log for ${d}: $($_.Exception.Message)" 'Yellow' }
                # (the run's own log, when the folder is Dest itself, is still being written: bundled at the end)
                $except = @(); if ($d.TrimEnd('\', '/') -eq $dstRoot) { $except = @("_encode-batch_$runId.log") }
                try { Compress-FolderLogs $d $grpTitles -Except $except } catch { Write-Log "Couldn't bundle the logs in ${d}: $($_.Exception.Message)" 'Yellow' }
            }
        }
        foreach ($name in @($specs | ForEach-Object { $_.Name }) + '_source') {
            $vd = Join-Path $d $name
            if ([IO.Directory]::Exists($vd) -and -not @([IO.Directory]::GetFileSystemEntries($vd)).Count) {
                Remove-Item -LiteralPath $vd -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

# $Resolved: set when nothing more will happen to this title with the current settings (it
# counts as complete for the whole-batch report), e.g. 'Skipped' for VC-1.
function Add-Skip($t, [string]$reason, [string]$Resolved = '') {
    $t.State = 'skipped'; $t.Reason = $reason; $t.Resolved = $Resolved
    if (Get-LooseSubtitles $t.TitleDir) { $zipDirs[$t.TitleDir] = $true }
    $skipped.Add([pscustomobject]@{ Title = $t.Rel; Reason = $reason })
    Write-Log "SKIP  $($t.Rel): $reason" 'DarkYellow'
}

function Get-RungIndex([string]$name) {
    for ($i = 0; $i -lt $specs.Count; $i++) { if ($specs[$i].Name -eq $name) { return $i } }
    -1
}

# Ladder state of a title: rung index -> finished row, or $null while queued/encoding/scoring.
function Get-Tried($t) {
    $h = @{}
    foreach ($task in $t.Tasks) { $h[[int]$task.Rung] = $(if ($task.State -eq 'done') { $task.Row } else { $null }) }
    $h
}

# One ladder step that also skips rungs the folder's reference title already answered (adds them
# to $Skipped, rung -> reason). Used for running titles and for the "finished on disk?" check.
function Get-LadderStepFor([hashtable]$Tried, $Start, [string]$Folder, [string]$Self, [hashtable]$Skipped) {
    $ref = if ($folderRef.ContainsKey($Folder) -and $folderRef[$Folder].Name -ne $Self) { $folderRef[$Folder] } else { $null }
    while ($true) {
        $i = Get-LadderNext -Tried $Tried -Count $specs.Count -Start $Start -MinMean $MinMean -MinP1 $MinP1 -MinMin $MinMin -MaxPct $MaxPct -TargetPct $TargetPct -Skip $Skipped -TopMean $TopMean -TopP1 $TopP1 -TopMin $TopMin -CloseEnoughPct $CloseEnoughPct
        if ($i -lt 0) { return $i }
        # (not for start rungs, which are tried before any result is in)
        if (@($Tried.Keys | Where-Object { $null -ne $Tried[$_] }).Count) {
            $why = Get-MarginSkipReason -Tried $Tried -Rung $i -Names $specNames -Cqps $specCqps -MinMean $MinMean -MinP1 $MinP1 -MinMin $MinMin -MaxPct $MaxPct -QualityPct $SkipMarginPct -SizePct $SkipSizePct
            if ($why) { $Skipped[$i] = $why; continue }
        }
        if (-not $ref) { return $i }
        $why = Get-KnownRungReason -Ref $ref -Tried $Tried -Rung $i -Names $specNames -MinMean $MinMean -MinP1 $MinP1 -MinMin $MinMin -MaxPct $MaxPct -SimilarPct $SimilarPct -SimilarVmaf $SimilarVmaf -NearMissPct $NearMissPct
        if (-not $why) { return $i }
        $Skipped[$i] = $why
    }
}

function Get-LadderStep($t) {
    $before = $t.Skipped.Count
    $i = Get-LadderStepFor (Get-Tried $t) $t.StartRungs $t.Folder $t.Base $t.Skipped
    if ($t.Skipped.Count -gt $before) {
        foreach ($k in @($t.Skipped.Keys)) {
            if ($t.SkipLogged -contains $k) { continue }
            $t.SkipLogged += $k
            Add-LogText $t.LogPath ("{0:yyyy-MM-dd HH:mm:ss}  LADDER: {1}`r`n" -f (Get-Date), $t.Skipped[$k])
            Write-Log ("KNOWN {0}: {1}" -f $t.Rel, $t.Skipped[$k]) 'DarkCyan'
        }
    }
    $i
}

# Folder memory after a title finishes: $folderSeed = its pick (where the next titles start);
# $folderRef = the title whose neighbouring rungs later titles may skip (only replaced by a title
# that itself tried a neighbour of its pick, or that picked a different rung).
function Set-FolderMemory([string]$Folder, [string]$Name, [hashtable]$Rows, [int]$Pick) {
    $folderSeed[$Folder] = $Pick
    $triedNeighbour = $Rows.ContainsKey($Pick - 1) -or $Rows.ContainsKey($Pick + 1)
    $old = if ($folderRef.ContainsKey($Folder)) { $folderRef[$Folder] } else { $null }
    if ($triedNeighbour -or -not $old -or $old.Pick -ne $Pick) {
        $folderRef[$Folder] = @{ Name = $Name; Pick = $Pick; Rows = $Rows }
    }
}

# A title that has to wait before it can start: ladder mode, nothing started yet, its folder has no
# pick yet, and an earlier title in the same folder is still being prepped or searched. Returns
# that earlier title (or $null). It starts from that title's final pick once it finishes, so
# titles in one folder don't each spend encodes finding the same answer. If it finishes without
# a pass, the next title in the folder searches from scratch and the rest wait on that one.
function Get-WaitingOn($t) {
    if ($fixedMode -or @($t.Tasks).Count -or $folderSeed.ContainsKey($t.Folder)) { return $null }
    foreach ($o in $titleList) {
        if ($o.Order -ge $t.Order) { break }
        if ($o.Folder -eq $t.Folder -and ($o.State -eq 'prepping' -or $o.State -eq 'ready')) { return $o }
    }
    $null
}

# A prepped / in-progress title that is (or will be) searching the ladder from scratch, as opposed
# to one starting from its folder's pick or waiting for one. Only these count against the cap.
function Test-Searching($t) {
    if ($t.State -ne 'prepping' -and $t.State -ne 'ready') { return $false }
    if ($fixedMode) { return $true }
    if ($null -ne $t.StartRungs) { return -not $t.Seeded }
    -not $folderSeed.ContainsKey($t.Folder) -and -not (Get-WaitingOn $t)
}

# Where a title's search starts, decided when an encoder slot first asks for it. $null = wait.
function Get-StartRungs($t) {
    $mid = [int][Math]::Floor(($specs.Count - 1) / 2)
    if ($folderSeed.ContainsKey($t.Folder)) { return @{ Rungs = @($folderSeed[$t.Folder]); Seeded = $true; Why = 'pick of the last finished title in this folder' } }
    $w = Get-WaitingOn $t
    if ($w) {
        if ($t.WaitingOn -ne $w.Base) {
            $t.WaitingOn = $w.Base
            Write-Log ("WAIT  {0}: starts from the pick of {1} once it finishes" -f $t.Rel, $w.Base) 'DarkCyan'
        }
        return $null
    }
    if ($Threads -lt 2 -or $specs.Count -lt 3) { return @{ Rungs = @($mid); Why = 'middle rung' } }
    @{ Rungs = @([Math]::Max(0, $mid - 1), [Math]::Min($specs.Count - 1, $mid + 1)); Why = 'no pick in this folder yet: one rung either side of the middle' }
}

# The next task an encoder slot should take from this title, creating it in ladder mode. $null if none now.
function Get-NextTask($t) {
    $next = @($t.Tasks | Where-Object { $_.State -eq 'pending' } | Select-Object -First 1)
    if ($next.Count) { return $next[0] }
    if ($fixedMode) { return $null }
    if ($null -eq $t.StartRungs) {
        if (@($t.Tasks).Count) { $t.StartRungs = @() }
        else {
            $st = Get-StartRungs $t
            if (-not $st) { return $null }
            $t.StartRungs = @($st.Rungs)
            $t.Seeded = [bool]$st.Seeded
            Write-Log ("START {0}: {1} ({2})" -f $t.Rel, (($t.StartRungs | ForEach-Object { $specs[$_].Name }) -join ' + '), $st.Why) 'Cyan'
            Add-LogText $t.LogPath ("{0:yyyy-MM-dd HH:mm:ss}  LADDER: start with {1} ({2})`r`n" -f (Get-Date), (($t.StartRungs | ForEach-Object { $specs[$_].Name }) -join ' + '), $st.Why)
        }
    }
    $i = Get-LadderStep $t
    if ($i -lt 0) { return $null }
    $task = [pscustomobject]@{ Spec = $specs[$i]; Rung = $i; Index = @($t.Tasks).Count + 1; State = 'pending'; Row = $null }
    $t.Tasks = @($t.Tasks) + $task
    if (@($t.Tasks).Count -gt @($t.StartRungs).Count) {
        $why = Get-StepWhy (Get-Tried $t) $i
        Add-LogText $t.LogPath ("{0:yyyy-MM-dd HH:mm:ss}  LADDER: next rung {1}{2}`r`n" -f (Get-Date), $specs[$i].Name, $(if ($why) { " ($why)" }))
        Write-Log ("NEXT  {0}: {1}{2}" -f $t.Rel, $specs[$i].Name, $(if ($why) { " ($why)" })) 'Cyan'
    }
    $task
}

# Why the search goes to rung $i next, for the logs ('' when it's not one of these).
function Get-StepWhy([hashtable]$Tried, [int]$i) {
    $pass = @($Tried.Keys | Where-Object { $null -ne $Tried[$_] -and $null -ne $Tried[$_].Pct -and (Get-VariantClass $Tried[$_] $MinMean $MinP1 $MinMin $MaxPct) -eq 'pass' } | ForEach-Object { [int]$_ })
    $lo = @($pass | Where-Object { $_ -lt $i -and $Tried[$_].Pct -lt $TargetPct } | Sort-Object -Descending | Select-Object -First 1)
    $hi = @($pass | Where-Object { $_ -gt $i -and $Tried[$_].Pct -gt $TargetPct } | Sort-Object | Select-Object -First 1)
    $f = { param($k) '{0} {1:0.#}%' -f $specs[$k].Name, $Tried[$k].Pct }
    if ($lo.Count -and $hi.Count) { return "between two passers either side of $TargetPct%: $(& $f $lo[0]) and $(& $f $hi[0])" }
    if ($hi.Count) { return "$(& $f $hi[0]) passes, over $TargetPct%: one smaller" }
    if ($lo.Count) {
        $past = @(for ($k = $lo[0] + 1; $k -lt $i; $k++) { if ($Tried.ContainsKey($k) -and $null -ne $Tried[$k]) { $specs[$k].Name } })
        return "$(& $f $lo[0]) passes, under $TargetPct%: one bigger$(if ($past.Count) { " (past $($past -join ', '), which failed the bar)" })"
    }
    ''
}

# True when nothing is left to do for a ready title.
function Test-TitleFinished($t) {
    if (@($t.Tasks | Where-Object { $_.State -ne 'done' }).Count) { return $false }
    if ($fixedMode) { return $true }
    if ($null -eq $t.StartRungs -and -not @($t.Tasks).Count) { return $false }
    (Get-LadderStep $t) -eq -2
}

function Get-TaskLabel($t, $task) {
    if ($fixedMode) { 'variant {0}/{1}' -f $task.Index, @($t.Tasks).Count } else { 'try {0}' -f $task.Index }
}

# Ladder-limit notes on the pick, and the folder's starting point for the next title.
function Set-LadderHint($t, $rows, [string]$sugg) {
    if (-not $sugg) { return }
    $pick = @($rows | Where-Object { $_.Name -eq $sugg })[0]
    if ($fixedMode) {
        if ($null -ne $pick.Pct -and $pick.Pct -lt $TargetPct -and -not $pick.Top) { $pick.Hint = "under $TargetPct%: try a lower CQP / more AQ" }
        return
    }
    $i = Get-RungIndex $sugg
    $byRung = @{}
    foreach ($task in $t.Tasks) { if ($task.State -eq 'done' -and $task.Row) { $byRung[[int]$task.Rung] = $task.Row } }
    Set-FolderMemory $t.Folder $t.Base $byRung $i
    if ($null -ne $pick.Pct -and $pick.Pct -lt $TargetPct -and $i -eq $specs.Count - 1 -and -not $pick.Top) { $pick.Hint = "under $TargetPct% at the strongest rung: add a lower-CQP rung" }
    elseif ($null -ne $pick.Pct -and $pick.Pct -gt $TargetPct -and $i -eq 0) { $pick.Hint = "over $TargetPct% at the weakest rung: a higher-CQP rung may pass smaller" }
}

function Get-VariantDirs($t) { @($specs | ForEach-Object { Join-Path $t.TitleDir $_.Name }) }

# The title's local source copy ("<name> - source.mkv"), if there is one.
# A working file ("<name> - source.mkv", " - p7 source.mkv", " - p8.1.mkv"): in the work folder,
# or in Dest where runs without -WorkDir (or older versions) put it; the work folder if neither.
function Get-WorkFile($t, [string]$suffix) {
    $w = Join-Path $t.WorkDir "$($t.Base)$suffix"
    if ([IO.File]::Exists($w)) { return $w }
    $d = Join-Path $t.TitleDir "$($t.Base)$suffix"
    if ([IO.File]::Exists($d)) { return $d }
    $w
}

function Get-LocalCopyPath($t) {
    if ($t.Prep -and $t.Prep.PSObject.Properties['LocalCopy'] -and $t.Prep.LocalCopy) { return [string]$t.Prep.LocalCopy }
    $lc = Get-WorkFile $t ' - source.mkv'
    if ([IO.File]::Exists($lc)) { return $lc }
    ''
}

# Deletes the local copy (and with -Dovi, a Dolby Vision 7 title's p7 copy and converted p8.1 too).
function Remove-LocalCopy($t, [string]$why, [switch]$Dovi) {
    $lc = Get-LocalCopyPath $t
    $list = @($lc, $(if ($lc) { "$lc.partial" }), (Join-Path $t.WorkDir "$($t.Base) - source.mkv.partial"))
    if ($Dovi) {
        $keepCopy = $false
        if ($t.HoldFor) {
            $dd = $null; try { $dd = [IO.File]::ReadAllText($t.HoldFor.FinalJson) | ConvertFrom-Json } catch { }
            $keepCopy = -not ($dd -and $dd.State -eq 'done')   # its 1080p copy still needs it for audio
        }
        foreach ($wf in @(Get-DoviWorkFiles $t)) {
            if ($keepCopy -and $wf -like '* - p7 source.mkv') { continue }
            $list += @($wf, "$wf.partial")
        }
    }
    foreach ($f in $list) {
        if (-not $f -or -not [IO.File]::Exists($f)) { continue }
        $gb = [Math]::Round((Get-Item -LiteralPath $f).Length / 1GB, 1)
        try {
            Remove-Item -LiteralPath $f -Force -ErrorAction Stop
            Add-LogText $t.LogPath ("{0:yyyy-MM-dd HH:mm:ss}  Local copy deleted ({1}): {2}, {3} GB`r`n" -f (Get-Date), $why, $f, $gb)
        } catch { Write-Log "Couldn't delete local copy ${f}: $($_.Exception.Message)" 'Yellow' }
    }
}

# Queues the finish (audio, move up, delete the rest) for a title with a suggested variant.
function Request-Finalize($t, $rows, [string]$sugg) {
    $doc = [ordered]@{
        Title = $t.Rel; Source = $t.File; Variant = $sugg
        Winner = (Join-Path (Join-Path $t.TitleDir $sugg) "$($t.Base).mkv")
        Final = (Join-Path $t.TitleDir "$($t.Base).mkv")
        AudioDone = [bool]$NoAudio; State = 'pending'; Variants = @($rows); LocalCopy = (Get-LocalCopyPath $t)
        WorkFiles = @(Get-DoviWorkFiles $t); AudioSource = (Get-AudioSourceCopy $t)
        SharedFinalJson = $(if ($t.IsDerived) { Join-Path $t.TitleDir "$($t.ParentBase).final.json" } else { '' })
    }
    [IO.File]::WriteAllText($t.FinalJson, ($doc | ConvertTo-Json -Depth 6), $script:Utf8)
    $t.FinalDoc = [pscustomobject]$doc
    $t.Finalize = 'pending'
}

# A local file to take the audio from when there's no plain local copy: a Dolby Vision title's
# converted 8.1 copy (same audio and subtitle tracks as the source), or for a baked one (video
# only) its profile 7 copy. Not for 1080p copies, whose reference has no audio: their parent's
# profile 7 copy. '' = use the source.
function Get-AudioSourceCopy($t) {
    if ($t.IsDerived) {
        $pc = Get-ParentP7Copy $t
        if ($pc -and [IO.File]::Exists($pc)) { return $pc }
        return ''
    }
    if ([IO.File]::Exists((Get-WorkFile $t ' - baked.mkv'))) {
        $pc = Get-WorkFile $t ' - p7 source.mkv'
        if ([IO.File]::Exists($pc)) { return $pc }
        return ''
    }
    $p81 = Get-WorkFile $t ' - p8.1.mkv'
    if ([IO.File]::Exists($p81)) { return $p81 }
    ''
}

# A 1080p copy's parent's local profile 7 copy (work folder, or Dest from older runs).
function Get-ParentP7Copy($t) {
    foreach ($d in $t.WorkDir, $t.TitleDir) {
        $f = Join-Path $d "$($t.ParentBase) - p7 source.mkv"
        if ([IO.File]::Exists($f)) { return $f }
    }
    ''
}

# A Dolby Vision 7 title's converted or baked copy (and its p7 copy), an interlaced or telecined
# title's progressive copy, or a 1080p copy's SDR reference: deleted once the title is finished.
function Get-DoviWorkFiles($t) {
    if ($t.IsDerived) {
        $ref = if ($t.Prep) { [string]$t.Prep.WorkSrc } else { Join-Path $t.WorkDir "$($t.ParentBase) - 1080p ref.mkv" }
        return @(@($ref, (Get-ParentP7Copy $t)) | Where-Object { $_ -and [IO.File]::Exists($_) })
    }
    @(' - p8.1.mkv', ' - baked.mkv', ' - p7 source.mkv', ' - progressive.mkv' | ForEach-Object { Get-WorkFile $t $_ } | Where-Object { [IO.File]::Exists($_) })
}

# A title kept as Dolby Vision 7: its untouched local copy gets the audio and becomes
# "<name> - 2160p.mkv" (same finishing steps as -UseSourceFallback, no encode).
# A finish that can start now: pending, and (for a profile 7 title) its 1080p copy has made its
# reference from the local copy the finish is about to move away.
function Test-FinalizeReady($t) {
    $t.Finalize -eq 'pending' -and -not ($t.HoldFor -and
        ($t.HoldFor.State -eq 'prepping' -or ($t.HoldFor.State -eq 'queued' -and -not $stopDispatch)))
}

# The 2160p file starts as a hard link to the local copy (in the work folder, no extra space):
# Add-BluRayAudio reads the untouched copy and replaces the link with the remux. The copy stays
# for the 1080p copy's audio and is deleted when that one is finished.
function Request-FinalizeP7($t, [string]$p7copy, [string]$why) {
    $name = "$($t.Base) - 2160p.mkv"
    $doc = [ordered]@{
        Title = $t.Rel; Source = $t.File; Variant = 'p7 original'; FromSource = $true; KeepP7 = $why
        Winner = (Join-Path (Join-Path ([IO.Path]::GetDirectoryName($p7copy)) '_2160p') $name)
        Final = (Join-Path $t.TitleDir $name)
        SourceVideo = ''; LinkFrom = $p7copy; AudioSource = $p7copy
        AudioDone = [bool]$NoAudio; State = 'pending'; Variants = @(); LocalCopy = ''; WorkFiles = @($p7copy)
        SharedFinalJson = (Join-Path $t.TitleDir "$($t.Base) - 1080p.final.json")
    }
    [IO.File]::WriteAllText($t.FinalJson, ($doc | ConvertTo-Json -Depth 6), $script:Utf8)
    $t.FinalDoc = [pscustomobject]$doc
    $t.Finalize = 'pending'
}

# A baked Dolby Vision 7 title (an FEL): with no passing rung it's never finished from "its
# source", which would be the baked 8.1 copy (several times the original's size, and hours to
# make again). Its variants, baked copy and profile 7 copy are all kept for a manual check,
# even with -UseSourceFallback.
function Test-BakedTitle($t) {
    if ($t.IsDerived) { return $false }
    if ([IO.File]::Exists((Get-WorkFile $t ' - baked.mkv'))) { return $true }
    $dj = Join-Path $t.TitleDir "$($t.Base).dovi.json"
    if ([IO.File]::Exists($dj)) { try { return ([string]([IO.File]::ReadAllText($dj) | ConvertFrom-Json).Decision -eq 'bake') } catch { } }
    $false
}

# -UseSourceFallback: finish a title that has no passing variant with its source instead.
function Request-FinalizeSource($t, $rows, [string]$Why = '-UseSourceFallback: no variant passed, so the source will be finished instead.') {
    $p81 = Get-WorkFile $t ' - p8.1.mkv'
    $bk = Get-WorkFile $t ' - baked.mkv'
    if ([IO.File]::Exists($bk)) { $p81 = $bk }   # baked: "the source" is the baked file (video only)
    if ($t.IsDerived -and $t.Prep) { $p81 = [string]$t.Prep.WorkSrc }   # 1080p copy: its SDR reference is "the source"
    $doc = [ordered]@{
        Title = $t.Rel; Source = $t.File; Variant = 'source'; FromSource = $true
        Winner = (Join-Path (Join-Path $t.TitleDir '_source') "$($t.Base).mkv")
        Final = (Join-Path $t.TitleDir "$($t.Base).mkv")
        SourceVideo = $(if ([IO.File]::Exists($p81)) { $p81 } else { '' })
        AudioDone = [bool]$NoAudio; State = 'pending'; Variants = @($rows); LocalCopy = (Get-LocalCopyPath $t)
        WorkFiles = @(Get-DoviWorkFiles $t); AudioSource = (Get-AudioSourceCopy $t)
        SharedFinalJson = $(if ($t.IsDerived) { Join-Path $t.TitleDir "$($t.ParentBase).final.json" } else { '' })
    }
    [IO.File]::WriteAllText($t.FinalJson, ($doc | ConvertTo-Json -Depth 6), $script:Utf8)
    $t.FinalDoc = [pscustomobject]$doc
    $t.Finalize = 'pending'
    Add-LogText $t.LogPath ("{0:yyyy-MM-dd HH:mm:ss}  {1}`r`n" -f (Get-Date), $Why)
}

# Folder memory from a finished title's saved rows (results / final.json), by variant name.
function Set-FolderMemoryFromRows($t, $rows, [string]$pick) {
    $byRung = @{}
    foreach ($r in @($rows)) { $i = Get-RungIndex $r.Name; if ($i -ge 0) { $byRung[$i] = $r } }
    $pi = Get-RungIndex $pick
    if ($pi -ge 0) { Set-FolderMemory $t.Folder $t.Base $byRung $pi }
}

function Complete-Title($t) {
    $rows = @($t.Tasks | Sort-Object $(if ($fixedMode) { 'Index' } else { 'Rung' }) | ForEach-Object { $_.Row })
    $sugg = $null
    if (-not $SkipVmaf) {
        $sugg = Set-Suggestion -Rows $rows -MinMean $MinMean -MinP1 $MinP1 -MinMin $MinMin -MaxPct $MaxPct -TargetPct $TargetPct -TopMean $TopMean -TopP1 $TopP1 -TopMin $TopMin
        Set-LadderHint $t $rows $sugg
    }
    $hint = if ($sugg) { @($rows | Where-Object { $_.Suggested })[0].Hint } else { '' }
    $done = @($rows | Where-Object { $_.Status -eq 'Done' }).Count
    $st = if ($done -eq $rows.Count) { 'Done' } elseif ($done) { 'Partial' } else { 'Failed' }
    $t.State = 'done'
    $secs = if ($t.Start) { [int]((Get-Date) - $t.Start).TotalSeconds } else { 0 }
    $res = [pscustomobject][ordered]@{
        Title = $t.Rel; Status = $st; Reason = $(if ($st -ne 'Done') { "$done of $($rows.Count) variants finished" } else { '' })
        Suggested = $sugg; Hint = $hint; Variants = $rows; Seconds = $secs; LogPath = $t.LogPath
    }
    $results.Add($res)

    $topPick = $sugg -and @($rows | Where-Object { $_.Suggested -and $_.PSObject.Properties['Top'] -and $_.Top }).Count
    $verdict = if ($sugg) { $sugg + $(if ($topPick) { " (meets the top bar under $TargetPct%: taking the savings)" } elseif ($hint) { " ($hint)" } else { '' }) } elseif ($done) { "none - no variant passes within the cap, keep the original; closest: $(Get-ClosestMiss $rows)" } else { 'none' }
    $lines = @('', ('{0:yyyy-MM-dd HH:mm:ss}  Bar: mean >= {1}, p1 >= {2}, min >= {3}, size <= {4}%, target {5}%. Suggested: {6}' -f `
        (Get-Date), $MinMean, $MinP1, $MinMin, $MaxPct, $TargetPct, $verdict))
    $lines += Format-VariantTable $rows
    foreach ($k in @($t.Skipped.Keys | Sort-Object)) { $lines += "  ($($t.Skipped[$k]))" }
    $lines += ('{0:yyyy-MM-dd HH:mm:ss}  RESULT: {1}{2}' -f (Get-Date), $st, $(if ($res.Reason) { " - $($res.Reason)" } else { '' }))
    Add-LogText $t.LogPath (($lines -join "`r`n") + "`r`n")
    [IO.File]::WriteAllText((Join-Path $t.TitleDir "$($t.Base).results.json"), ($res | ConvertTo-Json -Depth 5), $script:Utf8)
    if ($finishing -and $sugg) { Request-Finalize $t $rows $sugg }
    elseif ($finishing -and $UseSourceFallback -and -not $fixedMode -and -not $SkipVmaf -and $done -and -not (Test-BakedTitle $t)) { Request-FinalizeSource $t $rows }
    else {
        if ($st -eq 'Done') { $t.Resolved = $(if ($fixedMode) { 'Done (fixed variants)' } elseif ($sugg) { 'Searched (finishing off)' } elseif ($SkipVmaf) { 'Encoded (no VMAF)' } else { 'No variant passed' }) }
        if ($finishing -and -not $SkipVmaf -and -not $sugg -and $done -and (Test-BakedTitle $t)) {
            $why = "Baked Dolby Vision 7 with no passing rung: left as it is for a manual check (variants, the baked copy and the profile 7 copy all kept$(if ($UseSourceFallback) { '; -UseSourceFallback doesn''t apply to baked titles' }))."
            Add-LogText $t.LogPath ("{0:yyyy-MM-dd HH:mm:ss}  {1}`r`n" -f (Get-Date), $why)
            Write-Log "$($t.Rel): $why" 'Yellow'
        } elseif ($finishing -and -not $SkipVmaf) { Add-LogText $t.LogPath ("{0:yyyy-MM-dd HH:mm:ss}  No suggested variant: all variants kept for review.`r`n" -f (Get-Date)) }
        Remove-LocalCopy $t $(if ($sugg) { 'title finished' } else { 'title finished without a suggested variant' })
    }

    $color = switch ($st) { 'Done' { 'Green' } 'Partial' { 'Yellow' } default { 'Red' } }
    $msg = "TITLE {0}: {1} in {2}, {3} encode(s)" -f $t.Rel, $st, [TimeSpan]::FromSeconds($secs), $rows.Count
    if (-not $SkipVmaf -and $done) { $msg += " - suggested: $verdict" }
    if ($res.Reason) { $msg += " - $($res.Reason)" }
    Write-Log $msg $(if ($color -eq 'Green' -and -not $sugg -and -not $SkipVmaf) { 'Yellow' } else { $color })
}

function Start-Prep($t) {
    $t.State = 'prepping'; $t.Start = Get-Date
    # A prep slot of its own (status file, progress bar): more than one with -DoviThreads.
    $used = @($running.Values | Where-Object { $_.Kind -eq 'prep' } | ForEach-Object { $_.Slot })
    $slot = 0; while ($used -contains $slot) { $slot++ }
    $prepStatusFile = Join-Path $tempDir $(if ($slot) { "prep$slot.json" } else { 'prep.json' })
    Remove-Item -LiteralPath $prepStatusFile -Force -ErrorAction SilentlyContinue
    $cfg = @{
        Helpers = $Helpers.ToString(); EnvPath = $env:PATH; RunId = $runId
        SourceFile = $t.File; BaseName = $t.Base; TitleDir = $t.TitleDir; LogPath = $t.LogPath
        StatusFile = $prepStatusFile; TempDir = $tempDir; Info = $t.Info; Wsl = $wsl
        CropDetect = $CropDetect; CropMode = $CropMode; MinFreeDoviGB = $MinFreeDoviGB; LocalCopy = [bool]$LocalCopy; WorkDir = $t.WorkDir
        NVEncC = $NVEncC; Decoder = $Decoder; Derived = [bool]$t.IsDerived; ParentBase = $t.ParentBase; CropHw = [bool]($t.IsDerived -and $t.CropHw); RefSources = @($t.RefSources); SourcePeak = $t.SourcePeak
        ConvertDoVi = $ConvertDolbyVision; DoviTool = $DoviTool; VsPipe = $VsPipe; BakeThreads = $BakeThreads
    }
    $job = Start-Job -ScriptBlock $PrepWorker -ArgumentList ($cfg | ConvertTo-Json -Depth 6 -Compress)
    $running[$job.Id] = [pscustomobject]@{ Job = $job; Kind = 'prep'; Title = $t; Task = $null; Slot = $slot; Start = Get-Date; StatusFile = $prepStatusFile }
}

function Start-Finalize($t) {
    $t.Finalize = 'running'
    # (a title kept as Dolby Vision 7 finishes its own local copy, already named in its doc)
    if (-not ($t.FinalDoc.PSObject.Properties['KeepP7'] -and $t.FinalDoc.KeepP7)) {
        $t.FinalDoc | Add-Member -NotePropertyName LocalCopy -NotePropertyValue (Get-LocalCopyPath $t) -Force
        # (a finish saved by an older version doesn't name the local 8.1 copy to take the audio from)
        if (-not ($t.FinalDoc.PSObject.Properties['AudioSource'] -and $t.FinalDoc.AudioSource -and [IO.File]::Exists([string]$t.FinalDoc.AudioSource))) {
            $t.FinalDoc | Add-Member -NotePropertyName AudioSource -NotePropertyValue (Get-AudioSourceCopy $t) -Force
        }
    }
    $statusFile = Join-Path $tempDir 'finish.json'
    Remove-Item -LiteralPath $statusFile -Force -ErrorAction SilentlyContinue
    $cfg = @{
        Helpers = $Helpers.ToString(); EnvPath = $env:PATH; RunId = $runId
        BaseName = $t.Base; TitleDir = $t.TitleDir; LogPath = $t.LogPath; StatusFile = $statusFile; TempDir = $tempDir; Wsl = $wsl
        Doc = $t.FinalDoc; FinalJson = $t.FinalJson
        VariantDirs = @(Get-VariantDirs $t) + @($(if ($t.FinalDoc.PSObject.Properties['FromSource'] -and $t.FinalDoc.FromSource) { Split-Path -Parent $t.FinalDoc.Winner }))
        AddAudio = $AddBluRayAudio; Exe = (Get-Process -Id $PID).Path; NoAudio = [bool]$NoAudio; KeepVariants = [bool]$KeepVariants
        IsDerived = [bool]$t.IsDerived; NewDefaultTrack = [bool]$NewDefaultTrack; SkipCommentaries = [bool]$SkipCommentaries; ConvertSubs = $ConvertSubtitles; NoSubtitles = [bool]$NoSubtitles; SeConv = $SeConv
    }
    $job = Start-Job -ScriptBlock $FinalizeWorker -ArgumentList ($cfg | ConvertTo-Json -Depth 8 -Compress)
    $running[$job.Id] = [pscustomobject]@{ Job = $job; Kind = 'finalize'; Title = $t; Task = $null; Slot = -1; Start = Get-Date; StatusFile = $statusFile; Label = 'FINISH' }
    Write-Log ("FINISH {0} :: {1}" -f $t.Rel, $t.FinalDoc.Variant) 'Green'
}

function Start-Variant($t, $task, [int]$slot, [string]$kind) {
    $task.State = $(if ($kind -eq 'encode') { 'encoding' } else { 'scoring' })
    $statusFile = Join-Path $tempDir "$kind$slot.json"
    Remove-Item -LiteralPath $statusFile -Force -ErrorAction SilentlyContinue
    $cfg = @{
        Helpers = $Helpers.ToString(); EnvPath = $env:PATH; RunId = $runId
        BaseName = $t.Base; TitleDir = $t.TitleDir; LogPath = $t.LogPath; StatusFile = $statusFile; TempDir = $tempDir
        Info = $(if ($t.Prep.PSObject.Properties['EncodeInfo'] -and $t.Prep.EncodeInfo) { $t.Prep.EncodeInfo } else { $t.Info })
        WorkSrc = $t.Prep.WorkSrc; IsDv81 = $t.Prep.IsDv81; Crop = $t.Prep.Crop
        Fps = $(if ($t.Prep.PSObject.Properties['Fps'] -and $t.Prep.Fps) { [string]$t.Prep.Fps } else { '' })
        SizeRef = $(if (-not $t.IsDerived -and (($t.Info -and $t.Info.Dv -eq 'P7') -or (Test-ProgressiveCopy $t))) { [string]$t.File } else { '' })
        SizeCache = (Join-Path $t.TitleDir "$($t.Base).source-size.json")
        Variant = $task.Spec; Index = $task.Index; Count = @($t.Tasks).Count; Label = (Get-TaskLabel $t $task)
        Decoder = $Decoder; NVEncC = $NVEncC; Wsl = $wsl; SkipVmaf = [bool]$SkipVmaf; EncodeVideo = $EncodeVideo
    }
    if ($kind -eq 'encode') {
        $job = Start-Job -ScriptBlock $EncodeWorker -ArgumentList ($cfg | ConvertTo-Json -Depth 6 -Compress)
        $slots[$slot] = $job.Id
        $label = 'ENCODE [{0}]' -f ($slot + 1)
    } else {
        $job = Start-Job -ScriptBlock $VmafWorker -ArgumentList ($cfg | ConvertTo-Json -Depth 6 -Compress)
        $vmafSlots[$slot] = $job.Id
        $label = 'VMAF   [V{0}]' -f ($slot + 1)
    }
    $running[$job.Id] = [pscustomobject]@{ Job = $job; Kind = $kind; Title = $t; Task = $task; Slot = $slot; Start = Get-Date; StatusFile = $statusFile; Label = $label }
    Write-Log ("{0} {1} :: {2} ({3})" -f $label, $t.Rel, $task.Spec.Name, (Get-TaskLabel $t $task)) 'Green'
}

# Picks the next title to prepare, skipping (without starting a job) titles that are finished,
# unsupported, or that the disk can't take. Returns $null when nothing should be prepped now.
# -DoviOnly: only a Dolby Vision 7 title (the extra prep slots of -DoviThreads).
function Get-NextPrepTitle([switch]$DoviOnly) {
    foreach ($t in $titleList) {
        if ($t.State -ne 'queued') { continue }
        if ($fixedMode) {
            $all = @($specs | ForEach-Object { Get-FinishedRow $t $_ })
            if (@($all | Where-Object { $_ }).Count -eq $specs.Count) { Add-Skip $t 'all variants already finished' 'Done (fixed variants)'; continue }
        } else {
            # Finished (or being finished) by an earlier run: final.json.
            # (in "encode logs.zip" once the folder is complete and its logs are bundled)
            $fdText = Read-TitleText $t.FinalJson
            if ($null -ne $fdText) {
                $fd = $null
                try { $fd = $fdText | ConvertFrom-Json } catch { }
                if ($fd -and $fd.Variant) {
                    Set-FolderMemoryFromRows $t $fd.Variants $fd.Variant
                    if ($fd.State -eq 'done') { Remove-LocalCopy $t 'left over from an earlier run' -Dovi; Add-Skip $t "finished: $($fd.Variant) -> $($fd.Final)"; continue }
                    if ($finishing) {
                        $t.FinalDoc = $fd; $t.Finalize = 'pending'; $t.State = 'done'
                        Write-Log "RESUME finishing $($t.Rel) ($($fd.State)): $($fd.Variant)" 'Cyan'
                        continue
                    }
                }
            }
            # -UseSourceVideo: straight to finishing with the source's video (no prep or encode).
            if ($UseSourceVideo) {
                if (-not $t.IsDerived -and -not $t.Info) { try { $t.Info = Get-SourceInfo $t.File } catch { } }
                if ($t.IsDerived -or ($t.Info -and $t.Info.Dv -eq 'P7')) { Add-Skip $t '-UseSourceVideo: Dolby Vision 7 titles need their conversion; run this one without -UseSourceVideo' 'Skipped (-UseSourceVideo)'; continue }
                if (-not $finishing) { Add-Skip $t '-UseSourceVideo: nothing to do with -NoAudio -KeepVariants' 'Skipped (-UseSourceVideo)'; continue }
                [void][IO.Directory]::CreateDirectory($t.TitleDir)
                Request-FinalizeSource $t @() '-UseSourceVideo: the source''s video is kept (no encode); audio and subtitles are done as usual.'
                $t.State = 'done'
                Write-Log "SOURCE $($t.Rel): -UseSourceVideo, finishing with the source's video (no encode)" 'Cyan'
                continue
            }
            # Search already finished on disk? Then skip, but let its pick seed the folder.
            $tried = @{}
            for ($i = 0; $i -lt $specs.Count; $i++) { $fr = Get-FinishedRow $t $specs[$i]; if ($fr) { $tried[$i] = $fr } }
            if ($tried.Count -and (Get-LadderStepFor $tried @() $t.Folder $t.Base @{}) -eq -2) {
                $best = Set-Suggestion -Rows @($tried.Values) -MinMean $MinMean -MinP1 $MinP1 -MinMin $MinMin -MaxPct $MaxPct -TargetPct $TargetPct -TopMean $TopMean -TopP1 $TopP1 -TopMin $TopMin
                if (($best -or ($UseSourceFallback -and -not (Test-BakedTitle $t))) -and $finishing) {
                    # Searched by an earlier run but not finished: finish it now (no prep needed);
                    # with -UseSourceFallback, titles where nothing passed are finished with the source.
                    $tasks = @(); foreach ($k in @($tried.Keys | Sort-Object)) { $tasks += [pscustomobject]@{ Spec = $specs[$k]; Rung = [int]$k; Index = $tasks.Count + 1; State = 'done'; Row = $tried[$k] } }
                    $t.Tasks = $tasks; $t.StartRungs = @(); $t.State = 'ready'
                    Write-Log "DONE  $($t.Rel): ladder search already finished on disk" 'Cyan'
                    Complete-Title $t
                    continue
                }
                if ($best) { Set-FolderMemory $t.Folder $t.Base $tried (Get-RungIndex $best) }
                Remove-LocalCopy $t 'left over from an earlier run'
                Add-Skip $t ("ladder search already finished ({0})" -f $(if ($best) { "suggested: $best" } else { "no rung passed; closest: $(Get-ClosestMiss @($tried.Values))" })) $(if ($best) { 'Searched (finishing off)' } else { 'No variant passed' })
                continue
            }
        }
        # -DoviThreads 2+: a Dolby Vision 7 title is prepped (converted / baked: the long part, needed
        # whatever the folder's pick) without waiting for its folder's pick or a search slot;
        # -MaxDoviTitles and the disk checks below still apply.
        $isDoviTitle = $false
        if ($DoviOnly -or $DoviThreads -gt 1) {
            if (-not $t.IsDerived -and -not $t.Info) { try { $t.Info = Get-SourceInfo $t.File } catch { } }
            $isDoviTitle = [bool](-not $t.IsDerived -and $t.Info -and $t.Info.Dv -eq 'P7')
            if ($DoviOnly -and -not $isDoviTitle) { continue }
            # A folder-mate still being inspected: wait for its decision (if it's the folder's first
            # title and an FEL, this one is baked without its own slow inspect).
            if ($DoviOnly -and @($running.Values | Where-Object { $_.Kind -eq 'prep' -and $_.Title.TitleDir -eq $t.TitleDir -and
                    -not [IO.File]::Exists((Join-Path $_.Title.TitleDir "$($_.Title.Base).dovi.json")) }).Count) { continue }
        }
        # The cap (-Threads + 2) only limits searches from scratch. A title whose folder already has
        # a pick is cheap and goes first (titles are taken in order, so e.g. the rest of Season 01
        # before anything from Season 02+). A title that would only wait for a folder-mate's pick
        # is prepped one ahead per folder, so it can start the moment the pick lands.
        if (-not $fixedMode -and $folderSeed.ContainsKey($t.Folder)) { }
        elseif ($isDoviTitle) { }
        elseif (Get-WaitingOn $t) {
            if (@($titleList | Where-Object { $_.Folder -eq $t.Folder -and ($_.State -eq 'prepping' -or $_.State -eq 'ready') -and -not @($_.Tasks).Count }).Count) { continue }
        } elseif (@($titleList | Where-Object { Test-Searching $_ }).Count -ge $maxActive) { continue }

        if ($t.IsDerived -and -not $t.Info) {
            # The 1080p SDR copy: the parent's picture info, minus HDR / Dolby Vision (sizes come from prep).
            $pi = $null
            $par = @($titleList | Where-Object { -not $_.IsDerived -and $_.Base -eq $t.ParentBase -and $_.TitleDir -eq $t.TitleDir })
            if ($par.Count -and $par[0].Info) { $pi = $par[0].Info }
            if (-not $pi) { try { $pi = Get-SourceInfo $t.File } catch { Add-Skip $t "probe failed: $($_.Exception.Message)"; continue } }
            if (-not $t.SourcePeak -and $pi.MaxCll) { $pk = 0; if ([int]::TryParse(([string]$pi.MaxCll -split ',')[0], [ref]$pk)) { $t.SourcePeak = $pk } }
            $t.CropHw = ($pi.Width -ge 3800)
            $t.Info = [pscustomobject]@{ Codec = 'hevc'; Width = 1920; Height = 1080; Fps = $pi.Fps; Duration = $pi.Duration; Transfer = 'bt709'
                Hdr = $false; Hdr10Plus = $false; ColorArgs = @(); MasterDisplay = ''; MaxCll = ''; Dv = 'None'; DvDetail = '1080p SDR copy of a profile 7 title' }
        }
        if (-not $t.Info) { try { $t.Info = Get-SourceInfo $t.File } catch { Add-Skip $t "probe failed: $($_.Exception.Message)"; continue } }
        $info = $t.Info
        if ($SkipVC1 -and $info.Codec -eq 'vc1') { Add-Skip $t 'VC-1 source (-SkipVC1)' 'Skipped'; continue }
        if ($info.Dv -ne 'None' -and $info.Dv -ne 'P7' -and $info.Dv -ne 'P8.1') { Add-Skip $t "unsupported Dolby Vision: $($info.Dv) [$($info.DvDetail)]" 'Skipped'; continue }
        if ($info.Dv -eq 'P7' -and $doviMissing) { Add-Skip $t "Dolby Vision 7 but $doviMissing unavailable"; continue }
        $isP7 = ($info.Dv -eq 'P7')
        # Dolby Vision 7: at most -MaxDoviTitles hold work files at once (this one waits its turn).
        if ($isP7) {
            $inFlight = @($titleList | Where-Object { $_ -ne $t -and $_.Info -and $_.Info.Dv -eq 'P7' -and
                ($_.State -eq 'prepping' -or $_.State -eq 'ready' -or $_.Finalize -eq 'pending' -or $_.Finalize -eq 'running') }).Count
            if ($inFlight -ge $MaxDoviTitles) { continue }
        }

        [void][IO.Directory]::CreateDirectory($t.TitleDir)
        [void][IO.Directory]::CreateDirectory($t.WorkDir)
        $free = Get-FreeGB $t.TitleDir
        $workFree = Get-FreeGB $t.WorkDir
        $sameDrive = ([IO.Path]::GetPathRoot($t.TitleDir) -eq [IO.Path]::GetPathRoot($t.WorkDir))
        # What it still needs to copy into the work folder (nothing if a complete copy is there).
        $needGB = 0; $workNeed = 0; $workWhy = ''
        if ($isP7) {
            $p81 = Get-WorkFile $t ' - p8.1.mkv'; $p7c = Get-WorkFile $t ' - p7 source.mkv'; $bkd = Get-WorkFile $t ' - baked.mkv'
            if (-not [IO.File]::Exists($p81) -and -not [IO.File]::Exists($p7c) -and -not [IO.File]::Exists($bkd)) { $workNeed = $MinFreeDoviGB; $workWhy = "$MinFreeDoviGB GB (-MinFreeDoviGB) to download and convert or bake Dolby Vision 7" }
        } elseif ($LocalCopy -and -not $t.IsDerived) {
            $srcLen = (Get-Item -LiteralPath $t.File).Length
            $lc = Get-WorkFile $t ' - source.mkv'
            if (-not ([IO.File]::Exists($lc) -and (Get-Item -LiteralPath $lc).Length -eq $srcLen)) {
                $needGB = [Math]::Round($srcLen / 1GB, 1)
                $workNeed = $needGB + 20; $workWhy = "$needGB GB for its local copy + 20"
            }
        }
        $short = ''; $shortKey = ''
        if ($sameDrive) {
            $want = [Math]::Max([double]($MinFreeGB + $needGB), [double]$(if ($isP7) { $workNeed } else { 0 }))
            if ($free -lt $want) { $shortKey = "$($t.Rel)|dest"; $short = "only $free GB free on $dstRoot ($($t.Rel) needs $want GB: -MinFreeGB $MinFreeGB$(if ($workWhy) { "; $workWhy" }))" }
        } else {
            if ($free -lt $MinFreeGB) { $shortKey = "$($t.Rel)|dest"; $short = "only $free GB free on $dstRoot ($($t.Rel) needs -MinFreeGB $MinFreeGB for the encodes)" }
            elseif ($workFree -lt $workNeed) { $shortKey = "$($t.Rel)|work"; $short = "only $workFree GB free on the work drive $workRoot ($($t.Rel) needs $workWhy)" }
        }
        if ($short) {
            $busy = $running.Count -or @($titleList | Where-Object { $_.State -eq 'prepping' -or $_.State -eq 'ready' -or $_.Finalize -eq 'pending' -or $_.Finalize -eq 'running' }).Count
            if (-not $busy) {
                $script:stopDispatch = $true
                Write-Log "$(($short.Substring(0,1)).ToUpper())$($short.Substring(1)), and nothing left running to free space: not starting any more titles." 'Red'
            } elseif ($script:spaceWaitLogged -ne $shortKey) {
                $script:spaceWaitLogged = $shortKey
                Write-Log "$(($short.Substring(0,1)).ToUpper())$($short.Substring(1)): waiting for titles in progress to finish and free space." 'Yellow'
            }
            return $null
        }
        if ($script:spaceWaitLogged) { $script:spaceWaitLogged = ''; Write-Log "Enough space again: starting titles." 'Green' }
        Write-Log ("PREP  {0}  ({1}{2}, {3} GB free{4})  log: {5}" -f $t.Rel, $info.Codec,
            $(if ($info.Dv -ne 'None') { ", DV $($info.Dv)" } elseif ($info.Hdr) { ', HDR' } else { '' }), $free,
            $(if (-not $sameDrive) { ", work drive $workFree GB" } else { '' }), $t.LogPath) 'Cyan'
        return $t
    }
    $null
}

function Test-MoreWork {
    if ($running.Count) { return $true }
    foreach ($t in $titleList) {
        if ($t.State -eq 'ready' -or $t.Finalize -eq 'pending') { return $true }
        if ($t.State -eq 'queued' -and -not $stopDispatch) { return $true }
    }
    $false
}

# ---- whole-batch report: every title under -Source, from what's saved on disk (any run)
function Read-JsonFile([string]$Path) {
    $txt = Read-TitleText $Path
    if ($null -eq $txt) { return $null }
    try { $txt | ConvertFrom-Json } catch { $null }
}

# Crop (<name>.crop.json) and audio (what Add-BluRayAudio reported, kept in final.json) for the reports.
function Get-TitleExtras($t, $fd) {
    $audio = $null; $subs = $null
    if ($fd -and $fd.PSObject.Properties['Audio']) { $audio = $fd.Audio }
    if ($fd -and $fd.PSObject.Properties['Subtitles']) { $subs = $fd.Subtitles }
    $dvBase = if ($t.IsDerived) { $t.ParentBase } else { $t.Base }
    [pscustomobject]@{ Crop = (Read-JsonFile (Join-Path $t.TitleDir "$($t.Base).crop.json")); Audio = $audio; Subtitles = $subs
                       Dovi = (Read-JsonFile (Join-Path $t.TitleDir "$dvBase.dovi.json")); Derived = [bool]$t.IsDerived }
}

# One line on what happened to a Dolby Vision 7 title (from "<name>.dovi.json"), or ''.
function Format-DoviNote($ex) {
    $d = $ex.Dovi
    if (-not $d) { return '' }
    switch ([string]$d.Decision) {
        'convert'           { 'profile 7 converted to 8.1' + $(if ($d.Verdict) { " (inspect: $($d.Verdict))" }) }
        'convert-overshoot' { [string]$d.Note }
        'bake'              { 'profile 7 ' + $(if ($d.Note) { [string]$d.Note } else { 'FEL baked into 8.1' }) }
        'keep-p7'           { if ($ex.Derived) { "1080p SDR copy of a title kept as profile 7 ($($d.Note))" } else { "kept as profile 7 ($($d.Note)); a 1080p SDR copy is made alongside" } }
        default             { '' }
    }
}

# Markdown bullets: video dimensions and crop, audio tracks, audio warnings, subtitles.
function Format-TitleExtras($ex, [string]$pick) {
    $dn = Format-DoviNote $ex
    if ($dn) { "- **Dolby Vision:** $dn" }
    $c = $ex.Crop
    if ($c -and $pick -eq 'p7 original') {
        "- **Video:** source $($c.SourceWidth)x$($c.SourceHeight), kept as is (the profile 7 original, not cropped or encoded)"
        $c = $null
    }
    if ($c) {
        $cropText = if (($c.Top + $c.Bottom + $c.Left + $c.Right) -gt 0) {
            "crop top $($c.Top), bottom $($c.Bottom), left $($c.Left), right $($c.Right)"
        } else { 'no crop' }
        if ($c.PSObject.Properties['Mode'] -and $c.Mode) { $cropText += ", $($c.Mode.ToLower()) crop" }
        $line = "- **Video:** source $($c.SourceWidth)x$($c.SourceHeight), encoded $($c.Width)x$($c.Height) ($cropText$(if ($c.PSObject.Properties['Scaled'] -and $c.Scaled) { ', scaled to fit 1080p, SDR' }))"
        if ($pick -eq 'source') { $line += '; the finished file is the uncropped source' }
        $line
    }
    $a = $ex.Audio
    if ($a) {
        $line = "- **Audio:** $(if ($a.Summary) { $a.Summary } else { 'none reported' })"
        $drops = @($a.Dropped | Where-Object { $_ } | ForEach-Object { "audio $($_.SourceTrack) $($_.Name) ($($_.Reason))" })
        if ($drops.Count) { $line += "; dropped: $($drops -join ', ')" }
        $line
        $warn = @($a.Warnings | Where-Object { $_ -and $_ -notlike 'SUBTITLES TO FIX:*' })
        if ($warn.Count) { "- **Audio warnings:** $($warn -join '; ')" }
    }
    $st = Format-SubtitleNote $ex.Subtitles
    if ($st) { "- **Subtitles:** $st" }
}

# One line on a title's subtitles (from final.json's Subtitles), or ''.
function Format-SubtitleNote($s) {
    if (-not $s) { return '' }
    $files = @($s.Outputs | Where-Object { $_ } | ForEach-Object { "``$($_.File)`` ($($_.Role)$(if ($_.Track -ge 0) { ", track $($_.Track)" }), $($_.Cues) cues)" })
    $text = switch ([string]$s.Status) {
        'None'   { "none ($($s.Message))" }
        'Failed' { "FAILED: $($s.Message)" }
        default  { $files -join ', ' }
    }
    $dups = @($s.Tracks | Where-Object { $_ -and $_.Role -in 'duplicate', 'unknown', 'failed' } | ForEach-Object { "track $($_.Id) $($_.Role) ($($_.Reason))" })
    if ($dups.Count) { $text += "; not used: $($dups -join ', ')" }
    if ($s.OffsetMs) { $text += "; shifted $($s.OffsetMs) ms to match the audio" }
    if ($s.Review) { $text += "; **TO REVIEW** (see the top of this report)" }
    $text
}

# CSV columns for the same (repeated on each of a title's rows).
function Get-ExtrasColumns($ex) {
    $c = $ex.Crop; $a = $ex.Audio
    [ordered]@{
        DolbyVision = (Format-DoviNote $ex)
        SourceWidth = $(if ($c) { $c.SourceWidth }); SourceHeight = $(if ($c) { $c.SourceHeight })
        EncodedWidth = $(if ($c) { $c.Width }); EncodedHeight = $(if ($c) { $c.Height })
        CropTop = $(if ($c) { $c.Top }); CropBottom = $(if ($c) { $c.Bottom }); CropLeft = $(if ($c) { $c.Left }); CropRight = $(if ($c) { $c.Right })
        Audio = $(if ($a) { [string]$a.Summary } else { '' })
        AudioTracks = $(if ($a) { @($a.Tracks | Where-Object { $_ }).Count })
        AudioDropped = $(if ($a) { (@($a.Dropped | Where-Object { $_ } | ForEach-Object { "audio $($_.SourceTrack) $($_.Name) ($($_.Reason))" })) -join '; ' } else { '' })
        AudioSyncMs = $(if ($a) { $a.SyncMs })
        Subtitles = $(if ($ex.Subtitles) { [string]$ex.Subtitles.Status } else { '' })
        SubtitleFiles = $(if ($ex.Subtitles) { (@($ex.Subtitles.Outputs | Where-Object { $_ } | ForEach-Object { $_.File })) -join '; ' } else { '' })
        SubtitleShiftMs = $(if ($ex.Subtitles) { $ex.Subtitles.OffsetMs })
        SubtitleReview = $(if ($ex.Subtitles -and $ex.Subtitles.Review) { [string]$ex.Subtitles.ReviewReason } else { '' })
        AudioWarnings = $(if ($a) { (@($a.Warnings | Where-Object { $_ -and $_ -notlike 'SUBTITLES TO FIX:*' })) -join '; ' } else { '' })
    }
}

# Where a title stands overall. Resolved = nothing more will happen with the current settings.
function Get-TitleOutcome($t) {
    $o = [ordered]@{ Title = $t.Rel; Outcome = ''; Detail = ''; Pick = ''; Final = ''; Rows = @(); Resolved = $false; LogPath = $t.LogPath; Extras = $null }
    $fd = Read-JsonFile $t.FinalJson
    $o.Extras = Get-TitleExtras $t $fd
    $rj = Read-JsonFile (Join-Path $t.TitleDir "$($t.Base).results.json")
    if ($fd -and $fd.State -eq 'done') {
        $o.Outcome = switch ([string]$fd.Variant) { 'source' { 'Finished with the source' } 'p7 original' { 'Kept as Dolby Vision 7' } 'manual' { 'Finished by hand' } default { 'Finished' } }
        $o.Pick = [string]$fd.Variant; $o.Final = [string]$fd.Final; $o.Rows = @($fd.Variants); $o.Resolved = $true
    } else {
        if ($rj) { $o.Rows = @($rj.Variants) }
        if ($fd) { $o.Outcome = 'Not finished'; $o.Detail = "finishing stopped at: $($fd.State)" }
        elseif ($t.Resolved) { $o.Outcome = $t.Resolved; $o.Detail = $t.Reason; $o.Resolved = $true }
        else {
            switch ($t.State) {
                'queued'   { $o.Outcome = 'Not started' }
                'prepping' { $o.Outcome = 'Interrupted' }
                'ready'    { $o.Outcome = 'Interrupted' }
                'failed'   { $o.Outcome = 'Failed'; $o.Detail = $t.Reason }
                'skipped'  { $o.Outcome = 'Skipped'; $o.Detail = $t.Reason }
                default    { $o.Outcome = 'Not finished'; $o.Detail = $t.Reason }
            }
        }
    }
    $o.Rows = @($o.Rows | Where-Object { $_ })
    if ($o.Rows.Count -and -not $SkipVmaf) {
        [void](Set-Suggestion -Rows $o.Rows -MinMean $MinMean -MinP1 $MinP1 -MinMin $MinMin -MaxPct $MaxPct -TargetPct $TargetPct -TopMean $TopMean -TopP1 $TopP1 -TopMin $TopMin)
        if ($o.Pick) { foreach ($r in $o.Rows) { $r.Suggested = ($r.Name -eq $o.Pick) } }
        if ($o.Outcome -eq 'No variant passed') { $o.Detail = "original kept; closest: $(Get-ClosestMiss $o.Rows)" }
    }
    [pscustomobject]$o
}

# _encode-batch_all.md / .csv in Dest: every title found under -Source, all runs. Only written
# when the whole batch is complete (every title finished, or settled: nothing passed, skipped).
function Write-BatchReport([string]$Dir, $Titles, [bool]$Touched) {
    $outs = @($Titles | ForEach-Object { Get-TitleOutcome $_ })
    $open = @($outs | Where-Object { -not $_.Resolved })
    $mdAll = Join-Path $Dir '_encode-batch_all.md'
    if ($open.Count) {
        if ($Touched) {
            Write-Log ("Folder report for {0} not written yet: {1} of {2} title(s) still to do ({3})." -f $Dir, $open.Count, $outs.Count,
                ((@($open | Group-Object Outcome | ForEach-Object { "$($_.Count) $($_.Name.ToLower())" })) -join ', '))
        }
        return
    }
    # nothing new in this folder (or it's finished and bundled, and you've deleted the report)
    if (-not $Touched -and ([IO.File]::Exists($mdAll) -or [IO.File]::Exists((Join-Path $Dir $logsZipName)))) { return }
    $srcGB = 0.0; $finGB = 0.0; $nSized = 0
    foreach ($o in $outs) {
        if ($o.Outcome -notlike 'Finished*') { continue }
        $ref = @($o.Rows | Where-Object { $_.Pct -gt 0 -and $_.VideoGB -gt 0 } | Select-Object -First 1)
        if (-not $ref.Count) { continue }
        $s = $ref[0].VideoGB / $ref[0].Pct * 100
        $f = if ($o.Pick -eq 'source') { $s } else { @($o.Rows | Where-Object { $_.Name -eq $o.Pick } | ForEach-Object { $_.VideoGB })[0] }
        if ($null -eq $f) { continue }
        $srcGB += $s; $finGB += $f; $nSized++
    }
    $count = { param($name) @($outs | Where-Object { $_.Outcome -eq $name }).Count }
    $md = New-Object System.Collections.Generic.List[string]
    $md.Add('# Encode-Batch: all titles in this folder')
    $md.Add('')
    $md.Add("- **Source:** ``$(Split-Path -Parent ([string]@($Titles)[0].File))``")
    $md.Add("- **Dest:** ``$Dir``")
    $md.Add("- **Updated:** $(Get-Date -Format 'yyyy-MM-dd HH:mm') (run $runId)")
    $md.Add("- **Mode:** $(if ($fixedMode) { 'fixed variants' } else { "ladder search ($(($specs | ForEach-Object { $_.Name }) -join ', '))" })")
    $md.Add("- **Bar:** mean >= $MinMean, p1 >= $MinP1, min >= $MinMin, video <= $MaxPct% of the source's; target $TargetPct%; top bar mean >= $TopMean, p1 >= $TopP1, min >= $TopMin.")
    $md.Add(("- **Titles:** {0} total: {1} finished, {2} finished with the source, {3} kept as Dolby Vision 7, {4} nothing passed (original kept), {5} skipped{6}" -f
        $outs.Count, (& $count 'Finished'), (& $count 'Finished with the source'), (& $count 'Kept as Dolby Vision 7'), (& $count 'No variant passed'), (& $count 'Skipped'),
        $(if (& $count 'Finished by hand') { ", $(& $count 'Finished by hand') finished by hand" })))
    if ($nSized) {
        $md.Add(("- **Video:** {0} finished title(s): sources {1:N1} GB -> {2:N1} GB ({3:N0}% of the source, {4:N1} GB saved)" -f
            $nSized, $srcGB, $finGB, (100 * $finGB / [Math]::Max([double]0.001, $srcGB)), ($srcGB - $finGB)))
    }
    $withSubs = @($outs | Where-Object { $_.Extras.Subtitles })
    if ($withSubs.Count) {
        $md.Add(("- **Subtitles:** {0} title(s): {1} done, {2} to review, {3} without English subtitles" -f $withSubs.Count,
            @($withSubs | Where-Object { $_.Extras.Subtitles.Status -eq 'Done' }).Count, @($withSubs | Where-Object { $_.Extras.Subtitles.Review }).Count,
            @($withSubs | Where-Object { $_.Extras.Subtitles.Status -eq 'None' }).Count))
    }
    $toReview = @($withSubs | Where-Object { $_.Extras.Subtitles.Review } | Sort-Object Title)
    if ($toReview.Count) {
        $md.Add('')
        $md.Add("## SUBTITLES TO REVIEW ($($toReview.Count))")
        $md.Add('')
        $md.Add('> **Action needed.** These titles'' subtitle tracks couldn''t be told apart with confidence (or failed). The best guess')
        $md.Add('> is in place next to the video. Every English track''s .srt (shifted like the finished file) is in the review folder,')
        $md.Add('> named with its track number and guessed role: copy the right ones over `<name>.en.srt`, `<name>.en.forced.default.srt`')
        $md.Add('> or `<name>.en.Commentary1.srt` (delete any that shouldn''t be there), then delete the review folder.')
        $md.Add('> A Dolby Vision 7 title and its 1080p copy are OCR''d from the same source, so they usually both need the same fix.')
        $md.Add('')
        foreach ($o in $toReview) {
            $sx = $o.Extras.Subtitles
            $md.Add("- ``$($o.Title)``: $($sx.ReviewReason)")
            $guess = @($sx.Outputs | Where-Object { $_ } | ForEach-Object { "$($_.Role) = track $($_.Track)" })
            if ($guess.Count) { $md.Add("  - best guess: $($guess -join ', ')") }
            if ($sx.ReviewDir) { $md.Add("  - every track: ``$($sx.ReviewDir)``") }
        }
    }
    $csv = New-Object System.Collections.Generic.List[object]
    foreach ($o in @($outs | Sort-Object Title)) {
        $md.Add('')
        $md.Add("## $($o.Title)")
        $md.Add('')
        $line = switch -Wildcard ($o.Outcome) {
            'Finished'                 { "Finished: $($o.Pick) -> ``$($o.Final)``" }
            'Finished with the source' { "Finished with the source (no variant passed) -> ``$($o.Final)``" }
            'Finished by hand'         { "Finished by hand (marked with -MarkFinished) -> ``$($o.Final)``" }
            'Kept as Dolby Vision 7'   { "Kept as Dolby Vision 7 (audio only) -> ``$($o.Final)``" }
            default                    { "$($o.Outcome)$(if ($o.Detail) { ": $($o.Detail)" })" }
        }
        $md.Add("$line. Log: ``$($o.LogPath)``")
        $extra = @(Format-TitleExtras $o.Extras $o.Pick)
        if ($extra.Count) { $md.Add(''); foreach ($x in $extra) { $md.Add($x) } }
        $cols = Get-ExtrasColumns $o.Extras
        if ($o.Rows.Count) {
            $md.Add('')
            Format-VariantTable $o.Rows | ForEach-Object { $md.Add($_) }
            foreach ($v in $o.Rows) {
                $row = [ordered]@{
                    Title = $o.Title; Outcome = $o.Outcome; Pick = $o.Pick; FinalFile = $o.Final; Variant = $v.Name
                    Picked = [bool]$v.Suggested; Pass = [bool]$v.Pass; Notes = $(if ($v.PSObject.Properties['Why']) { $v.Why } else { '' })
                    Mean = $v.Mean; P1 = $v.P1; Min = $v.Min; VideoGB = $v.VideoGB; PctOfSource = $v.Pct; Mbps = $v.Mbps; Model = $v.Model
                }
                foreach ($k in $cols.Keys) { $row[$k] = $cols[$k] }
                $csv.Add([pscustomobject]$row)
            }
        } else {
            $row = [ordered]@{
                Title = $o.Title; Outcome = $o.Outcome; Pick = $o.Pick; FinalFile = $o.Final; Variant = ''; Picked = $false; Pass = $false
                Notes = $o.Detail; Mean = $null; P1 = $null; Min = $null; VideoGB = $null; PctOfSource = $null; Mbps = $null; Model = ''
            }
            foreach ($k in $cols.Keys) { $row[$k] = $cols[$k] }
            $csv.Add([pscustomobject]$row)
        }
    }
    [IO.File]::WriteAllLines($mdAll, $md, $script:Utf8)
    $csv | Export-Csv -LiteralPath (Join-Path $Dir '_encode-batch_all.csv') -NoTypeInformation -Encoding UTF8
    Write-Log "Folder complete: $mdAll (and _encode-batch_all.csv)" 'Cyan'
}

# Report groups: titles by destination folder (a season, a movie with its editions; a 1080p copy
# sits with its parent). Touched = something happened to one of them this run (not just "already
# finished" or "not started"), so this run's log lines are written there.
function Get-ReportGroups {
    foreach ($g in @($titleList | Group-Object TitleDir)) {
        $ts = @($g.Group)
        $touched = @($ts | Where-Object {
            -not ($_.State -eq 'queued' -or ($_.State -eq 'skipped' -and $_.Reason -match '^(finished:|ladder search already finished|all variants already finished)'))
        }).Count -gt 0
        [pscustomobject]@{ Dir = [string]$g.Name; Titles = $ts; Touched = $touched; Rels = @($ts | ForEach-Object { $_.Rel }) }
    }
}

# This run's lines for one folder, from the full run log in Dest: the start-up lines, the lines
# about its titles or its folder, and general lines that name no title at all.
function Write-FolderRunLog($grp, $allRels, $allDirs) {
    $full = Join-Path $dstRoot "_encode-batch_$runId.log"
    $dst = Join-Path $grp.Dir "_encode-batch_$runId.log"
    if ($dst -eq $full -or -not [IO.File]::Exists($full)) { return }
    # (shared read: the run log is still being written to while the run goes on)
    $fs = New-Object IO.FileStream($full, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    $sr = New-Object IO.StreamReader($fs, $script:Utf8)
    try { $lines = $sr.ReadToEnd() -split "`r?`n" } finally { $sr.Dispose() }
    if ($lines.Count -and $lines[-1] -eq '') { $lines = @($lines | Select-Object -First ($lines.Count - 1)) }
    $out = New-Object System.Collections.Generic.List[string]
    # Other folders, by path (not Dest itself: every path is under it)
    $otherDirs = @($allDirs | Where-Object { $_ -ne $grp.Dir -and $_ -ne $dstRoot } | ForEach-Object { [regex]::Escape($_) + '([\\/:]|$)' })
    $myDir = [regex]::Escape($grp.Dir) + '([\\/:]|$)'
    foreach ($l in $lines) {
        $mine = ($grp.Dir -ne $dstRoot) -and ($l -match $myDir)
        if (-not $mine) { foreach ($r in $grp.Rels) { if ($l.Contains($r)) { $mine = $true; break } } }
        if (-not $mine) {
            $other = $false
            foreach ($r in $allRels) { if ($l.Contains($r)) { $other = $true; break } }
            if (-not $other) { foreach ($d in $otherDirs) { if ($l -match $d) { $other = $true; break } } }
            if ($other) { continue }
        }
        $out.Add($l)
    }
    [IO.File]::WriteAllLines($dst, $out, $script:Utf8)
}

# Dolby Vision 7 titles kept as profile 7 by an earlier run: bring back their 1080p copies.
foreach ($t in $titleList.ToArray()) {
    $o = Read-JsonFile (Join-Path $t.TitleDir "$($t.Base).dovi.json")
    if ($o -and $o.Decision -eq 'keep-p7') { [void](Add-DerivedTitle $t) }
}

# -ReportsOnly: each finished folder's report, and its files bundled; then stop.
if ($ReportsOnly) {
    $made = 0; $left = 0; $missing = 0
    foreach ($grp in @(Get-ReportGroups)) {
        if (-not [IO.Directory]::Exists($grp.Dir)) { $missing++; continue }
        $open = @($grp.Titles | Where-Object { $fd = Read-JsonFile $_.FinalJson; -not ($fd -and $fd.State -eq 'done') })
        if ($open.Count -and $MarkFinished) {
            foreach ($t in $open) {
                $fin = Join-Path $grp.Dir "$($t.Base).mkv"
                if (-not [IO.File]::Exists($fin)) { continue }
                $rj = Read-JsonFile (Join-Path $t.TitleDir "$($t.Base).results.json")
                $doc = [ordered]@{
                    Title = $t.Rel; Source = $t.File; Variant = 'manual'; Final = $fin; State = 'done'
                    Note = 'finished by hand (-MarkFinished)'; Time = (Get-Date).ToString('s')
                    Variants = $(if ($rj -and $rj.Variants) { @($rj.Variants) } else { @() })
                }
                [IO.File]::WriteAllText($t.FinalJson, ($doc | ConvertTo-Json -Depth 6), $script:Utf8)
                Write-Log ("MARKED {0}: finished by hand ({1})" -f $t.Rel, $fin) 'Cyan'
            }
            $open = @($grp.Titles | Where-Object { $fd = Read-JsonFile $_.FinalJson; -not ($fd -and $fd.State -eq 'done') })
        }
        if ($open.Count) {
            $left++
            Write-Log ("REPORT {0}: {1} of {2} title(s) not finished there ({3}); left alone{4}" -f $grp.Dir, $open.Count, @($grp.Titles).Count, (($open | ForEach-Object { $_.Base }) -join '; '),
                $(if (-not $MarkFinished) { ' (add -MarkFinished to count ones you finished by hand)' } else { ' (no "<name>.mkv" in the folder for those)' })) 'DarkYellow'
            continue
        }
        try {
            Write-BatchReport $grp.Dir $grp.Titles $true
            Compress-FolderLogs $grp.Dir $grp.Titles
            $made++
        } catch { Write-Log "Couldn't write the report for $($grp.Dir): $($_.Exception.Message)" 'Yellow' }
    }
    Write-Log ("Reports only: {0} folder report(s) written; {1} folder(s) with titles not finished left alone; {2} source folder(s) with no folder in Dest" -f $made, $left, $missing) 'Cyan'
    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    $tmpParent = Split-Path -Parent $tempDir
    if ([IO.Directory]::Exists($tmpParent) -and -not @([IO.Directory]::GetFileSystemEntries($tmpParent)).Count) { Remove-Item -LiteralPath $tmpParent -Force -ErrorAction SilentlyContinue }
    if ($script:PushedLocation) { Pop-Location -ErrorAction SilentlyContinue }
    return
}

# A folder whose logs were bundled into "encode logs.zip" (every title finished) but that now
# has a title to do (e.g. a new one in the source): put its files back, so this run works with
# them as usual; it's bundled again once the folder is finished. Finished folders are left
# zipped (their titles are read from the zip and skipped).
foreach ($grp in @($titleList | Group-Object TitleDir)) {
    $zip = Join-Path $grp.Name $logsZipName
    if (-not [IO.File]::Exists($zip)) { continue }
    $open = @($grp.Group | Where-Object { $fd = Read-JsonFile $_.FinalJson; -not ($fd -and $fd.State -eq 'done') })
    if (-not $open.Count) { continue }
    try {
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        $in = [IO.Compression.ZipFile]::OpenRead($zip)
        $n = 0
        try {
            foreach ($e in $in.Entries) {
                $dst = Join-Path $grp.Name $e.FullName
                if ($e.FullName -match '[\\/]' -or [IO.File]::Exists($dst)) { continue }
                [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dst); $n++
            }
        } finally { $in.Dispose() }
        Remove-Item -LiteralPath $zip -Force -ErrorAction Stop
        $logsZipCache.Remove($grp.Name)
        Write-Log ("UNZIP {0}: {1} file(s) put back from {2} ({3} title(s) to do: {4})" -f $grp.Name, $n, $logsZipName, $open.Count, (($open | ForEach-Object { $_.Base }) -join '; ')) 'Cyan'
    } catch {
        Write-Log "Couldn't put back the files from ${zip}: $($_.Exception.Message)" 'Yellow'
    }
}

[IO.File]::WriteAllText($lockPath, (@{ Pid = $PID; Started = (Get-Process -Id $PID).StartTime.ToString('o'); RunId = $runId } | ConvertTo-Json -Compress))
try {
    while (Test-MoreWork) {

        # ---- collect finished jobs
        foreach ($id in @($running.Keys)) {
            $r = $running[$id]
            if ($r.Job.State -notin 'Completed', 'Failed', 'Stopped') { continue }
            $jobErr = $null
            $out = @(Receive-Job -Job $r.Job -ErrorAction SilentlyContinue -ErrorVariable jobErr)
            Remove-Job -Job $r.Job -Force
            $running.Remove($id)
            $res = $null
            $resLine = $out | Where-Object { $_ -is [string] -and $_.StartsWith('EB_RESULT:') } | Select-Object -Last 1
            if ($resLine) { try { $res = $resLine.Substring(10) | ConvertFrom-Json } catch { } }
            $why = if ($jobErr) { ($jobErr | Select-Object -First 1).ToString() } else { "job ended in state $($r.Job.State) without a result" }
            $t = $r.Title

            if ($r.Kind -eq 'prep') {
                Write-Progress -Id (99 - $r.Slot) -Activity "Preparing $($t.Rel)" -Completed
                if (-not $res) { $res = [pscustomobject]@{ Status = 'Failed'; Reason = $why } }
                if ($res.Status -eq 'KeepP7') {
                    # Kept as Dolby Vision 7: finish the copy as "- 2160p" (audio only) and add the 1080p SDR title.
                    $d = Add-DerivedTitle $t
                    Request-FinalizeP7 $t ([string]$res.P7Copy) ([string]$res.Reason)
                    $t.State = 'done'; $t.Reason = $res.Reason
                    $doviNotes.Add([pscustomobject]@{ Title = $t.Rel; Note = "kept as profile 7 ($($res.Reason)): finished as $($t.Base) - 2160p.mkv (audio only), plus a 1080p SDR copy" })
                    $results.Add([pscustomobject]@{ Title = $t.Rel; Status = 'Kept as Dolby Vision 7'; Reason = "$($res.Reason); finishing as $($t.Base) - 2160p.mkv, 1080p SDR copy queued"
                                                    Suggested = $null; Variants = @(); Seconds = [int]((Get-Date) - $t.Start).TotalSeconds; LogPath = $t.LogPath })
                    Write-Log "KEEP P7 $($t.Rel): $($res.Reason). Finishing it as '$($t.Base) - 2160p.mkv' (audio only); added $($d.Rel) (1080p SDR copy)" 'Yellow'
                    continue
                }
                if ($res.PSObject.Properties['DoviNote'] -and $res.DoviNote) {
                    $doviNotes.Add([pscustomobject]@{ Title = $t.Rel; Note = [string]$res.DoviNote })
                    Write-Log "DOVI  $($t.Rel): $($res.DoviNote)" 'Yellow'
                }
                if ($res.Status -eq 'Ready' -and $t.IsDerived -and $res.PSObject.Properties['RefWidth']) { $t.Info.Width = [int]$res.RefWidth; $t.Info.Height = [int]$res.RefHeight }
                if ($res.Status -ne 'Ready') {
                    Remove-LocalCopy $t "prep $($res.Status.ToLower())"
                    $t.State = $(if ($res.Status -eq 'Skipped') { 'skipped' } else { 'failed' }); $t.Reason = $res.Reason
                    $results.Add([pscustomobject]@{ Title = $t.Rel; Status = $res.Status; Reason = $res.Reason; Suggested = $null; Variants = @()
                                                    Seconds = [int]((Get-Date) - $t.Start).TotalSeconds; LogPath = $t.LogPath })
                    Write-Log "TITLE $($t.Rel): $($res.Status) - $($res.Reason)" $(if ($res.Status -eq 'Skipped') { 'DarkYellow' } else { 'Red' })
                    continue
                }
                $t.Prep = $res
                $tasks = @()
                for ($i = 0; $i -lt $specs.Count; $i++) {
                    $spec = $specs[$i]
                    $fin = Get-FinishedRow $t $spec
                    $state = 'pending'; $row = $fin
                    if ($fin) { $state = 'done' }
                    elseif (-not $SkipVmaf -and [IO.File]::Exists((Join-Path (Join-Path $t.TitleDir $spec.Name) "$($t.Base).mkv"))) {
                        $state = 'encoded'; $row = New-Row $spec (Join-Path (Join-Path $t.TitleDir $spec.Name) "$($t.Base).mkv")   # encode kept from an earlier run
                    } elseif (-not $fixedMode) { continue }   # ladder: only rungs an earlier run already started
                    $tasks += [pscustomobject]@{ Spec = $spec; Rung = $i; Index = $tasks.Count + 1; State = $state; Row = $row }
                }
                $t.Tasks = $tasks
                if (-not $fixedMode -and $tasks.Count) { $t.StartRungs = @(); $t.Seeded = $folderSeed.ContainsKey($t.Folder) }   # resume the search from what's on disk
                $t.State = 'ready'
                $todo = @($tasks | Where-Object { $_.State -eq 'pending' }).Count
                $toScore = @($tasks | Where-Object { $_.State -eq 'encoded' }).Count
                $reused = @($tasks | Where-Object { $_.State -eq 'done' }).Count
                if ($fixedMode) {
                    Write-Log ("READY {0}: crop {1}x{2}, {3} of {4} variants to encode{5}" -f $t.Rel, $res.Crop.Width, $res.Crop.Height, $todo, $tasks.Count,
                        $(if ($toScore) { ", $toScore already encoded to score" } else { '' })) 'Cyan'
                } else {
                    Write-Log ("READY {0}: crop {1}x{2}{3}" -f $t.Rel, $res.Crop.Width, $res.Crop.Height,
                        $(if ($tasks.Count) { ", resuming: $reused rung(s) finished, $toScore to score" } else { '' })) 'Cyan'
                }
                if (Test-TitleFinished $t) { Complete-Title $t }
            } elseif ($r.Kind -eq 'finalize') {
                Write-Progress -Id 21 -Activity 'finish' -Completed
                if (-not $res) { $res = [pscustomobject]@{ Status = 'Failed'; Error = $why; FreedGB = 0; Deleted = 0; Final = $t.FinalDoc.Final } }
                $t.Finalize = $res.Status
                if ($res.Status -eq 'Done') { $zipDirs[$t.TitleDir] = $true }
                $finished.Add([pscustomobject]@{ Title = $t.Rel; Variant = $t.FinalDoc.Variant; Status = $res.Status; Final = $res.Final; FreedGB = $res.FreedGB; Error = $res.Error
                                                 Audio = [string]$res.Audio; AudioWarnings = @($res.AudioWarnings | Where-Object { $_ })
                                                 SubtitlesReview = [bool]($res.PSObject.Properties['SubtitlesReview'] -and $res.SubtitlesReview)
                                                 KeptForAudio = $(if ($res.PSObject.Properties['KeptForAudio']) { [string]$res.KeptForAudio } else { '' }) })
                if ($res.Status -eq 'Done') {
                    Write-Log ("FINISHED {0}: {1} -> {2}{3}" -f $t.Rel, $t.FinalDoc.Variant, $res.Final,
                        $(if ($res.Deleted) { ", other variants deleted ($($res.Deleted) file(s), $($res.FreedGB) GB)" } else { '' })) 'Green'
                    if ($res.PSObject.Properties['SubtitlesReview'] -and $res.SubtitlesReview) {
                        Write-Log ("SUBTITLES TO REVIEW {0}: subtitles {1}; see the folder's _encode-batch_all.md" -f $t.Rel, $(if ($res.Subtitles -eq 'Failed') { 'failed' } else { 'unsure (best guess written)' })) 'Yellow'
                    }
                } else {
                    Write-Log ("FINISH FAILED {0}: {1} (variants kept; see {2})" -f $t.Rel, $res.Error, $t.LogPath) 'Red'
                }
                continue
            } elseif ($r.Kind -eq 'encode') {
                $slots[$r.Slot] = $null
                Write-Progress -Id ($r.Slot + 1) -Activity 'encode' -Completed
                if (-not $res) { $res = New-Row $r.Task.Spec ''; $res.Error = $why }
                $r.Task.Row = $res
                $r.Task.State = $(if ($res.Status -eq 'Encoded') { 'encoded' } else { 'done' })
                $msg = "ENCODED [{0}] {1} :: {2}: {3}" -f ($r.Slot + 1), $t.Rel, $res.Name, $res.Status
                if ($null -ne $res.EncodeSec) { $msg += " in $([TimeSpan]::FromSeconds([int]$res.EncodeSec))" }
                if ($res.Error) { $msg += " - $($res.Error)" }
                Write-Log $msg $(if ($res.Status -eq 'Failed') { 'Red' } else { 'Green' })
            } else {
                $vmafSlots[$r.Slot] = $null
                Write-Progress -Id ($r.Slot + 11) -Activity 'vmaf' -Completed
                if (-not $res) { $res = New-Row $r.Task.Spec ''; $res.Error = $why }
                if ($r.Task.Row -and $null -ne $r.Task.Row.EncodeSec) { $res.EncodeSec = $r.Task.Row.EncodeSec }
                $r.Task.Row = $res; $r.Task.State = 'done'
                $msg = "SCORED [V{0}] {1} :: {2}: {3}" -f ($r.Slot + 1), $t.Rel, $res.Name, $res.Status
                if ($null -ne $res.Mean) { $msg += (", VMAF {0:0.00}/{1:0.00}/{2:0.00}, {3} GB" -f $res.Mean, $res.P1, $res.Min, $res.VideoGB) }
                if ($res.Error) { $msg += " - $($res.Error)" }
                Write-Log $msg $(if ($res.Status -eq 'Done') { 'Green' } else { 'Red' })
            }
            if ($t.State -eq 'ready' -and (Test-TitleFinished $t)) { Complete-Title $t }
        }

        Invoke-SubtitleBundles

        # ---- hand encodes to free encoder slots, oldest title first (in ladder mode a title
        #      waiting on VMAF to choose its next rung has nothing to hand out; the slot moves on)
        $free = [Array]::IndexOf($slots, $null)
        $idleSlot = $false
        while ($free -ge 0) {
            $next = $null
            foreach ($t in $titleList) {
                if ($t.State -ne 'ready') { continue }
                $next = Get-NextTask $t
                if ($next) { break }
            }
            if (-not $next) { $idleSlot = $true; break }
            Start-Variant $t $next $free 'encode'
            $free = [Array]::IndexOf($slots, $null)
        }

        # ---- hand finished encodes to free VMAF slots, oldest first
        $free = [Array]::IndexOf($vmafSlots, $null)
        while ($free -ge 0) {
            $next = $null
            foreach ($t in $titleList) {
                if ($t.State -ne 'ready') { continue }
                $next = $t.Tasks | Where-Object { $_.State -eq 'encoded' } | Select-Object -First 1
                if ($next) { break }
            }
            if (-not $next) { break }
            Start-Variant $t $next $free 'vmaf'
            $free = [Array]::IndexOf($vmafSlots, $null)
        }

        # ---- finish titles (audio, move up, delete the rest), one at a time, oldest first
        if (-not @($running.Values | Where-Object { $_.Kind -eq 'finalize' }).Count) {
            $ft = @($titleList | Where-Object { Test-FinalizeReady $_ } | Select-Object -First 1)
            if ($ft.Count) { Start-Finalize $ft[0] }
        }

        # ---- prepare the next title, one at a time: when an encoder slot found nothing to do, or
        #      when no prepared title has an encode waiting (keeps one ready ahead). Get-NextPrepTitle
        #      also caps titles in progress at -Threads + 2.
        $prepRunning = @($running.Values | Where-Object { $_.Kind -eq 'prep' }).Count
        $waiting = 0
        foreach ($t in $titleList) {
            if ($t.State -ne 'ready') { continue }
            if ((-not $fixedMode -and $null -eq $t.StartRungs -and -not (Get-WaitingOn $t)) -or @($t.Tasks | Where-Object { $_.State -eq 'pending' }).Count) { $waiting++ }
        }
        if (-not $prepRunning -and -not $stopDispatch -and ($idleSlot -or -not $waiting)) {
            $t = Get-NextPrepTitle
            if ($t) { Start-Prep $t }
        } elseif ($prepRunning -and $prepRunning -lt $DoviThreads -and -not $stopDispatch -and
                  -not @($running.Values | Where-Object { $_.Kind -eq 'prep' -and -not ($_.Title.Info -and $_.Title.Info.Dv -eq 'P7') }).Count) {
            # -DoviThreads: every running prep is a (long) Dolby Vision 7 one: the next Dolby
            # Vision 7 title alongside, whatever the encoders are doing (it's hours of work).
            $t = Get-NextPrepTitle -DoviOnly
            if ($t) { Start-Prep $t }
        }

        # A Dolby Vision 7 prep waiting for room to convert, with nothing else running that could
        # ever free it (checked after handing out work, so a title between encodes isn't missed): give up on that title instead of waiting forever.
        # (with -DoviThreads: when everything running is a prep waiting for space, all of them)
        $pr = @($running.Values | Where-Object { $_.Kind -eq 'prep' })
        $prWait = @($pr | Where-Object {
            $st = $null
            try { if ([IO.File]::Exists($_.StatusFile)) { $st = [IO.File]::ReadAllText($_.StatusFile) | ConvertFrom-Json } } catch { }
            $st -and $st.Step -like 'waiting for space*' })
        if ($prWait.Count -and $running.Count -eq $prWait.Count -and -not @($titleList | Where-Object { Test-FinalizeReady $_ }).Count) {
          foreach ($pw in $prWait) {
            $st = $null
            try { $st = [IO.File]::ReadAllText($pw.StatusFile) | ConvertFrom-Json } catch { $st = [pscustomobject]@{ Step = 'waiting for space' } }
            if ($st) {
                $t = $pw.Title
                Stop-Job -Job $pw.Job -ErrorAction SilentlyContinue; Remove-Job -Job $pw.Job -Force -ErrorAction SilentlyContinue
                $running.Remove($pw.Job.Id)
                Write-Progress -Id (99 - $pw.Slot) -Activity "Preparing $($t.Rel)" -Completed
                $t.State = 'failed'; $t.Reason = "not enough space on the work drive to convert, and nothing left running to free any ($($st.Step)); the local copy is kept"
                Add-LogText $t.LogPath ("{0:yyyy-MM-dd HH:mm:ss}  PREP: Failed - {1}`r`n" -f (Get-Date), $t.Reason)
                $results.Add([pscustomobject]@{ Title = $t.Rel; Status = 'Failed'; Reason = $t.Reason; Suggested = $null; Variants = @()
                                                Seconds = [int]((Get-Date) - $t.Start).TotalSeconds; LogPath = $t.LogPath })
                Write-Log "TITLE $($t.Rel): Failed - $($t.Reason)" 'Red'
            }
          }
        }

        # ---- progress display: one bar per encoder slot, one for prep
        foreach ($r in $running.Values) {
            $st = $null
            try { if ([IO.File]::Exists($r.StatusFile)) { $st = [IO.File]::ReadAllText($r.StatusFile) | ConvertFrom-Json } } catch { }
            $elapsed = ((Get-Date) - $r.Start).ToString('hh\:mm\:ss')
            $text = "starting  [$elapsed]"; $pct = -1
            if ($st) {
                $text = $st.Step
                if ($st.PSObject.Properties['Pct'] -and $null -ne $st.Pct) {
                    $pct = [int][Math]::Min([double]100, [Math]::Max([double]0, [double]$st.Pct))
                    $text += " $($st.Pct)% - $($st.Detail)"
                }
                $text += "  [$elapsed]"
            }
            if ($r.Kind -eq 'finalize') {
                Write-Progress -Id 21 -Activity ("FINISH {0} :: {1}" -f $r.Title.Rel, $r.Title.FinalDoc.Variant) -Status $text -PercentComplete -1
            } elseif ($r.Kind -eq 'prep') {
                Write-Progress -Id (99 - $r.Slot) -Activity "Preparing $($r.Title.Rel)" -Status $text -PercentComplete $pct
            } else {
                $pid0 = if ($r.Kind -eq 'encode') { $r.Slot + 1 } else { $r.Slot + 11 }
                Write-Progress -Id $pid0 -Activity ("{0} {1} :: {2} ({3})" -f $r.Label.Trim(), $r.Title.Rel, $r.Task.Spec.Name, (Get-TaskLabel $r.Title $r.Task)) -Status $text -PercentComplete $pct
            }
        }
        Start-Sleep -Seconds 2
    }
    Invoke-SubtitleBundles
} finally {
    Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
    # Ctrl+C or an error: stop workers and anything they launched on the Windows side.
    foreach ($r in @($running.Values)) {
        try {
            $st = [IO.File]::ReadAllText($r.StatusFile) | ConvertFrom-Json
            if ($st.Pid) {
                $p = Get-Process -Id $st.Pid -ErrorAction SilentlyContinue
                if ($p -and $p.Id -ne $PID -and $p.ProcessName -match '^(NVEncC64|NVEncC|wsl|powershell|pwsh|dovi_tool|mkvmerge)$') { Stop-Process -Id $st.Pid -Force -ErrorAction SilentlyContinue }
                # (a bake's cmd.exe pipe: ffmpeg | dovi_tool, or vspipe | NVEncC; the whole tree)
                elseif ($p -and $p.ProcessName -eq 'cmd') { & taskkill.exe /PID $st.Pid /T /F 2>&1 | Out-Null }
            }
        } catch { }
        Stop-Job -Job $r.Job -ErrorAction SilentlyContinue
        Remove-Job -Job $r.Job -Force -ErrorAction SilentlyContinue
        $what = if ($r.Kind -eq 'prep') { 'prep' } elseif ($r.Kind -eq 'finalize') { 'finishing (resumes next run)' } else { "$($r.Task.Spec.Name) ($($r.Kind))" }
        Write-Log "ABORTED $($r.Title.Rel) :: $what (partial encodes are redone next run)" 'Red'
    }

    # ---------------------------------------------------------------- summary
    # Each folder's complete report once every title in it is settled, and this run's log lines
    # for each folder that had something happen. The full run log stays in Dest.
    $elapsed = (Get-Date) - $started
    $groups = @(Get-ReportGroups)
    $allRels = @($titleList | ForEach-Object { $_.Rel })
    foreach ($grp in $groups) {
        if ($reportedEarly.ContainsKey($grp.Dir)) { continue }   # written when the folder finished
        try { Write-BatchReport $grp.Dir $grp.Titles $grp.Touched } catch { Write-Log "Couldn't write the folder report for $($grp.Dir): $($_.Exception.Message)" 'Yellow' }
    }
    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    $tmpParent = Split-Path -Parent $tempDir
    if ([IO.Directory]::Exists($tmpParent) -and -not (Get-ChildItem -LiteralPath $tmpParent -Force)) { Remove-Item -LiteralPath $tmpParent -Force -ErrorAction SilentlyContinue }
    $touchedDirs = @($groups | Where-Object { $_.Touched } | ForEach-Object { $_.Dir })
    $subReview = @($finished | Where-Object { $_.SubtitlesReview })
    $keptAudio = @($finished | Where-Object { $_.KeptForAudio })
    if ($keptAudio.Count) {
        Write-Log ("-NoAudio: {0} title(s) finished without audio; their local copies were kept for adding it by hand (delete them after):" -f $keptAudio.Count) 'Yellow'
        foreach ($k in $keptAudio) { Write-Log ("  {0}: Add-BluRayAudio -Source `"{1}`" -Dest `"{2}`" -Replace" -f $k.Title, $k.KeptForAudio, $k.Final) 'Yellow' }
    }
    if ($subReview.Count) { Write-Log ("SUBTITLES TO REVIEW ({0}): {1} (listed at the top of each folder's _encode-batch_all.md)" -f $subReview.Count, (($subReview | ForEach-Object { $_.Title }) -join '; ')) 'Yellow' }
    Write-Log ("Finished in {0}. Folder logs: {1}" -f $elapsed.ToString('hh\:mm\:ss'), $(if ($touchedDirs.Count) { $touchedDirs -join '; ' } else { 'none (nothing happened)' })) 'Cyan'
    foreach ($grp in @($groups | Where-Object { $_.Touched -and -not $reportedEarly.ContainsKey($_.Dir) })) {
        try { Write-FolderRunLog $grp $allRels @($groups | ForEach-Object { $_.Dir }) } catch { Write-Log "Couldn't write the run log for $($grp.Dir): $($_.Exception.Message)" 'Yellow' }
    }
    # Folders where every title is finished: logs, json, csv and md into "encode logs.zip".
    # Last, so this run's folder logs go in too. (-KeepVariants / fixed mode: left as they are.)
    if (-not $fixedMode -and -not $KeepVariants) {
        foreach ($grp in $groups) {
            if (-not [IO.Directory]::Exists($grp.Dir)) { continue }
            $notDone = @($grp.Titles | Where-Object { $fd = Read-JsonFile $_.FinalJson; -not ($fd -and $fd.State -eq 'done') })
            if ($notDone.Count) { continue }
            try { Compress-FolderLogs $grp.Dir $grp.Titles } catch { Write-Log "Couldn't bundle the logs in $($grp.Dir): $($_.Exception.Message)" 'Yellow' }
        }
    }
    if ($script:PushedLocation) { Pop-Location -ErrorAction SilentlyContinue }
}
