# Reversr manual

## Reverse one video

1. Drop the video on the window, or click **Choose Videos…**.
2. Choose a name and a place. Reversr proposes the original's name with
   `-reversed` added, in the same folder.
3. Wait for the green tick, then click **Show in Finder** to see the result.

## Reverse many videos

1. Drop them together, or select several in **Choose Videos…**.
2. Choose one folder for all the results and click **Save Here**.
3. The videos are reversed one after the other. The upper bar shows the whole
   batch; each row shows one video.

<img src="docs/screenshots/batch.png" width="100%" alt="A batch of four videos under way: one done, one being reversed, two waiting.">

In a batch nothing already in the folder is replaced. If `Clip-reversed.mov`
exists, the new one becomes `Clip-reversed 2.mov`.

If a video fails, its row says why and the batch goes on. Files that are not
videos are listed too, and skipped.

## Stop

- **Cancel**, or the Esc key, stops the video under way and the ones still
  waiting. Those already finished are kept.
- If you quit while it is working, Reversr asks first.

An unfinished video leaves no file behind.

## What you get

| | |
|---|---|
| File | Always `.mov` |
| Picture | HEVC stays HEVC and ProRes stays ProRes. Everything else becomes H.264, or HEVC if it is 10-bit or larger than 4096 pixels |
| Quality | About the original's data rate, or a little more if that was very low. An odd width or height becomes one pixel smaller |
| Timing | Each frame keeps its own duration, even if the frame rate varies |
| Sound | AAC, mono or stereo, up to 48 kHz |

## Limits

- MKV and WebM files do not open, and many AVI files do not either. Convert
  them to MP4 or MOV first.
- Surround sound becomes stereo, and only the first sound track is kept.
- Dolby Vision data, subtitles, and details such as the place and date of
  filming are not copied.
- Copy-protected videos cannot be reversed.
- Videos longer than 48 hours are refused.

## If something goes wrong

| Message | What to do |
|---|---|
| Choose another name: saving here would replace the original video. | Save under a different name or in another folder |
| Not enough free space | Free some space, or choose another disk |
| This is not a video. | Check that the file is a movie, not a picture or a sound |
| Could not read the video | The file is damaged or in a format macOS cannot play. Try it in QuickTime Player |
| This video is damaged, or too long to be reversed. | Export it again from the app that made it |

After dropping a file from a Finder window that was behind Reversr, the first
click on **Replace** may only bring the panel forward. Click it again.

## Privacy

Reversr works entirely on your Mac. It has no account, sends nothing, and opens
the web only when you click a link to tsevis.com.
