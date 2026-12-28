# Reversr

A small Mac app that plays videos backwards. Drop in a clip, or many, and it
writes new ones that run from the last frame to the first, with the sound
reversed too.

<img src="docs/screenshots/batch.png" width="100%" alt="The Reversr window with four videos. The first is done, the second is being reversed, and two are waiting. A bar shows the progress of the whole batch, with a Cancel button beside it.">

## Download

Get the latest version from the [Releases page](https://github.com/tsevis/reversr/releases/latest),
unzip it and move **Reversr** to your Applications folder. It is signed and
**notarized by Apple**.

It needs macOS 14 or later, and runs on Apple silicon and Intel.

## What it does

- **Reverses picture and sound together**, and keeps them in step.
- **Takes many videos at once.** Choose a folder once; they are reversed one
  after the other, and one that fails does not stop the rest.
- **Never touches the original.** It refuses to save over it, and a result
  appears only when it is complete.
- **Keeps the picture's quality:** its size, orientation and frame timing,
  10-bit HDR, and ProRes with its transparency.
- **Works on your Mac.** Nothing is uploaded.

It opens the MOV, MP4 and M4V files that macOS can play, and writes MOV. The
[manual](MANUAL.md) has the details and the limits.

## Build it yourself

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate
xcodebuild -project Reversr.xcodeproj -scheme Reversr CODE_SIGN_IDENTITY=- build
xcodebuild -project Reversr.xcodeproj -scheme Reversr CODE_SIGN_IDENTITY=- test
```

The tests make their own small movies and never open a window.
`Scripts/release.sh` makes the notarized build, and needs an Apple Developer
account.

| Where | What |
|---|---|
| `Reversr/Engine` | Reading, reversing and writing, with AVFoundation |
| `Reversr` | The window and the batch |
| `Tests` | Tests for the engine and the batch |

## Credits

Created by [Charis Tsevis](https://tsevis.com), with the help of Claude Code.

## License

[MIT](LICENSE)
