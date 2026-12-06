# LayerCake

A native macOS app for designing vector artboards, in the spirit of Figma and Sketch.

## Download

Get the latest disk image from [Releases](https://github.com/wesvasher/LayerCake/releases/latest). Open it and drag LayerCake into Applications. LayerCake needs macOS 27 on an Apple silicon Mac.

LayerCake isn't notarized by Apple, so the first time you open it, macOS says it can't verify the app. Click Done, open System Settings → Privacy & Security, scroll down, and click Open Anyway next to the message about LayerCake. You only need to do this once.

## Building

### Requirements

- macOS 27
- Xcode 27
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

### Getting started

The Xcode project is generated from `project.yml`, so it isn't checked in.

```sh
xcodegen generate
open LayerCake.xcodeproj
```

Run `xcodegen generate` again after adding or removing files, or after editing `project.yml`.

To build the disk image for a release, run `scripts/make-dmg.sh`. It writes `build/LayerCake-<version>.dmg`, taking the version from `MARKETING_VERSION` in `project.yml`.

## License

LayerCake is free, and its source is open to everyone under the [MIT License with the Commons Clause](LICENSE).

- **You can** download it, use it, change it, fork it and share your changes.
- **You can** use it for paid work. Designs, mockups and graphics you make with LayerCake are yours to use however you like, including in commercial projects.
- **You can't** sell LayerCake, or sell a product or service whose value comes mainly from LayerCake, such as a paid copy, a paid fork or paid hosting of it.

Because of that last condition, LayerCake is "source-available" rather than open source as the Open Source Initiative defines it.
